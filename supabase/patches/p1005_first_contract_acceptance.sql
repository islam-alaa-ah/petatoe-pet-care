-- First real contract acceptance, isolated from global gates. No remote writes.
create schema petatoe_p10_acceptance;
revoke all on schema petatoe_p10_acceptance from public,anon,authenticated,service_role;
create table petatoe_p10_acceptance.first_case(
 singleton boolean primary key default true check(singleton),
 contract_id uuid not null references public.customer_contracts(id) on delete restrict,
 receipt_id uuid not null references public.p10_contract_receipt_evidence(id) on delete restrict,
 request_id uuid references public.installation_requests(id) on delete restrict,
 stage text not null check(stage in ('receipt','session','stopped')),
 actor_id uuid not null references auth.users(id) on delete restrict,
 armed_at timestamptz not null default now(),
 expires_at timestamptz not null,
 check(stage<>'session' or request_id is not null)
);
alter table petatoe_p10_acceptance.first_case enable row level security;
revoke all on table petatoe_p10_acceptance.first_case from public,anon,authenticated,service_role;
create function petatoe_p10_acceptance.allowed(p_contract uuid,p_receipt uuid,p_request uuid)
returns boolean language sql stable security invoker set search_path='' as $f$
 select exists(
  select 1 from petatoe_p10_acceptance.first_case a
  join public.customer_contracts c on c.id=a.contract_id
  join public.p10_contract_receipt_evidence e on e.id=a.receipt_id and e.contract_id=c.id and e.customer_id=c.customer_id
  where a.singleton and a.contract_id=p_contract and a.expires_at>now() and c.status='نشط'
  and exists(select 1 from public.user_profiles u where u.id=a.actor_id and u.is_active and u.role='super_admin')
  and not exists(select 1 from public.p10_contract_settlement_reviews s where s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null)
  and not exists(select 1 from public.p10_receipt_dispatch x join public.p10_contract_receipt_evidence y on y.id=x.receipt_id where y.customer_id=c.customer_id and x.receipt_id<>a.receipt_id and x.state='sent_unknown')
  and ((a.stage='receipt' and p_request is null and p_receipt=a.receipt_id)
  or (a.stage='session' and p_receipt is null and p_request=a.request_id and exists(select 1 from public.p10_receipt_dispatch d where d.receipt_id=a.receipt_id and d.state='verified')
  and exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id and s.request_id=a.request_id)))
 );
$f$;
revoke all on function petatoe_p10_acceptance.allowed(uuid,uuid,uuid) from public,anon,authenticated,service_role;
create function public.p10_first_contract_acceptance(p_contract uuid,p_action text,p_receipt uuid default null,p_request uuid default null,p_ack boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $f$
declare a petatoe_p10_acceptance.first_case%rowtype; c public.customer_contracts%rowtype; e public.p10_contract_receipt_evidence%rowtype;
begin
 perform public.p10_assert_admin();
 if public.has_screen_permission('contractsReceipts',case when p_action='status' then 'view' else 'edit' end) is distinct from true then raise exception 'P10_ACCEPTANCE_DENIED' using errcode='42501';end if;
 if p_contract is null or p_action is null or p_action not in ('status','arm_receipt','arm_session','stop') then raise exception 'P10_ACCEPTANCE_INPUT_HOLD';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found or not exists(select 1 from public.p10_contract_sessions where contract_id=c.id) then raise exception 'P10_ACCEPTANCE_CONTRACT_HOLD';end if;
 if p_action<>'status' then
  if p_ack is distinct from true then raise exception 'P10_ACCEPTANCE_ACK_REQUIRED';end if;
  perform pg_advisory_xact_lock(hashtextextended('P10_FIRST_CONTRACT_ACCEPTANCE',0));
 end if;
 select * into a from petatoe_p10_acceptance.first_case where singleton;
 if a.contract_id is not null and a.contract_id<>p_contract then
  if p_action<>'status' then raise exception 'P10_ACCEPTANCE_OTHER_CONTRACT';end if;
  return jsonb_build_object('contractId',p_contract,'state','other_contract','receiptId',null,'requestId',null,'receiptReady',false,'sessionReady',false,'refundReady',false,'financialWrites',0);
 end if;
 if p_action='arm_receipt' then
  if p_receipt is null or p_request is not null or (a.receipt_id is not null and a.receipt_id<>p_receipt) or a.request_id is not null then raise exception 'P10_ACCEPTANCE_SCOPE_HOLD';end if;
  select * into e from public.p10_contract_receipt_evidence where id=p_receipt and contract_id=c.id and customer_id=c.customer_id for share;
  if not found or e.amount<=0 or e.currency<>'SAR' or e.received_date>(now() at time zone 'Asia/Riyadh')::date or not exists(select 1 from public.p10_receipt_routes r where r.approved and r.branch_id=1 and r.method=e.method and r.treasury_label=e.treasury_label) or not exists(select 1 from public.daftra_customer_links l where l.crm_id=c.customer_id and l.branch_id=1) or exists(select 1 from public.p10_receipt_dispatch d where d.receipt_id=e.id) then raise exception 'P10_ACCEPTANCE_RECEIPT_HOLD';end if;
  if c.status<>'نشط' or exists(select 1 from public.p10_contract_settlement_reviews s where s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null) then raise exception 'P10_ACCEPTANCE_CONTRACT_HOLD';end if;
  insert into petatoe_p10_acceptance.first_case(singleton,contract_id,receipt_id,stage,actor_id,expires_at) values(true,c.id,e.id,'receipt',auth.uid(),now()+interval '24 hours') on conflict(singleton) do update set stage='receipt',actor_id=auth.uid(),armed_at=now(),expires_at=now()+interval '24 hours';
 elsif p_action='arm_session' then
  if a.contract_id is null or p_receipt is not null or p_request is null or (a.request_id is not null and a.request_id<>p_request) or not exists(select 1 from public.p10_receipt_dispatch d where d.receipt_id=a.receipt_id and d.state='verified') or not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id and s.request_id=p_request and s.agreed_value>0) or exists(select 1 from public.daftra_invoice_issue_requests i where i.request_id=p_request) or exists(select 1 from public.sales_invoices i where i.installation_request_id=p_request) then raise exception 'P10_ACCEPTANCE_SESSION_HOLD';end if;
  if c.status<>'نشط' or exists(select 1 from public.p10_contract_settlement_reviews s where s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null) then raise exception 'P10_ACCEPTANCE_CONTRACT_HOLD';end if;
  update petatoe_p10_acceptance.first_case set stage='session',request_id=p_request,actor_id=auth.uid(),armed_at=now(),expires_at=now()+interval '24 hours' where singleton;
 elsif p_action='stop' then
  if p_receipt is not null or p_request is not null or a.contract_id is null then raise exception 'P10_ACCEPTANCE_SCOPE_HOLD';end if;
  update petatoe_p10_acceptance.first_case set stage='stopped',actor_id=auth.uid(),armed_at=now(),expires_at=now() where singleton;
 else
  if p_receipt is not null or p_request is not null then raise exception 'P10_ACCEPTANCE_INPUT_HOLD';end if;
 end if;
 select * into a from petatoe_p10_acceptance.first_case where singleton;
 return jsonb_build_object('contractId',p_contract,'state',coalesce(a.stage,'unarmed'),'receiptId',a.receipt_id,'requestId',a.request_id,'expiresAt',a.expires_at,'receiptReady',coalesce(petatoe_p10_acceptance.allowed(p_contract,a.receipt_id,null),false),'sessionReady',coalesce(petatoe_p10_acceptance.allowed(p_contract,null,a.request_id),false),'refundReady',false,'financialWrites',0);
