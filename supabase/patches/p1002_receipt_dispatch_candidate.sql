-- Candidate only; no external calls. Default disabled, no browser write grants.
begin;
create table public.p10_receipt_dispatch_gate(singleton boolean primary key default true check(singleton),ready boolean not null default false);
insert into public.p10_receipt_dispatch_gate values(true,false);
create table public.p10_receipt_routes(
 id uuid primary key default gen_random_uuid(),method text not null check(method in ('cash','bank','card','online','cheque')),
 treasury_label text not null,branch_id integer not null check(branch_id=1),treasury_id bigint not null check(treasury_id>0),
 remote_method text not null check(length(trim(remote_method)) between 1 and 120),revision integer not null check(revision>0),
 approved boolean not null default false,unique(method,treasury_label)
);
create table public.p10_receipt_dispatch(
 receipt_id uuid primary key references public.p10_contract_receipt_evidence(id) on delete restrict,
 route_id uuid not null references public.p10_receipt_routes(id) on delete restrict,
 route_revision integer not null,plan jsonb not null,
 state text not null check(state in ('sent_unknown','verified')),
 claim_token uuid not null unique,claimed_at timestamptz not null default now(),
 remote_id bigint unique,observed jsonb,verified_at timestamptz,
 check((state='verified')=(remote_id is not null and observed is not null and verified_at is not null)),
 check(remote_id is null or remote_id>0)
);
alter table public.p10_receipt_dispatch_gate enable row level security;
alter table public.p10_receipt_routes enable row level security;
alter table public.p10_receipt_dispatch enable row level security;
revoke all on public.p10_receipt_dispatch_gate,public.p10_receipt_routes,public.p10_receipt_dispatch from public,anon,authenticated,service_role;
create function public.p10_receipt_dispatch_claim(p_receipt uuid,p_plan jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare e public.p10_contract_receipt_evidence%rowtype; d public.p10_receipt_dispatch%rowtype;
 r public.p10_receipt_routes%rowtype; client_id bigint; expected jsonb; token uuid; contract_no text;
begin
 if p_receipt is null or p_plan is null or jsonb_typeof(p_plan)<>'object' then raise exception 'P10_DISPATCH_INVALID';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_DISPATCH:'||p_receipt::text,0));
 select * into e from public.p10_contract_receipt_evidence where id=p_receipt for update;
 if not found then raise exception 'P10_RECEIPT_NOT_FOUND';end if;
 select * into d from public.p10_receipt_dispatch where receipt_id=e.id;
 if found then
  if d.plan is distinct from p_plan then raise exception 'P10_DISPATCH_PLAN_CHANGED';end if;
  return jsonb_build_object('kind',case when d.state='verified' then 'verified' else 'unknown' end,'remoteId',d.remote_id,'claimToken',d.claim_token);
 end if;
 if not exists(select 1 from public.p10_receipt_dispatch_gate where singleton and ready) or not exists(select 1 from public.p10_contract_release_gate where singleton and financial_ready) then return jsonb_build_object('kind','held');end if;
 select c.contract_number into contract_no from public.customer_contracts c where c.id=e.contract_id and c.customer_id=e.customer_id and c.status in ('نشط','منتهي') for share;
 if not found or coalesce(contract_no,'') !~ '^[A-Za-z0-9/_-]{1,64}$' then raise exception 'P10_DISPATCH_CONTRACT_HOLD';end if;
 select * into r from public.p10_receipt_routes x where x.method=e.method and x.treasury_label=e.treasury_label and x.approved for share;
 if not found then raise exception 'P10_DISPATCH_ROUTE_HOLD';end if;
 select l.daftra_id into strict client_id from public.daftra_customer_links l where l.crm_id=e.customer_id and l.branch_id=r.branch_id for share;
 if client_id is null or client_id<=0 then raise exception 'P10_DISPATCH_CLIENT_HOLD';end if;
 expected:=jsonb_build_object('branch_id',r.branch_id,'client_id',client_id,'amount',to_char(e.amount,'FM999999999999990.00'),'currency_code','SAR','payment_method',r.remote_method,'treasury_id',r.treasury_id,'status',1,'date',e.received_date,'transaction_id',e.reference,'notes','دفعة على حساب العقد رقم '||contract_no||' | PETATOE-P10:'||e.id::text);
 if expected is distinct from p_plan then raise exception 'P10_DISPATCH_PLAN_MISMATCH';end if;
 -- Serialize new claims for the same customer, not just the same receipt.
 perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||e.customer_id::text,0));
 if exists(select 1 from public.p10_receipt_dispatch x join public.p10_contract_receipt_evidence y on y.id=x.receipt_id where y.customer_id=e.customer_id and x.receipt_id<>e.id and x.state='sent_unknown') then return jsonb_build_object('kind','held');end if;
 token:=gen_random_uuid();
 insert into public.p10_receipt_dispatch(receipt_id,route_id,route_revision,plan,state,claim_token) values(e.id,r.id,r.revision,expected,'sent_unknown',token);
 return jsonb_build_object('kind','fresh','claimToken',token);
