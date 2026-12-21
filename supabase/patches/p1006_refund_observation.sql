-- P10.06: persist positive, twice-read refund document observations.
-- Observation is NOT proof of available credit, approval, payout or settlement.
create table petatoe_p10_refund.observations(
 operation_id uuid primary key references petatoe_p10_refund.operations(operation_id) on delete restrict,
 expense_id bigint not null unique check(expense_id between 1 and 999999999999999),
 journal_id bigint not null unique check(journal_id between 1 and 999999999999999),
 actor_id uuid not null references auth.users(id) on delete restrict,
 scope_snapshot jsonb not null check(jsonb_typeof(scope_snapshot)='object'),
 observed_at timestamptz not null default clock_timestamp()
);
alter table petatoe_p10_refund.observations enable row level security;
revoke all on table petatoe_p10_refund.observations from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.p10_account_refund_review_scope(p_actor uuid, p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare op petatoe_p10_refund.operations%rowtype; c public.customer_contracts%rowtype;
begin
 if auth.role() is distinct from 'service_role' or p_actor is null or not exists(select 1 from public.user_profiles where id=p_actor and is_active and role='super_admin') then raise exception 'P10_REFUND_SCOPE_DENIED' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found then return jsonb_build_object('contractId',p_contract,'state','scope_hold');end if;
 select * into op from petatoe_p10_refund.operations where contract_id=c.id and state='review_hold';
 if not found then return jsonb_build_object('contractId',c.id,'state','not_registered');end if;
 if op.customer_id<>c.customer_id or op.branch_id<>1 or op.currency<>'SAR' or not exists(select 1 from public.p10_contract_settlement_reviews s where s.id=op.review_id and s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend')) or not exists(select 1 from public.daftra_customer_links l where l.crm_id=c.customer_id and l.branch_id=1 and l.daftra_id=op.remote_client_id) then return jsonb_build_object('contractId',c.id,'state','scope_hold');end if;
 return jsonb_build_object('contractId',c.id,'state','review_hold','operationId',op.operation_id,'contractNumber',c.contract_number,'clientId',op.remote_client_id,'treasuryId',op.treasury_id,'branchId',op.branch_id,'currency',op.currency,'date',op.refund_date,'amount',to_char(op.amount,'FM999999999999990.00'),'observedExpenseId',(select x.expense_id from petatoe_p10_refund.observations x where x.operation_id=op.operation_id));
end $function$;
CREATE OR REPLACE FUNCTION public.p10_account_refund_draft(p_contract uuid, p_action text, p_review uuid DEFAULT NULL::uuid, p_amount numeric DEFAULT NULL::numeric, p_method text DEFAULT NULL::text, p_treasury_label text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; op petatoe_p10_refund.operations%rowtype; r public.p10_receipt_routes%rowtype; dt date; reply jsonb; v_status text;
begin
 perform public.p10_assert_admin();
 if not coalesce(public.has_screen_permission('contractsSettlements',case when p_action='status' then 'view' else 'edit' end),false) then raise exception 'P10_REFUND_SCREEN_DENIED' using errcode='42501';end if;
 if p_action is null or p_action not in ('status','register','withdraw') or p_contract is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found then raise exception 'P10_REFUND_CONTRACT_HOLD';end if;
 if p_action='status' then
  if p_review is not null or p_amount is not null or p_method is not null or p_treasury_label is not null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  select * into op from petatoe_p10_refund.operations where contract_id=c.id and state='review_hold';
  if not found then
   select o.* into op from petatoe_p10_refund.operations o join public.p10_contract_settlement_reviews s on s.id=o.review_id where o.contract_id=c.id and o.state='review_withdrawn' and s.withdrawn_at is null and s.resolved_at is null order by o.withdrawn_at desc limit 1;
   if found then return jsonb_build_object('contractId',c.id,'state','review_withdrawn','reviewId',op.review_id,'operationId',op.operation_id,'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);end if;
   return jsonb_build_object('contractId',c.id,'state','not_registered','dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
  end if;
 else
  if p_review is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  -- Match existing lock order: settlement review and contract, then customer lock.
  perform 1 from public.p10_contract_settlement_reviews s join public.customer_contracts cc on cc.id=s.contract_id where s.id=p_review and cc.id=c.id for share of s,cc;
  if not found then raise exception 'P10_REFUND_REVIEW_HOLD';end if;
  perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||c.customer_id::text,0));
  select * into op from petatoe_p10_refund.operations where review_id=p_review for update;
  if p_action='withdraw' then
   if p_amount is not null or p_method is not null or p_treasury_label is not null or op.operation_id is null or op.contract_id<>c.id or op.customer_id<>c.customer_id then raise exception 'P10_REFUND_WITHDRAW_HOLD';end if;
   if exists(select 1 from petatoe_p10_refund.observations x where x.operation_id=op.operation_id) then raise exception 'P10_REFUND_OBSERVED_DOCUMENT_REVIEW_REQUIRED';end if;
   if op.state='review_hold' then
    update petatoe_p10_refund.operations set state='review_withdrawn',withdrawn_at=clock_timestamp(),withdrawn_by=auth.uid() where operation_id=op.operation_id and state='review_hold' returning * into op;
   end if;
   return jsonb_build_object('contractId',c.id,'state','review_withdrawn','reviewId',op.review_id,'operationId',op.operation_id,'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
  end if;
  if c.status not in ('نشط','منتهي','ملغي') or p_amount is null or p_amount<=0 or p_amount>999999999999.99 or p_amount<>round(p_amount,2) or p_method is null or p_treasury_label is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  select * into r from public.p10_receipt_routes where approved and branch_id=1 and method=p_method and treasury_label=p_treasury_label for share;
  if not found then raise exception 'P10_REFUND_ROUTE_HOLD';end if;
  -- The settlement review ID is the stable operation ID. Retried requests use original date.
  dt:=coalesce(op.refund_date,(now() at time zone 'Asia/Riyadh')::date);
  reply:=petatoe_p10_refund.reserve_review(auth.uid(),p_review,p_review,p_amount,r.treasury_id,dt);
  select * into strict op from petatoe_p10_refund.operations where operation_id=p_review;
 end if;
 v_status:=case when exists(select 1 from public.p10_contract_settlement_reviews s where s.id=op.review_id and s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend')) then 'review_hold' else 'stale_review' end;
 return jsonb_build_object('contractId',c.id,'state',v_status,'reviewId',op.review_id,'operationId',op.operation_id,'amount',to_char(op.amount,'FM999999999999990.00'),'currency','SAR','date',op.refund_date,'documentObserved',exists(select 1 from petatoe_p10_refund.observations x where x.operation_id=op.operation_id),'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
end $function$;

create function public.p10_account_refund_observation_save(p_actor uuid,p_contract uuid,p_scope jsonb,p_expense bigint,p_journal bigint)
returns jsonb language plpgsql security definer set search_path='' as $f$
declare op petatoe_p10_refund.operations%rowtype; old petatoe_p10_refund.observations%rowtype; current_scope jsonb;
begin
 if auth.role() is distinct from 'service_role' or p_actor is null or not exists(select 1 from public.user_profiles where id=p_actor and is_active and role='super_admin') then raise exception 'P10_REFUND_OBSERVATION_DENIED' using errcode='42501';end if;
 if p_contract is null or p_scope is null or jsonb_typeof(p_scope)<>'object' or octet_length(p_scope::text)>4096 or p_expense is null or p_journal is null or p_expense not between 1 and 999999999999999 or p_journal not between 1 and 999999999999999 then raise exception 'P10_REFUND_OBSERVATION_INPUT_HOLD';end if;
 select * into op from petatoe_p10_refund.operations where contract_id=p_contract and state='review_hold';
 if not found then raise exception 'P10_REFUND_OBSERVATION_SCOPE_HOLD';end if;
 -- Serialize with draft withdrawal and reservation using their existing lock order.
 perform 1 from public.p10_contract_settlement_reviews s join public.customer_contracts c on c.id=s.contract_id where s.id=op.review_id and c.id=op.contract_id for share of s,c;
 if not found then raise exception 'P10_REFUND_OBSERVATION_SCOPE_HOLD';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||op.customer_id::text,0));
 select * into op from petatoe_p10_refund.operations where operation_id=op.operation_id and state='review_hold' for update;
 if not found then raise exception 'P10_REFUND_OBSERVATION_SCOPE_HOLD';end if;
 current_scope:=public.p10_account_refund_review_scope(p_actor,p_contract);
 if current_scope->>'state'<>'review_hold' or current_scope->>'operationId'<>op.operation_id::text or current_scope is distinct from p_scope then raise exception 'P10_REFUND_OBSERVATION_SCOPE_CHANGED';end if;
 select * into old from petatoe_p10_refund.observations where operation_id=op.operation_id;
 if found then
  if old.expense_id<>p_expense or old.journal_id<>p_journal or (old.scope_snapshot-'observedExpenseId') is distinct from (current_scope-'observedExpenseId') then raise exception 'P10_REFUND_OBSERVATION_CONFLICT';end if;
 else
  insert into petatoe_p10_refund.observations(operation_id,expense_id,journal_id,actor_id,scope_snapshot) values(op.operation_id,p_expense,p_journal,p_actor,current_scope);
 end if;
 return jsonb_build_object('operationId',op.operation_id,'expenseId',p_expense,'journalId',p_journal,'state','observed','dispatchAllowed',false,'refundAllowed',false,'financialPostingVerified',false);
end $f$;
revoke all on function public.p10_account_refund_observation_save(uuid,uuid,jsonb,bigint,bigint) from public,anon,authenticated,service_role;
grant execute on function public.p10_account_refund_observation_save(uuid,uuid,jsonb,bigint,bigint) to service_role;