end $f$;
revoke all on function public.p10_first_contract_acceptance(uuid,text,uuid,uuid,boolean) from public,anon,authenticated,service_role;
grant execute on function public.p10_first_contract_acceptance(uuid,text,uuid,uuid,boolean) to authenticated;

CREATE OR REPLACE FUNCTION public.p10_contract_confirmation_policy(p_request uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.p10_contract_sessions%rowtype; ready boolean;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles p where p.id=auth.uid() and p.is_active)
 or public.has_screen_permission('installationCompletion','view') is distinct from true
 or public.has_screen_permission('installationCompletion','edit') is distinct from true
 or not exists(select 1 from public.installation_requests r where r.id=p_request and public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) is true)
 then raise exception 'P10_CONFIRMATION_SCOPE_DENIED' using errcode='42501';end if;
 select * into s from public.p10_contract_sessions where request_id=p_request;
 if not found then return jsonb_build_object('request_id',p_request,'kind','ordinary');end if;
 ready:=((exists(select 1 from public.p10_session_invoice_gate g where g.singleton and g.ready)
 and exists(select 1 from public.p10_contract_release_gate g where g.singleton and g.financial_ready)) or petatoe_p10_acceptance.allowed(s.contract_id,null,s.request_id))
 and not exists(select 1 from public.p10_contract_operational_holds h where h.contract_id=s.contract_id and s.request_id=any(h.request_ids))
 and exists(select 1 from public.customer_contracts c where c.id=s.contract_id and c.status='نشط');
 return jsonb_build_object('request_id',p_request,'kind','contract_credit','invoice_ready',ready,'agreed_value',to_char(s.agreed_value,'FM999999999999990.00'),'contract_number',(select c.contract_number from public.customer_contracts c where c.id=s.contract_id),'ordinal',s.ordinal);
end $function$;

