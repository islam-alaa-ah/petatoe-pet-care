-- Scoped contract receipts and settlement observations; no change to financial gates.
DO $check$ BEGIN
IF replace(pg_get_functiondef('public.p10_account_refund_observation_save(uuid,uuid,jsonb,bigint,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base0$CREATE OR REPLACE FUNCTION public.p10_account_refund_observation_save(p_actor uuid, p_contract uuid, p_scope jsonb, p_expense bigint, p_journal bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$
$base0$ THEN RAISE EXCEPTION 'P0932E_BASELINE_0'; END IF;
IF replace(pg_get_functiondef('public.p10_account_refund_review_scope(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base1$CREATE OR REPLACE FUNCTION public.p10_account_refund_review_scope(p_actor uuid, p_contract uuid)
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
end $function$
$base1$ THEN RAISE EXCEPTION 'P0932E_BASELINE_1'; END IF;
IF replace(pg_get_functiondef('public.p10_pooled_credit_scope(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base2$CREATE OR REPLACE FUNCTION public.p10_pooled_credit_scope(p_actor uuid, p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; client bigint; n integer; result jsonb; pending integer;
begin
 if auth.role() is distinct from 'service_role' or p_actor is null or not exists(select 1 from public.user_profiles where id=p_actor and is_active and role='super_admin') then raise exception 'P10_POOLED_SCOPE_DENIED' using errcode='42501';end if;
 select * into strict c from public.customer_contracts where id=p_contract and exists(select 1 from public.p10_contract_sessions where contract_id=p_contract);
 select count(*),min(daftra_id) into n,client from public.daftra_customer_links where crm_id=c.customer_id and branch_id=1 and daftra_id>0;
 if n<>1 then return jsonb_build_object('contractId',c.id,'reason','P10_POOLED_CUSTOMER_LINK_HOLD','ready',false);end if;
 if (select count(*) from public.p10_contract_sessions where contract_id=c.id)>120 or (select count(*) from public.p10_contract_receipt_evidence where customer_id=c.customer_id)>1000 then raise exception 'P10_POOLED_SCOPE_LIMIT';end if;
 -- A local invoice without uniquely bound finalization is not a known remote document.
 with docs as (
 select s.id,s.ordinal,s.agreed_value,not public.p10_session_unstarted(s.request_id) as protected,
 (select count(*) from public.sales_invoices i where i.installation_request_id=s.request_id) as local_count,
 (select count(*) from public.daftra_invoice_issue_requests q where q.request_id=s.request_id) as issue_count,
 (select count(*) from public.daftra_invoice_issue_requests q join petatoe_p12.finalization_evidence f on f.issue=q.id join public.sales_invoices i on i.id=f.local_invoice where q.request_id=s.request_id and q.status='complete' and q.anchor_visit_id=s.initial_visit_id and i.installation_request_id=s.request_id and i.customer_id=c.customer_id and i.final_amount=s.agreed_value and i.is_without_invoice=false and f.electronic_status='Valid' and f.remote_invoice>0 and f.remote_payment is null and f.payment_journal is null) as verified_count,
 (select min(f.remote_invoice) from public.daftra_invoice_issue_requests q join petatoe_p12.finalization_evidence f on f.issue=q.id join public.sales_invoices i on i.id=f.local_invoice where q.request_id=s.request_id and q.status='complete' and q.anchor_visit_id=s.initial_visit_id and i.installation_request_id=s.request_id and i.customer_id=c.customer_id and i.final_amount=s.agreed_value and i.is_without_invoice=false and f.electronic_status='Valid' and f.remote_invoice>0 and f.remote_payment is null and f.payment_journal is null) as remote_id
 from public.p10_contract_sessions s where s.contract_id=c.id
 )
 select jsonb_build_object('contractId',c.id,'customerId',c.customer_id,'clientId',client,'contractNumber',c.contract_number,'ready',true,'reason','P10_POOLED_SCOPE_READY','sessions',coalesce(jsonb_agg(jsonb_build_object('ordinal',ordinal,'amount',to_char(agreed_value,'FM999999999999990.00'),'protected',protected,'state',case when local_count=0 and issue_count=0 then 'unissued' when local_count=1 and issue_count=1 and verified_count=1 then 'linked' else 'review' end,'remoteId',case when local_count=1 and issue_count=1 and verified_count=1 then remote_id else null end) order by ordinal),'[]'::jsonb))
 into result from docs;
 select count(*) into pending from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.customer_id=c.customer_id and (d.state is distinct from 'verified' or d.remote_id is null);
 return result||jsonb_build_object('contractValue',to_char(c.contract_value,'FM999999999999990.00'),'refundEvidence',(select coalesce(jsonb_agg(jsonb_build_object('operationId',o.operation_id,'amount',to_char(o.amount,'FM999999999999990.00'),'date',o.refund_date,'journalId',v.journal_id,'expenseId',v.expense_id) order by o.operation_id),'[]'::jsonb) from petatoe_p10_refund.operations o join petatoe_p10_refund.observations v on v.operation_id=o.operation_id where o.contract_id=c.id),'pendingReceiptCount',pending,'knownReceipts',(select coalesce(jsonb_agg(jsonb_build_object('remoteId',d.remote_id,'plan',d.plan,'contractId',e.contract_id) order by e.id),'[]'::jsonb) from public.p10_contract_receipt_evidence e join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.customer_id=c.customer_id and d.state='verified'));
end $function$
$base2$ THEN RAISE EXCEPTION 'P0932E_BASELINE_2'; END IF;
IF replace(pg_get_functiondef('public.p10_receipt_customer_create_step(uuid,uuid,text,text,text,integer,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base3$CREATE OR REPLACE FUNCTION public.p10_receipt_customer_create_step(p_actor uuid, p_receipt uuid, p_identity_hash text, p_contact_hash text, p_coverage_hash text, p_count integer, p_action text, p_remote jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a jsonb; b jsonb; crm uuid; ident jsonb; e petatoe_p0913.customer_match_reference%rowtype; s public.daftra_integration_settings%rowtype; o petatoe_p0913.customer_operation_ledger%rowtype; m public.p10_receipt_customer_create_operations%rowtype; anchor record; rid bigint; ph text; fp text;
begin
 if p_action not in ('claim','finish','recover') or p_action is null or coalesce(p_identity_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_contact_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_coverage_hash,'') !~ '^[0-9a-f]{64}$' or p_count is null or p_count not between 1 and 2000
 or (p_action='claim' and p_remote is not null) or (p_action<>'claim' and (jsonb_typeof(p_remote) is distinct from 'object' or octet_length(p_remote::text)>5000 or coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$')) then raise exception 'P10_CUSTOMER_CREATE_INPUT';end if;
 a:=public.p10_receipt_customer_create_scope(p_actor,p_receipt);crm:=(a->>'customerId')::uuid;
 if not pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||crm::text,0)) then raise exception 'P10_CUSTOMER_BUSY';end if;
 select * into strict s from public.daftra_integration_settings where singleton for share;
 if s.requested_mode<>'manual' or not petatoe_p0913.controlled_mode_active(s.revision) or exists(select 1 from petatoe_p0913.activation where enabled) then raise exception 'P10_CUSTOMER_CREATE_MODE_HOLD';end if;
 perform 1 from public.user_profiles where id=p_actor and is_active and role='super_admin' for share;if not found then raise exception 'P10_CUSTOMER_SCOPE_DENIED';end if;
 perform 1 from public.p10_contract_receipt_evidence where id=p_receipt and customer_id=crm for share;if not found then raise exception 'P10_CUSTOMER_RECEIPT_SCOPE_HOLD';end if;
 perform 1 from public.customers where id=crm and customer_type is null for share;if not found then raise exception 'P10_CUSTOMER_TYPE_REVIEW_HOLD';end if;
 lock table public.daftra_customer_links in share row exclusive mode;
 b:=public.p10_receipt_customer_create_scope(p_actor,p_receipt);
 if b->>'customerId' is distinct from crm::text or b->>'identityHash' is distinct from p_identity_hash or b->>'contactHash' is distinct from p_contact_hash or (b->>'revision')::bigint is distinct from s.revision then raise exception 'P10_CUSTOMER_IDENTITY_CHANGED';end if;
 ident:=petatoe_p0913.customer_operation_identity(crm);
 if p_action='claim' then
  if b->>'createState' is distinct from 'new' or b->>'linkedId' is not null then return jsonb_build_object('state','held','postAllowed',false);end if;
 -- Compatibility timestamps are audit metadata, not a prerequisite or expiry gate.
 e.settings_revision:=s.revision;e.coverage_sha256:=p_coverage_hash;e.customer_count:=p_count;e.observed_at:=clock_timestamp();e.expires_at:=e.observed_at+interval '15 minutes';
  select x.request_id,x.initial_visit_id into anchor from public.p10_contract_receipt_evidence r join public.p10_contract_sessions x on x.contract_id=r.contract_id join public.installation_requests q on q.id=x.request_id and q.customer_id=crm join public.installation_execution_visits v on v.id=x.initial_visit_id and v.installation_request_id=q.id where r.id=p_receipt order by x.ordinal limit 1;
  if not found then raise exception 'P10_CUSTOMER_SESSION_SCOPE_HOLD';end if;
  insert into petatoe_p0913.customer_operation_ledger(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,independent_coverage_sha256,observed_at,expires_at,action_kind)
  values(crm,anchor.request_id,anchor.initial_visit_id,p_actor,s.revision,p_identity_hash,e.coverage_sha256,e.observed_at,e.expires_at,'create') returning * into o;
  for ph in select distinct encode(sha256(convert_to(v,'UTF8')),'hex') from unnest(array[ident->>'primary',ident->>'secondary']) v where v is not null order by 1 loop
   insert into petatoe_p0913.customer_operation_phone_claims(phone_sha256,operation_id) values(ph,o.operation_id);
  end loop;
  insert into public.p10_receipt_customer_create_operations(operation_id,receipt_id,customer_id,contact_hash) values(o.operation_id,p_receipt,crm,p_contact_hash);
  update petatoe_p0913.customer_operation_ledger set state='create_unknown',claimed_at=clock_timestamp() where operation_id=o.operation_id returning * into o;
  return jsonb_build_object('state','create_unknown','operationId',o.operation_id,'postAllowed',true,'dispatchAllowed',false);
 end if;
 if b->>'createState' is distinct from 'create_unknown' or b->>'linkedId' is not null then return jsonb_build_object('state','held','postAllowed',false);end if;
 select * into strict m from public.p10_receipt_customer_create_operations where customer_id=crm and receipt_id=p_receipt and contact_hash=p_contact_hash for update;
 select * into strict o from petatoe_p0913.customer_operation_ledger where operation_id=m.operation_id and state='create_unknown' and settings_revision=s.revision and identity_sha256=p_identity_hash for update;
 -- Recovery never grants a second POST; direct live evidence is supplied by the server.
 if p_action='finish' and o.actor_id is distinct from p_actor then return jsonb_build_object('state','held','postAllowed',false);end if;
 rid:=(p_remote->>'id')::bigint;
 if p_remote->>'type' is distinct from '2' or not (p_remote ? 'bn1' and p_remote ? 'bn2') or coalesce(p_remote->>'bn1','')<>'' or coalesce(p_remote->>'bn2','')<>''
 or p_remote->>'branch_id' is distinct from '1' or p_remote->>'suspend' is distinct from '0' or lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g')) is distinct from ident->>'name'
 or not coalesce((ident->>'primary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)
 or (ident->>'secondary' is not null and not coalesce((ident->>'secondary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false))
 or exists(select 1 from public.daftra_customer_links where crm_id=crm or daftra_id=rid)
 or exists(select 1 from petatoe_p0913.customer_operation_ledger where operation_id<>o.operation_id and remote_id=rid) then raise exception 'P10_CUSTOMER_CREATE_IDENTITY_HOLD';end if;
 fp:=encode(sha256(convert_to(p_remote::text,'UTF8')),'hex');
 update petatoe_p0913.customer_operation_ledger set state='verified',remote_id=rid,remote_evidence_sha256=fp,verified_at=clock_timestamp() where operation_id=o.operation_id;
 insert into public.daftra_customer_links(crm_id,daftra_id,branch_id,linked_by,review_fingerprint) values(crm,rid,1,p_actor,fp);
 update petatoe_p0913.customer_operation_ledger set state='linked',linked_at=clock_timestamp() where operation_id=o.operation_id;
 return jsonb_build_object('state','linked','operationId',o.operation_id,'postAllowed',false,'dispatchAllowed',false);
end $function$
$base3$ THEN RAISE EXCEPTION 'P0932E_BASELINE_3'; END IF;
IF replace(pg_get_functiondef('public.p10_receipt_customer_match(uuid,uuid,text,text,integer,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base4$CREATE OR REPLACE FUNCTION public.p10_receipt_customer_match(p_actor uuid, p_receipt uuid, p_identity_hash text, p_coverage_hash text, p_count integer, p_remote jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a jsonb;b jsonb;ident jsonb;crm uuid;rid bigint; existing bigint; fingerprint text;
begin
 if coalesce(p_identity_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_coverage_hash,'') !~ '^[0-9a-f]{64}$' or p_count is null or p_count not between 1 and 2000 or jsonb_typeof(p_remote) is distinct from 'object' or octet_length(p_remote::text)>5000 or coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$' then raise exception 'P10_CUSTOMER_MATCH_INPUT';end if;
 a:=public.p10_receipt_customer_scope(p_actor,p_receipt);
 crm:=(a->>'customerId')::uuid;rid:=(p_remote->>'id')::bigint;
 if a->>'identityHash' is distinct from p_identity_hash then raise exception 'P10_CUSTOMER_IDENTITY_CHANGED';end if;
 -- Same advisory key and lock order as existing P09 customer operations.
 if not pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||crm::text,0)) then raise exception 'P10_CUSTOMER_BUSY';end if;
 perform 1 from public.user_profiles where id=p_actor and is_active and role='super_admin' for share;
 if not found then raise exception 'P10_CUSTOMER_SCOPE_DENIED';end if;
 perform 1 from public.p10_contract_receipt_evidence where id=p_receipt and customer_id=crm for share;
 if not found then raise exception 'P10_CUSTOMER_RECEIPT_SCOPE_HOLD';end if;
 perform 1 from public.customers where id=crm for share;
 lock table public.daftra_customer_links in share row exclusive mode;
 b:=public.p10_receipt_customer_scope(p_actor,p_receipt);
 if b->>'customerId' is distinct from crm::text or b->>'identityHash' is distinct from p_identity_hash then raise exception 'P10_CUSTOMER_IDENTITY_CHANGED';end if;
 ident:=petatoe_p0913.customer_operation_identity(crm);
 if p_remote->>'branch_id' is distinct from '1' or p_remote->>'suspend' is distinct from '0' or lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g')) is distinct from ident->>'name'
 or not coalesce((ident->>'primary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)
 or (ident->>'secondary' is not null and not coalesce((ident->>'secondary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)) then raise exception 'P10_CUSTOMER_REMOTE_IDENTITY_HOLD';end if;
 select daftra_id into existing from public.daftra_customer_links where crm_id=crm;
 if existing=rid then return jsonb_build_object('state','linked','replay',true,'remoteWrites',0,'dispatchAllowed',false);end if;
 if existing is not null or exists(select 1 from public.daftra_customer_links where daftra_id=rid)
 or exists(select 1 from petatoe_p0913.customer_operation_approval where crm_id=crm)
 or exists(select 1 from petatoe_p0913.customer_operation_ledger where crm_id=crm or remote_id=rid)
 or exists(select 1 from petatoe_p0913.customer_operation_phone_claims pc where pc.phone_sha256 in (select encode(sha256(convert_to(v,'UTF8')),'hex') from unnest(array[ident->>'primary',ident->>'secondary']) v where v is not null)) then raise exception 'P10_CUSTOMER_LINK_CONFLICT';end if;
 fingerprint:=encode(sha256(convert_to(jsonb_build_object('remote',p_remote,'coverage',p_coverage_hash,'count',p_count,'receipt',p_receipt,'identity',p_identity_hash)::text,'UTF8')),'hex');
 insert into public.daftra_customer_links(crm_id,daftra_id,branch_id,linked_by,review_fingerprint) values(crm,rid,1,p_actor,fingerprint);
 return jsonb_build_object('state','linked','replay',false,'remoteWrites',0,'dispatchAllowed',false);
end $function$
$base4$ THEN RAISE EXCEPTION 'P0932E_BASELINE_4'; END IF;
IF replace(pg_get_functiondef('public.p10_receipt_customer_scope(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base5$CREATE OR REPLACE FUNCTION public.p10_receipt_customer_scope(p_actor uuid, p_receipt uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.p10_contract_receipt_evidence%rowtype; c public.customer_contracts%rowtype; v record; ident jsonb; linked bigint;
begin
 if auth.role() is distinct from 'service_role' or p_actor is null or not exists(select 1 from public.user_profiles where id=p_actor and is_active and role='super_admin') then raise exception 'P10_CUSTOMER_SCOPE_DENIED' using errcode='42501';end if;
 select * into strict e from public.p10_contract_receipt_evidence where id=p_receipt and amount>0 and currency='SAR';
 select * into strict c from public.customer_contracts where id=e.contract_id and customer_id=e.customer_id and status in ('نشط','منتهي');
 if exists(select 1 from public.p10_receipt_dispatch where receipt_id=e.id)
 or exists(select 1 from public.p10_contract_settlement_reviews where contract_id=c.id and withdrawn_at is null and resolved_at is null)
 or exists(select 1 from public.p10_receipt_dispatch d join public.p10_contract_receipt_evidence x on x.id=d.receipt_id where x.customer_id=e.customer_id and d.state='sent_unknown')
 or not exists(select 1 from public.p10_receipt_routes r where r.approved and r.branch_id=1 and r.method=e.method and r.treasury_label=e.treasury_label) then raise exception 'P10_CUSTOMER_RECEIPT_SCOPE_HOLD';end if;
 select id,customer_name,phone,normalized_phone,secondary_phone into strict v from public.customers where id=e.customer_id;
 ident:=petatoe_p0913.customer_operation_identity(v.id);
 select daftra_id into linked from public.daftra_customer_links where crm_id=v.id and branch_id=1;
 return jsonb_build_object('receiptId',e.id,'customerId',v.id,'linkedId',linked,'identityHash',encode(sha256(convert_to(ident::text,'UTF8')),'hex'),'customer',to_jsonb(v));
end $function$
$base5$ THEN RAISE EXCEPTION 'P0932E_BASELINE_5'; END IF;
IF replace(pg_get_functiondef('public.p10_receipt_runtime_context(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base6$CREATE OR REPLACE FUNCTION public.p10_receipt_runtime_context(p_actor uuid, p_receipt uuid)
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
 elsif exists(select 1 from public.p10_receipt_dispatch_gate g where g.singleton and g.ready) and exists(select 1 from public.p10_contract_release_gate g where g.singleton and g.financial_ready) then ready:=true;reason:='P10_RECEIPT_PREFLIGHT_REQUIRED';
 end if;
 return jsonb_build_object('creditPolicy','customer_pooled','receiptId',e.id,'state',coalesce(d.state,'not_dispatched'),'ready',ready,'reason',reason,'plan',p,'claimToken',d.claim_token,'remoteId',d.remote_id,'known',known);
end $function$
$base6$ THEN RAISE EXCEPTION 'P0932E_BASELINE_6'; END IF;
END $check$;
CREATE FUNCTION petatoe_p0913.contract_actor_customer_p0932e(p_actor uuid,p_customer uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.customers c JOIN public.user_profiles u ON u.id=p_actor AND u.is_active
 LEFT JOIN public.user_data_access_profiles cp ON cp.user_id=u.id
 LEFT JOIN public.installation_data_access_profiles ap ON ap.user_id=u.id
 WHERE c.id=p_customer AND (u.role='super_admin' OR (
 (coalesce(cp.access_mode,CASE WHEN u.role IN ('sales_manager','viewer') THEN 'all' WHEN u.representative_id IS NOT NULL THEN 'own' ELSE 'selected' END)='all'
 OR (c.representative_id IS NOT NULL AND (c.representative_id=u.representative_id OR (cp.access_mode='selected' AND EXISTS(SELECT 1 FROM public.user_data_access_representatives x WHERE x.user_id=u.id AND x.representative_id=c.representative_id)))))
 AND CASE WHEN coalesce(c.representative_id,u.representative_id) IS NOT NULL THEN
 (ap.access_mode='all' OR coalesce(c.representative_id,u.representative_id)=u.representative_id OR (ap.access_mode='selected' AND EXISTS(SELECT 1 FROM public.installation_data_access_representatives x WHERE x.user_id=u.id AND x.representative_id=coalesce(c.representative_id,u.representative_id))))
 WHEN u.role::text IN ('viewer','sales_representative') THEN false
 ELSE (ap.access_mode='all' OR petatoe_p0913.actor_screen_p0932c(u.id,'installationRequestNew','add') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationRequests','view') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationRequests','edit') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationSchedule','view') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationSchedule','edit') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationCompletion','view') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationReports','view')) END IS TRUE)))
 $f$;
CREATE FUNCTION petatoe_p0913.contract_actor_scope_p0932e(p_actor uuid,p_contract uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.customer_contracts c WHERE c.id=p_contract AND petatoe_p0913.contract_actor_customer_p0932e(p_actor,c.customer_id) AND
 (EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=p_actor AND u.is_active AND u.role='super_admin') OR
 (EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) AND NOT EXISTS(
 SELECT 1 FROM public.p10_contract_sessions s WHERE s.contract_id=c.id AND petatoe_p0913.actor_visit_scope_p0932c(p_actor,s.request_id,ARRAY(SELECT v.id FROM public.installation_execution_visits v WHERE v.installation_request_id=s.request_id)) IS NOT TRUE))))
 $f$;
CREATE FUNCTION petatoe_p0913.contract_receipt_actor_p0932e(p_actor uuid,p_receipt uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.actor_screen_p0932c(p_actor,'contractsReceipts','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'contractsReceipts','add') AND petatoe_p0913.actor_screen_p0932c(p_actor,'contractsReceipts','edit') AND EXISTS(
 SELECT 1 FROM public.p10_contract_receipt_evidence e JOIN public.customer_contracts c ON c.id=e.contract_id AND c.customer_id=e.customer_id WHERE e.id=p_receipt AND petatoe_p0913.contract_actor_scope_p0932e(p_actor,c.id))
 $f$;
CREATE FUNCTION petatoe_p0913.contract_settlement_actor_p0932e(p_actor uuid,p_contract uuid,p_action text) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.actor_screen_p0932c(p_actor,'contractsSettlements','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'contractsSettlements',p_action) AND petatoe_p0913.contract_actor_scope_p0932e(p_actor,p_contract)
 $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.contract_actor_customer_p0932e(uuid,uuid),petatoe_p0913.contract_actor_scope_p0932e(uuid,uuid),petatoe_p0913.contract_receipt_actor_p0932e(uuid,uuid),petatoe_p0913.contract_settlement_actor_p0932e(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE public.p10_receipt_dispatch ADD COLUMN claimed_by uuid REFERENCES public.user_profiles(id), ADD COLUMN verified_by uuid REFERENCES public.user_profiles(id);
CREATE FUNCTION public.p10_receipt_dispatch_claim_scoped(p_actor uuid,p_receipt uuid,p_plan jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE r jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR petatoe_p0913.contract_receipt_actor_p0932e(p_actor,p_receipt) IS NOT TRUE THEN RAISE EXCEPTION 'P0932E_RECEIPT_DENIED' USING ERRCODE='42501';END IF;
 r:=public.p10_receipt_dispatch_claim(p_receipt,p_plan);
 IF r->>'kind'='fresh' THEN UPDATE public.p10_receipt_dispatch SET claimed_by=p_actor WHERE receipt_id=p_receipt AND claimed_by IS NULL; IF NOT FOUND THEN RAISE EXCEPTION 'P0932E_CLAIM_ACTOR_CONFLICT';END IF;END IF;
 RETURN r;
END $f$;
CREATE FUNCTION public.p10_receipt_dispatch_verify_scoped(p_actor uuid,p_receipt uuid,p_token uuid,p_observed jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE r jsonb; old_state text;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR petatoe_p0913.contract_receipt_actor_p0932e(p_actor,p_receipt) IS NOT TRUE THEN RAISE EXCEPTION 'P0932E_RECEIPT_DENIED' USING ERRCODE='42501';END IF;
 SELECT state INTO old_state FROM public.p10_receipt_dispatch WHERE receipt_id=p_receipt FOR UPDATE;
 r:=public.p10_receipt_dispatch_verify(p_receipt,p_token,p_observed);
 IF old_state='sent_unknown' AND r->>'state'='verified' THEN UPDATE public.p10_receipt_dispatch SET verified_by=p_actor WHERE receipt_id=p_receipt AND verified_by IS NULL; IF NOT FOUND THEN RAISE EXCEPTION 'P0932E_VERIFY_ACTOR_CONFLICT';END IF;END IF;
 RETURN r;
END $f$;
REVOKE ALL ON FUNCTION public.p10_receipt_dispatch_claim_scoped(uuid,uuid,jsonb),public.p10_receipt_dispatch_verify_scoped(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.p10_receipt_dispatch_claim_scoped(uuid,uuid,jsonb),public.p10_receipt_dispatch_verify_scoped(uuid,uuid,uuid,jsonb) TO service_role;
CREATE OR REPLACE FUNCTION public.p10_receipt_runtime_context(p_actor uuid, p_receipt uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.p10_contract_receipt_evidence%rowtype; d public.p10_receipt_dispatch%rowtype; r public.p10_receipt_routes%rowtype; c public.customer_contracts%rowtype; cid bigint; p jsonb; known jsonb; ready boolean:=false; reason text:='P10_RECEIPT_RELEASE_HOLD';
begin
 if auth.role() is distinct from 'service_role' or petatoe_p0913.contract_receipt_actor_p0932e(p_actor,p_receipt) is not true then raise exception 'P10_RECEIPT_RUNTIME_DENIED' using errcode='42501';end if;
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
 elsif exists(select 1 from public.p10_receipt_dispatch_gate g where g.singleton and g.ready) and exists(select 1 from public.p10_contract_release_gate g where g.singleton and g.financial_ready) then ready:=true;reason:='P10_RECEIPT_PREFLIGHT_REQUIRED';
 end if;
 return jsonb_build_object('creditPolicy','customer_pooled','receiptId',e.id,'state',coalesce(d.state,'not_dispatched'),'ready',ready,'reason',reason,'plan',p,'claimToken',d.claim_token,'remoteId',d.remote_id,'known',known);
end $function$;
CREATE OR REPLACE FUNCTION public.p10_receipt_customer_scope(p_actor uuid, p_receipt uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e public.p10_contract_receipt_evidence%rowtype; c public.customer_contracts%rowtype; v record; ident jsonb; linked bigint;
begin
 if auth.role() is distinct from 'service_role' or petatoe_p0913.contract_receipt_actor_p0932e(p_actor,p_receipt) is not true then raise exception 'P10_CUSTOMER_SCOPE_DENIED' using errcode='42501';end if;
 select * into strict e from public.p10_contract_receipt_evidence where id=p_receipt and amount>0 and currency='SAR';
 select * into strict c from public.customer_contracts where id=e.contract_id and customer_id=e.customer_id and status in ('نشط','منتهي');
 if exists(select 1 from public.p10_receipt_dispatch where receipt_id=e.id)
 or exists(select 1 from public.p10_contract_settlement_reviews where contract_id=c.id and withdrawn_at is null and resolved_at is null)
 or exists(select 1 from public.p10_receipt_dispatch d join public.p10_contract_receipt_evidence x on x.id=d.receipt_id where x.customer_id=e.customer_id and d.state='sent_unknown')
 or not exists(select 1 from public.p10_receipt_routes r where r.approved and r.branch_id=1 and r.method=e.method and r.treasury_label=e.treasury_label) then raise exception 'P10_CUSTOMER_RECEIPT_SCOPE_HOLD';end if;
 select id,customer_name,phone,normalized_phone,secondary_phone into strict v from public.customers where id=e.customer_id;
 ident:=petatoe_p0913.customer_operation_identity(v.id);
 select daftra_id into linked from public.daftra_customer_links where crm_id=v.id and branch_id=1;
 return jsonb_build_object('receiptId',e.id,'customerId',v.id,'linkedId',linked,'identityHash',encode(sha256(convert_to(ident::text,'UTF8')),'hex'),'customer',to_jsonb(v));
end $function$;
CREATE OR REPLACE FUNCTION public.p10_receipt_customer_create_step(p_actor uuid, p_receipt uuid, p_identity_hash text, p_contact_hash text, p_coverage_hash text, p_count integer, p_action text, p_remote jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a jsonb; b jsonb; crm uuid; ident jsonb; e petatoe_p0913.customer_match_reference%rowtype; s public.daftra_integration_settings%rowtype; o petatoe_p0913.customer_operation_ledger%rowtype; m public.p10_receipt_customer_create_operations%rowtype; anchor record; rid bigint; ph text; fp text;
begin
 if p_action not in ('claim','finish','recover') or p_action is null or coalesce(p_identity_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_contact_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_coverage_hash,'') !~ '^[0-9a-f]{64}$' or p_count is null or p_count not between 1 and 2000
 or (p_action='claim' and p_remote is not null) or (p_action<>'claim' and (jsonb_typeof(p_remote) is distinct from 'object' or octet_length(p_remote::text)>5000 or coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$')) then raise exception 'P10_CUSTOMER_CREATE_INPUT';end if;
 a:=public.p10_receipt_customer_create_scope(p_actor,p_receipt);crm:=(a->>'customerId')::uuid;
 if not pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||crm::text,0)) then raise exception 'P10_CUSTOMER_BUSY';end if;
 select * into strict s from public.daftra_integration_settings where singleton for share;
 if s.requested_mode<>'manual' or not petatoe_p0913.controlled_mode_active(s.revision) or exists(select 1 from petatoe_p0913.activation where enabled) then raise exception 'P10_CUSTOMER_CREATE_MODE_HOLD';end if;
 perform 1 from public.user_profiles where id=p_actor and is_active and petatoe_p0913.contract_receipt_actor_p0932e(p_actor,p_receipt) is true for share;if not found then raise exception 'P10_CUSTOMER_SCOPE_DENIED';end if;
 perform 1 from public.p10_contract_receipt_evidence where id=p_receipt and customer_id=crm for share;if not found then raise exception 'P10_CUSTOMER_RECEIPT_SCOPE_HOLD';end if;
 perform 1 from public.customers where id=crm and customer_type is null for share;if not found then raise exception 'P10_CUSTOMER_TYPE_REVIEW_HOLD';end if;
 lock table public.daftra_customer_links in share row exclusive mode;
 b:=public.p10_receipt_customer_create_scope(p_actor,p_receipt);
 if b->>'customerId' is distinct from crm::text or b->>'identityHash' is distinct from p_identity_hash or b->>'contactHash' is distinct from p_contact_hash or (b->>'revision')::bigint is distinct from s.revision then raise exception 'P10_CUSTOMER_IDENTITY_CHANGED';end if;
 ident:=petatoe_p0913.customer_operation_identity(crm);
 if p_action='claim' then
  if b->>'createState' is distinct from 'new' or b->>'linkedId' is not null then return jsonb_build_object('state','held','postAllowed',false);end if;
 -- Compatibility timestamps are audit metadata, not a prerequisite or expiry gate.
 e.settings_revision:=s.revision;e.coverage_sha256:=p_coverage_hash;e.customer_count:=p_count;e.observed_at:=clock_timestamp();e.expires_at:=e.observed_at+interval '15 minutes';
  select x.request_id,x.initial_visit_id into anchor from public.p10_contract_receipt_evidence r join public.p10_contract_sessions x on x.contract_id=r.contract_id join public.installation_requests q on q.id=x.request_id and q.customer_id=crm join public.installation_execution_visits v on v.id=x.initial_visit_id and v.installation_request_id=q.id where r.id=p_receipt order by x.ordinal limit 1;
  if not found then raise exception 'P10_CUSTOMER_SESSION_SCOPE_HOLD';end if;
  insert into petatoe_p0913.customer_operation_ledger(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,independent_coverage_sha256,observed_at,expires_at,action_kind)
  values(crm,anchor.request_id,anchor.initial_visit_id,p_actor,s.revision,p_identity_hash,e.coverage_sha256,e.observed_at,e.expires_at,'create') returning * into o;
  for ph in select distinct encode(sha256(convert_to(v,'UTF8')),'hex') from unnest(array[ident->>'primary',ident->>'secondary']) v where v is not null order by 1 loop
   insert into petatoe_p0913.customer_operation_phone_claims(phone_sha256,operation_id) values(ph,o.operation_id);
  end loop;
  insert into public.p10_receipt_customer_create_operations(operation_id,receipt_id,customer_id,contact_hash) values(o.operation_id,p_receipt,crm,p_contact_hash);
  update petatoe_p0913.customer_operation_ledger set state='create_unknown',claimed_at=clock_timestamp() where operation_id=o.operation_id returning * into o;
  return jsonb_build_object('state','create_unknown','operationId',o.operation_id,'postAllowed',true,'dispatchAllowed',false);
 end if;
 if b->>'createState' is distinct from 'create_unknown' or b->>'linkedId' is not null then return jsonb_build_object('state','held','postAllowed',false);end if;
 select * into strict m from public.p10_receipt_customer_create_operations where customer_id=crm and receipt_id=p_receipt and contact_hash=p_contact_hash for update;
 select * into strict o from petatoe_p0913.customer_operation_ledger where operation_id=m.operation_id and state='create_unknown' and settings_revision=s.revision and identity_sha256=p_identity_hash for update;
 -- Recovery never grants a second POST; direct live evidence is supplied by the server.
 if p_action='finish' and o.actor_id is distinct from p_actor then return jsonb_build_object('state','held','postAllowed',false);end if;
 rid:=(p_remote->>'id')::bigint;
 if p_remote->>'type' is distinct from '2' or not (p_remote ? 'bn1' and p_remote ? 'bn2') or coalesce(p_remote->>'bn1','')<>'' or coalesce(p_remote->>'bn2','')<>''
 or p_remote->>'branch_id' is distinct from '1' or p_remote->>'suspend' is distinct from '0' or lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g')) is distinct from ident->>'name'
 or not coalesce((ident->>'primary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)
 or (ident->>'secondary' is not null and not coalesce((ident->>'secondary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false))
 or exists(select 1 from public.daftra_customer_links where crm_id=crm or daftra_id=rid)
 or exists(select 1 from petatoe_p0913.customer_operation_ledger where operation_id<>o.operation_id and remote_id=rid) then raise exception 'P10_CUSTOMER_CREATE_IDENTITY_HOLD';end if;
 fp:=encode(sha256(convert_to(p_remote::text,'UTF8')),'hex');
 update petatoe_p0913.customer_operation_ledger set state='verified',remote_id=rid,remote_evidence_sha256=fp,verified_at=clock_timestamp() where operation_id=o.operation_id;
 insert into public.daftra_customer_links(crm_id,daftra_id,branch_id,linked_by,review_fingerprint) values(crm,rid,1,p_actor,fp);
 update petatoe_p0913.customer_operation_ledger set state='linked',linked_at=clock_timestamp() where operation_id=o.operation_id;
 return jsonb_build_object('state','linked','operationId',o.operation_id,'postAllowed',false,'dispatchAllowed',false);
end $function$;
CREATE OR REPLACE FUNCTION public.p10_receipt_customer_match(p_actor uuid, p_receipt uuid, p_identity_hash text, p_coverage_hash text, p_count integer, p_remote jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a jsonb;b jsonb;ident jsonb;crm uuid;rid bigint; existing bigint; fingerprint text;
begin
 if coalesce(p_identity_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_coverage_hash,'') !~ '^[0-9a-f]{64}$' or p_count is null or p_count not between 1 and 2000 or jsonb_typeof(p_remote) is distinct from 'object' or octet_length(p_remote::text)>5000 or coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$' then raise exception 'P10_CUSTOMER_MATCH_INPUT';end if;
 a:=public.p10_receipt_customer_scope(p_actor,p_receipt);
 crm:=(a->>'customerId')::uuid;rid:=(p_remote->>'id')::bigint;
 if a->>'identityHash' is distinct from p_identity_hash then raise exception 'P10_CUSTOMER_IDENTITY_CHANGED';end if;
 -- Same advisory key and lock order as existing P09 customer operations.
 if not pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||crm::text,0)) then raise exception 'P10_CUSTOMER_BUSY';end if;
 perform 1 from public.user_profiles where id=p_actor and is_active and petatoe_p0913.contract_receipt_actor_p0932e(p_actor,p_receipt) is true for share;
 if not found then raise exception 'P10_CUSTOMER_SCOPE_DENIED';end if;
 perform 1 from public.p10_contract_receipt_evidence where id=p_receipt and customer_id=crm for share;
 if not found then raise exception 'P10_CUSTOMER_RECEIPT_SCOPE_HOLD';end if;
 perform 1 from public.customers where id=crm for share;
 lock table public.daftra_customer_links in share row exclusive mode;
 b:=public.p10_receipt_customer_scope(p_actor,p_receipt);
 if b->>'customerId' is distinct from crm::text or b->>'identityHash' is distinct from p_identity_hash then raise exception 'P10_CUSTOMER_IDENTITY_CHANGED';end if;
 ident:=petatoe_p0913.customer_operation_identity(crm);
 if p_remote->>'branch_id' is distinct from '1' or p_remote->>'suspend' is distinct from '0' or lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g')) is distinct from ident->>'name'
 or not coalesce((ident->>'primary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)
 or (ident->>'secondary' is not null and not coalesce((ident->>'secondary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)) then raise exception 'P10_CUSTOMER_REMOTE_IDENTITY_HOLD';end if;
 select daftra_id into existing from public.daftra_customer_links where crm_id=crm;
 if existing=rid then return jsonb_build_object('state','linked','replay',true,'remoteWrites',0,'dispatchAllowed',false);end if;
 if existing is not null or exists(select 1 from public.daftra_customer_links where daftra_id=rid)
 or exists(select 1 from petatoe_p0913.customer_operation_approval where crm_id=crm)
 or exists(select 1 from petatoe_p0913.customer_operation_ledger where crm_id=crm or remote_id=rid)
 or exists(select 1 from petatoe_p0913.customer_operation_phone_claims pc where pc.phone_sha256 in (select encode(sha256(convert_to(v,'UTF8')),'hex') from unnest(array[ident->>'primary',ident->>'secondary']) v where v is not null)) then raise exception 'P10_CUSTOMER_LINK_CONFLICT';end if;
 fingerprint:=encode(sha256(convert_to(jsonb_build_object('remote',p_remote,'coverage',p_coverage_hash,'count',p_count,'receipt',p_receipt,'identity',p_identity_hash)::text,'UTF8')),'hex');
 insert into public.daftra_customer_links(crm_id,daftra_id,branch_id,linked_by,review_fingerprint) values(crm,rid,1,p_actor,fingerprint);
 return jsonb_build_object('state','linked','replay',false,'remoteWrites',0,'dispatchAllowed',false);
end $function$;
CREATE OR REPLACE FUNCTION public.p10_pooled_credit_scope(p_actor uuid, p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; client bigint; n integer; result jsonb; pending integer;
begin
 if auth.role() is distinct from 'service_role' or petatoe_p0913.contract_settlement_actor_p0932e(p_actor,p_contract,'view') is not true then raise exception 'P10_POOLED_SCOPE_DENIED' using errcode='42501';end if;
 select * into strict c from public.customer_contracts where id=p_contract and exists(select 1 from public.p10_contract_sessions where contract_id=p_contract);
 select count(*),min(daftra_id) into n,client from public.daftra_customer_links where crm_id=c.customer_id and branch_id=1 and daftra_id>0;
 if n<>1 then return jsonb_build_object('contractId',c.id,'reason','P10_POOLED_CUSTOMER_LINK_HOLD','ready',false);end if;
 if (select count(*) from public.p10_contract_sessions where contract_id=c.id)>120 or (select count(*) from public.p10_contract_receipt_evidence where customer_id=c.customer_id)>1000 then raise exception 'P10_POOLED_SCOPE_LIMIT';end if;
 -- A local invoice without uniquely bound finalization is not a known remote document.
 with docs as (
 select s.id,s.ordinal,s.agreed_value,not public.p10_session_unstarted(s.request_id) as protected,
 (select count(*) from public.sales_invoices i where i.installation_request_id=s.request_id) as local_count,
 (select count(*) from public.daftra_invoice_issue_requests q where q.request_id=s.request_id) as issue_count,
 (select count(*) from public.daftra_invoice_issue_requests q join petatoe_p12.finalization_evidence f on f.issue=q.id join public.sales_invoices i on i.id=f.local_invoice where q.request_id=s.request_id and q.status='complete' and q.anchor_visit_id=s.initial_visit_id and i.installation_request_id=s.request_id and i.customer_id=c.customer_id and i.final_amount=s.agreed_value and i.is_without_invoice=false and f.electronic_status='Valid' and f.remote_invoice>0 and f.remote_payment is null and f.payment_journal is null) as verified_count,
 (select min(f.remote_invoice) from public.daftra_invoice_issue_requests q join petatoe_p12.finalization_evidence f on f.issue=q.id join public.sales_invoices i on i.id=f.local_invoice where q.request_id=s.request_id and q.status='complete' and q.anchor_visit_id=s.initial_visit_id and i.installation_request_id=s.request_id and i.customer_id=c.customer_id and i.final_amount=s.agreed_value and i.is_without_invoice=false and f.electronic_status='Valid' and f.remote_invoice>0 and f.remote_payment is null and f.payment_journal is null) as remote_id
 from public.p10_contract_sessions s where s.contract_id=c.id
 )
 select jsonb_build_object('contractId',c.id,'customerId',c.customer_id,'clientId',client,'contractNumber',c.contract_number,'ready',true,'reason','P10_POOLED_SCOPE_READY','sessions',coalesce(jsonb_agg(jsonb_build_object('ordinal',ordinal,'amount',to_char(agreed_value,'FM999999999999990.00'),'protected',protected,'state',case when local_count=0 and issue_count=0 then 'unissued' when local_count=1 and issue_count=1 and verified_count=1 then 'linked' else 'review' end,'remoteId',case when local_count=1 and issue_count=1 and verified_count=1 then remote_id else null end) order by ordinal),'[]'::jsonb))
 into result from docs;
 select count(*) into pending from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.customer_id=c.customer_id and (d.state is distinct from 'verified' or d.remote_id is null);
 return result||jsonb_build_object('contractValue',to_char(c.contract_value,'FM999999999999990.00'),'refundEvidence',(select coalesce(jsonb_agg(jsonb_build_object('operationId',o.operation_id,'amount',to_char(o.amount,'FM999999999999990.00'),'date',o.refund_date,'journalId',v.journal_id,'expenseId',v.expense_id) order by o.operation_id),'[]'::jsonb) from petatoe_p10_refund.operations o join petatoe_p10_refund.observations v on v.operation_id=o.operation_id where o.contract_id=c.id),'pendingReceiptCount',pending,'knownReceipts',(select coalesce(jsonb_agg(jsonb_build_object('remoteId',d.remote_id,'plan',d.plan,'contractId',e.contract_id) order by e.id),'[]'::jsonb) from public.p10_contract_receipt_evidence e join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.customer_id=c.customer_id and d.state='verified'));
end $function$;
CREATE OR REPLACE FUNCTION public.p10_account_refund_review_scope(p_actor uuid, p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare op petatoe_p10_refund.operations%rowtype; c public.customer_contracts%rowtype;
begin
 if auth.role() is distinct from 'service_role' or petatoe_p0913.contract_settlement_actor_p0932e(p_actor,p_contract,'edit') is not true then raise exception 'P10_REFUND_SCOPE_DENIED' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found then return jsonb_build_object('contractId',p_contract,'state','scope_hold');end if;
 select * into op from petatoe_p10_refund.operations where contract_id=c.id and state='review_hold';
 if not found then return jsonb_build_object('contractId',c.id,'state','not_registered');end if;
 if op.customer_id<>c.customer_id or op.branch_id<>1 or op.currency<>'SAR' or not exists(select 1 from public.p10_contract_settlement_reviews s where s.id=op.review_id and s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend')) or not exists(select 1 from public.daftra_customer_links l where l.crm_id=c.customer_id and l.branch_id=1 and l.daftra_id=op.remote_client_id) then return jsonb_build_object('contractId',c.id,'state','scope_hold');end if;
 return jsonb_build_object('contractId',c.id,'state','review_hold','operationId',op.operation_id,'contractNumber',c.contract_number,'clientId',op.remote_client_id,'treasuryId',op.treasury_id,'branchId',op.branch_id,'currency',op.currency,'date',op.refund_date,'amount',to_char(op.amount,'FM999999999999990.00'),'observedExpenseId',(select x.expense_id from petatoe_p10_refund.observations x where x.operation_id=op.operation_id));
end $function$;
CREATE OR REPLACE FUNCTION public.p10_account_refund_observation_save(p_actor uuid, p_contract uuid, p_scope jsonb, p_expense bigint, p_journal bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare op petatoe_p10_refund.operations%rowtype; old petatoe_p10_refund.observations%rowtype; current_scope jsonb;
begin
 if auth.role() is distinct from 'service_role' or petatoe_p0913.contract_settlement_actor_p0932e(p_actor,p_contract,'edit') is not true then raise exception 'P10_REFUND_OBSERVATION_DENIED' using errcode='42501';end if;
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
end $function$;
DO $test$ DECLARE u record;c record;n int:=0;old_sub text:=current_setting('request.jwt.claim.sub',true);old_claims text:=current_setting('request.jwt.claims',true);BEGIN
 FOR u IN SELECT id FROM public.user_profiles WHERE is_active LOOP
 PERFORM set_config('request.jwt.claim.sub',u.id::text,true);PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u.id,'role','authenticated')::text,true);
 FOR c IN SELECT id FROM public.customers ORDER BY id LIMIT 100 LOOP
 IF petatoe_p0913.contract_actor_customer_p0932e(u.id,c.id) IS DISTINCT FROM petatoe_p0913.contract_customer_scope_p0932d(c.id) THEN RAISE EXCEPTION 'P0932E_CUSTOMER_SCOPE_PARITY';END IF;n:=n+1;
 END LOOP;END LOOP;
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);PERFORM set_config('request.jwt.claims',coalesce(old_claims,'{}'),true);
 IF petatoe_p0913.contract_receipt_actor_p0932e(NULL,gen_random_uuid()) IS NOT FALSE OR petatoe_p0913.contract_actor_scope_p0932e(NULL,gen_random_uuid()) IS NOT FALSE THEN RAISE EXCEPTION 'P0932E_INVALID_SCOPE';END IF;
 IF has_function_privilege('authenticated','public.p10_receipt_dispatch_claim_scoped(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('anon','public.p10_receipt_dispatch_verify_scoped(uuid,uuid,uuid,jsonb)','EXECUTE') OR NOT has_function_privilege('service_role','public.p10_receipt_dispatch_claim_scoped(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('authenticated','petatoe_p0913.contract_actor_scope_p0932e(uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'P0932E_ACL';END IF;
END $test$;