end $$;
revoke all on function public.p10_receipt_dispatch_claim(uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.p10_receipt_dispatch_claim(uuid,jsonb) to service_role;
create function public.p10_receipt_dispatch_verify(p_receipt uuid,p_token uuid,p_observed jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.p10_receipt_dispatch%rowtype; rid bigint;
begin
 if p_observed is null or jsonb_typeof(p_observed)<>'object' or coalesce(p_observed->>'id','') !~ '^[1-9][0-9]{0,14}$' then raise exception 'P10_DISPATCH_INVALID_PROOF';end if;
 rid:=(p_observed->>'id')::bigint;
 select * into d from public.p10_receipt_dispatch where receipt_id=p_receipt for update;
 if not found or d.claim_token is distinct from p_token then raise exception 'P10_DISPATCH_CLAIM_REQUIRED';end if;
 if p_observed->'invoice_id' is distinct from 'null'::jsonb then raise exception 'P10_DISPATCH_NOT_ON_ACCOUNT';end if;
 if p_observed-'id'-'invoice_id' is distinct from d.plan then raise exception 'P10_DISPATCH_READBACK_MISMATCH';end if;
 if d.state='verified' then
  if d.remote_id<>rid or d.observed<>p_observed then raise exception 'P10_DISPATCH_VERIFIED_CONFLICT';end if;
 else
  update public.p10_receipt_dispatch set state='verified',remote_id=rid,observed=p_observed,verified_at=now() where receipt_id=p_receipt;
 end if;
 return jsonb_build_object('state','verified','remoteId',rid);
end $$;
revoke all on function public.p10_receipt_dispatch_verify(uuid,uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.p10_receipt_dispatch_verify(uuid,uuid,jsonb) to service_role;
-- Server-only context, immutable stored plan for recovery. New claims still use
-- the existing durable claim/verify RPCs. No client-supplied money or route.
create function public.p10_receipt_runtime_context(p_actor uuid,p_receipt uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare e public.p10_contract_receipt_evidence%rowtype; d public.p10_receipt_dispatch%rowtype; r public.p10_receipt_routes%rowtype; c public.customer_contracts%rowtype; cid bigint; p jsonb; known jsonb; ready boolean:=false; reason text:='P10_RECEIPT_RELEASE_HOLD';
begin
 if p_actor is null or not exists(select 1 from public.user_profiles x where x.id=p_actor and x.is_active and x.role='super_admin') then raise exception 'P10_RECEIPT_RUNTIME_DENIED' using errcode='42501';end if;
 select * into e from public.p10_contract_receipt_evidence where id=p_receipt;
 if not found then raise exception 'P10_RECEIPT_NOT_FOUND';end if;
 select * into strict c from public.customer_contracts where id=e.contract_id and customer_id=e.customer_id;
 select * into d from public.p10_receipt_dispatch where receipt_id=e.id;
 if d.receipt_id is not null then p:=d.plan;end if;
 select * into r from public.p10_receipt_routes x where x.method=e.method and x.treasury_label=e.treasury_label and x.approved;
 select l.daftra_id into cid from public.daftra_customer_links l where l.crm_id=e.customer_id and l.branch_id=1;
 if d.receipt_id is null and r.id is not null and cid>0 and coalesce(c.contract_number,'') ~ '^[A-Za-z0-9/_-]{1,64}$' then
  p:=jsonb_build_object('branch_id',r.branch_id,'client_id',cid,'amount',to_char(e.amount,'FM999999999999990.00'),'currency_code','SAR','payment_method',r.remote_method,'treasury_id',r.treasury_id,'status',1,'date',e.received_date,'transaction_id',e.reference,'notes','دفعة على حساب العقد رقم '||c.contract_number||' | PETATOE-P10:'||e.id::text);
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('plan',x.plan,'remoteId',x.remote_id) order by x.receipt_id),'[]'::jsonb) into known
 from public.p10_receipt_dispatch x join public.p10_contract_receipt_evidence y on y.id=x.receipt_id
 where y.contract_id=c.id and y.id<>e.id and x.state='verified';
 if p is null then reason:='P10_RECEIPT_LINK_OR_ROUTE_HOLD';
 elsif c.status not in ('نشط','منتهي') or exists(select 1 from public.p10_contract_settlement_reviews x where x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null) then reason:='P10_RECEIPT_CONTRACT_REVIEW_HOLD';
 elsif exists(select 1 from public.customer_contracts x where x.customer_id=e.customer_id and x.id<>c.id and x.status='نشط') then reason:='P10_MULTIPLE_CONTRACTS_REVIEW';
 elsif exists(select 1 from public.p10_receipt_dispatch x join public.p10_contract_receipt_evidence y on y.id=x.receipt_id where y.customer_id=e.customer_id and y.id<>e.id and x.state='sent_unknown') then reason:='P10_OTHER_RECEIPT_UNKNOWN';
 elsif r.id is null or cid is null or (p->>'client_id')::bigint<>cid or r.remote_method<>p->>'payment_method' or r.treasury_id<>(p->>'treasury_id')::bigint or (d.receipt_id is not null and (d.route_id<>r.id or d.route_revision<>r.revision)) then reason:='P10_RECEIPT_ROUTE_CHANGED';
 elsif exists(select 1 from public.p10_receipt_dispatch_gate g where g.singleton and g.ready) and exists(select 1 from public.p10_contract_release_gate g where g.singleton and g.financial_ready) then ready:=true;reason:='P10_RECEIPT_PREFLIGHT_REQUIRED';
 end if;
 return jsonb_build_object('receiptId',e.id,'state',coalesce(d.state,'not_dispatched'),'ready',ready,'reason',reason,'plan',p,'claimToken',d.claim_token,'remoteId',d.remote_id,'known',known);
end $$;
revoke all on function public.p10_receipt_runtime_context(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.p10_receipt_runtime_context(uuid,uuid) to service_role;
create function public.p10_receipt_dispatch_read(p_contract uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 perform public.p10_assert_admin();
 if not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select jsonb_build_object('contract_id',p_contract,'ready',exists(select 1 from public.p10_receipt_dispatch_gate where singleton and ready) and exists(select 1 from public.p10_contract_release_gate where singleton and financial_ready),
 'verified_total',coalesce(sum(e.amount) filter(where d.state='verified'),0),
 'receipts',coalesce(jsonb_agg(jsonb_build_object('id',e.id,'state',coalesce(d.state,'not_dispatched'),'remote_id',d.remote_id) order by e.id),'[]'::jsonb))
 into result from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.contract_id=p_contract;
 return result;
end $$;
revoke all on function public.p10_receipt_dispatch_read(uuid) from public,anon,authenticated,service_role;
grant execute on function public.p10_receipt_dispatch_read(uuid) to authenticated;
commit;