CREATE OR REPLACE FUNCTION public.p10_guard_session_invoice_queue()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.p10_contract_sessions%rowtype;
begin
 select * into s from public.p10_contract_sessions where request_id=new.request_id;
 if not found then return new;end if;
 if not ((exists(select 1 from public.p10_session_invoice_gate g where g.singleton and g.ready)
 and exists(select 1 from public.p10_contract_release_gate g where g.singleton and g.financial_ready)) or petatoe_p10_acceptance.allowed(s.contract_id,null,s.request_id))
 or exists(select 1 from public.p10_contract_operational_holds h where h.contract_id=s.contract_id and s.request_id=any(h.request_ids))
 or not exists(select 1 from public.customer_contracts c where c.id=s.contract_id and c.status='نشط')
 then raise exception 'P10_SESSION_INVOICE_RELEASE_HOLD' using errcode='23514';end if;
 if new.anchor_visit_id is distinct from s.initial_visit_id or new.visit_ids is distinct from array[s.initial_visit_id]
 or new.snapshot->>'roundingContract' is distinct from 'EXPANDED_COLLECTION_V4'
 or new.snapshot->'receipts' is distinct from '[]'::jsonb
 or (new.snapshot->>'cumulativeCollectionInformational')::numeric is distinct from 0::numeric
 or (new.snapshot->>'gross')::numeric is distinct from s.agreed_value
 or exists(select 1 from public.installation_request_collection c where c.installation_request_id=new.request_id and (coalesce(c.amount_collected,0)<>0 or nullif(trim(c.payment_method),'') is not null))
 or exists(select 1 from public.installation_collection_receipt_evidence e where e.request_id=new.request_id)
 then raise exception 'P10_SESSION_CREDIT_PLAN_HOLD' using errcode='23514';end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION public.p10_receipt_dispatch_claim(p_receipt uuid, p_plan jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 if not ((exists(select 1 from public.p10_receipt_dispatch_gate where singleton and ready) and exists(select 1 from public.p10_contract_release_gate where singleton and financial_ready)) or petatoe_p10_acceptance.allowed(e.contract_id,e.id,null)) then return jsonb_build_object('kind','held');end if;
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
 if not ((exists(select 1 from public.p10_receipt_dispatch_gate where singleton and ready) and exists(select 1 from public.p10_contract_release_gate where singleton and financial_ready)) or petatoe_p10_acceptance.allowed(e.contract_id,e.id,null)) or exists(select 1 from public.p10_receipt_dispatch x join public.p10_contract_receipt_evidence y on y.id=x.receipt_id where y.customer_id=e.customer_id and x.receipt_id<>e.id and x.state='sent_unknown') then return jsonb_build_object('kind','held');end if;
 token:=gen_random_uuid();
 insert into public.p10_receipt_dispatch(receipt_id,route_id,route_revision,plan,state,claim_token) values(e.id,r.id,r.revision,expected,'sent_unknown',token);
 return jsonb_build_object('kind','fresh','claimToken',token);
end $function$;

CREATE OR REPLACE FUNCTION public.p10_receipt_dispatch_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 perform public.p10_assert_admin();
 if not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select jsonb_build_object('contract_id',p_contract,'ready',(exists(select 1 from public.p10_receipt_dispatch_gate where singleton and ready) and exists(select 1 from public.p10_contract_release_gate where singleton and financial_ready)),
 'pilot_receipt_id',(select a.receipt_id from petatoe_p10_acceptance.first_case a where a.contract_id=p_contract and petatoe_p10_acceptance.allowed(p_contract,a.receipt_id,null)),
 'verified_total',coalesce(sum(e.amount) filter(where d.state='verified'),0),
 'receipts',coalesce(jsonb_agg(jsonb_build_object('id',e.id,'state',coalesce(d.state,'not_dispatched'),'remote_id',d.remote_id) order by e.id),'[]'::jsonb))
 into result from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.contract_id=p_contract;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.p10_receipt_runtime_context(p_actor uuid, p_receipt uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 where y.customer_id=e.customer_id and y.id<>e.id and x.state='verified';
 if p is null then reason:='P10_RECEIPT_LINK_OR_ROUTE_HOLD';
 elsif c.status not in ('نشط','منتهي') or exists(select 1 from public.p10_contract_settlement_reviews x where x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null) then reason:='P10_RECEIPT_CONTRACT_REVIEW_HOLD';
 elsif exists(select 1 from public.p10_receipt_dispatch x join public.p10_contract_receipt_evidence y on y.id=x.receipt_id where y.customer_id=e.customer_id and y.id<>e.id and x.state='sent_unknown') then reason:='P10_OTHER_RECEIPT_UNKNOWN';
 elsif r.id is null or cid is null or (p->>'client_id')::bigint<>cid or r.remote_method<>p->>'payment_method' or r.treasury_id<>(p->>'treasury_id')::bigint or (d.receipt_id is not null and (d.route_id<>r.id or d.route_revision<>r.revision)) then reason:='P10_RECEIPT_ROUTE_CHANGED';
 elsif ((exists(select 1 from public.p10_receipt_dispatch_gate g where g.singleton and g.ready) and exists(select 1 from public.p10_contract_release_gate g where g.singleton and g.financial_ready)) or petatoe_p10_acceptance.allowed(e.contract_id,e.id,null)) then ready:=true;reason:='P10_RECEIPT_PREFLIGHT_REQUIRED';
 end if;
 return jsonb_build_object('creditPolicy','customer_pooled','receiptId',e.id,'state',coalesce(d.state,'not_dispatched'),'ready',ready,'reason',reason,'plan',p,'claimToken',d.claim_token,'remoteId',d.remote_id,'known',known);
end $function$;
