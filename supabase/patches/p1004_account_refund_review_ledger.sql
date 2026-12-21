-- P10.04: review-only refund ledger. No send/claim transition is installed.
create schema petatoe_p10_refund;
revoke all on schema petatoe_p10_refund from public, anon, authenticated, service_role;
create table petatoe_p10_refund.operations (
 operation_id uuid primary key,
 review_id uuid not null unique references public.p10_contract_settlement_reviews(id) on delete restrict,
 contract_id uuid not null references public.customer_contracts(id) on delete restrict,
 customer_id uuid not null references public.customers(id) on delete restrict,
 actor_id uuid not null references auth.users(id) on delete restrict,
 remote_client_id bigint not null check(remote_client_id between 1 and 999999999999999),
 branch_id integer not null check(branch_id=1),
 currency text not null check(currency='SAR'),
 amount numeric(14,2) not null check(amount>0),
 treasury_id bigint not null check(treasury_id between 1 and 999999999999999),
 refund_date date not null,
 reference text not null unique check(reference='PETATOE-P10-REFUND:'||operation_id::text),
 state text not null default 'review_hold' check(state='review_hold'),
 created_at timestamptz not null default clock_timestamp()
);
-- Only one unresolved review per customer, including across contracts.
create unique index p10_refund_customer_hold on petatoe_p10_refund.operations(customer_id);
alter table petatoe_p10_refund.operations enable row level security;
revoke all on table petatoe_p10_refund.operations from public, anon, authenticated, service_role;
-- No public RPC: this internal function can only be invoked by an explicitly granted server role in a later release.
create function petatoe_p10_refund.reserve_review(p_actor uuid,p_review uuid,p_operation uuid,p_amount numeric,p_treasury bigint,p_date date)
returns jsonb language plpgsql security invoker set search_path='' as $f$
declare r record; old petatoe_p10_refund.operations%rowtype; v_client bigint;
begin
 if p_actor is null or not exists(select 1 from public.user_profiles where id=p_actor and is_active and role='super_admin') then raise exception 'P10_REFUND_ADMIN_DENIED' using errcode='42501';end if;
 if p_review is null or p_operation is null or p_amount is null or p_amount<=0 or p_amount>999999999999.99 or p_amount<>round(p_amount,2) or p_treasury is null or p_treasury not between 1 and 999999999999999 or p_date is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
 select s.id,c.id contract_id,c.customer_id into r from public.p10_contract_settlement_reviews s join public.customer_contracts c on c.id=s.contract_id where s.id=p_review and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend') for share of s,c;
 if not found then raise exception 'P10_REFUND_REVIEW_HOLD';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||r.customer_id::text,0));
 select l.daftra_id into strict v_client from public.daftra_customer_links l where l.crm_id=r.customer_id and l.branch_id=1 for share;
 if v_client is null or v_client not between 1 and 999999999999999 then raise exception 'P10_REFUND_LINK_HOLD';end if;
 select * into old from petatoe_p10_refund.operations where operation_id=p_operation or review_id=p_review or customer_id=r.customer_id;
 if found then
  if old.operation_id is distinct from p_operation or old.review_id is distinct from p_review or old.contract_id is distinct from r.contract_id or old.customer_id is distinct from r.customer_id or old.remote_client_id is distinct from v_client or old.amount is distinct from p_amount or old.treasury_id is distinct from p_treasury or old.refund_date is distinct from p_date or old.actor_id is distinct from p_actor then raise exception 'P10_REFUND_RESERVATION_CONFLICT';end if;
  return jsonb_build_object('state','review_hold','operationId',old.operation_id,'replay',true,'dispatchAllowed',false,'refundAllowed',false);
 end if;
 insert into petatoe_p10_refund.operations(operation_id,review_id,contract_id,customer_id,actor_id,remote_client_id,branch_id,currency,amount,treasury_id,refund_date,reference)
 values(p_operation,p_review,r.contract_id,r.customer_id,p_actor,v_client,1,'SAR',p_amount,p_treasury,p_date,'PETATOE-P10-REFUND:'||p_operation::text);
 return jsonb_build_object('state','review_hold','operationId',p_operation,'replay',false,'dispatchAllowed',false,'refundAllowed',false);
end $f$;
revoke all on function petatoe_p10_refund.reserve_review(uuid,uuid,uuid,numeric,bigint,date) from public, anon, authenticated, service_role;
