-- Separate owner-approved historical credit from actual receipts. No remote financial dispatch.
DO $guard$ BEGIN
IF md5(pg_get_functiondef('petatoe_p10_refund.reserve_review(uuid, uuid, uuid, numeric, bigint, date)'::regprocedure)) <> 'bc43317e0ad43b6638503ed4774f5f9e' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_BASELINE'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_change(uuid, uuid, text, jsonb)'::regprocedure)) <> 'd0df1879bccd358b407639344c482d7d' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_BASELINE'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_financial_read(uuid)'::regprocedure)) <> 'a74b8625435cda31cd6775e482d3b5df' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_BASELINE'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_financial_submit(uuid, uuid, text, jsonb)'::regprocedure)) <> 'edcfd3ca4c3df4229a38af7b5f8c8a6e' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_BASELINE'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_operational_submit(uuid, uuid, text, jsonb)'::regprocedure)) <> '6e831cb9eccd4a7db841c7a9343593e1' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_BASELINE'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_scoped_context_p0932d(text)'::regprocedure)) <> '4ce6183fdfebe3a0996871006914a8ae' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_BASELINE'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_settlement_evidence(uuid)'::regprocedure)) <> '9d8c1c93c057a5275afa32172cf694c3' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_BASELINE'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_workspace()'::regprocedure)) <> '6fd5d9a9fd45d733c3dd3c5b02002066' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_BASELINE'; END IF;
IF md5(pg_get_functiondef('public.p10_pooled_credit_scope(uuid, uuid)'::regprocedure)) <> '428ec3ec4d7e4748201a1bb7d9975047' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_BASELINE'; END IF;
IF md5(pg_get_functiondef('public.p10_value_amend_eligible(uuid)'::regprocedure)) <> 'bf49fea42948b556f2f679e2b6351ff9' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_BASELINE'; END IF;
END $guard$;
CREATE TABLE petatoe_p0913.p10_contract_opening_credits (
 site_id bigint NOT NULL CHECK(site_id=4481171),
 branch_id integer NOT NULL CHECK(branch_id=1),
 journal_line_id bigint NOT NULL CHECK(journal_line_id>0),
 journal_id bigint NOT NULL CHECK(journal_id>0),
 journal_number text NOT NULL,
 source_kind text NOT NULL CHECK(source_kind IN ('income','refund_receipt')),
 source_id bigint NOT NULL CHECK(source_id>0),
 source_number text NOT NULL,
 source_date date NOT NULL,
 contract_id uuid NOT NULL REFERENCES public.customer_contracts(id) ON DELETE RESTRICT,
 customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
 remote_client_id bigint NOT NULL CHECK(remote_client_id>0),
 account_id bigint NOT NULL CHECK(account_id>0),
 amount numeric(14,2) NOT NULL CHECK(amount>0),
 currency text NOT NULL DEFAULT 'SAR' CHECK(currency='SAR'),
 approved_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 approval_note text NOT NULL CHECK(length(approval_note)>0),
 PRIMARY KEY(site_id,branch_id,journal_line_id),
 UNIQUE(site_id,branch_id,journal_id,account_id),
 UNIQUE(site_id,branch_id,source_kind,source_id)
);
ALTER TABLE petatoe_p0913.p10_contract_opening_credits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE petatoe_p0913.p10_contract_opening_credits FROM PUBLIC,anon,authenticated,service_role;
CREATE INDEX p10_opening_credits_contract_idx ON petatoe_p0913.p10_contract_opening_credits(contract_id);
CREATE INDEX p10_opening_credits_customer_idx ON petatoe_p0913.p10_contract_opening_credits(customer_id);
CREATE FUNCTION petatoe_p0913.contract_opening_credit_p10(p_contract uuid) RETURNS numeric LANGUAGE sql STABLE SET search_path TO '' AS $f$ SELECT coalesce(sum(amount),0) FROM petatoe_p0913.p10_contract_opening_credits WHERE contract_id=p_contract $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.contract_opening_credit_p10(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION petatoe_p10_refund.reserve_review(p_actor uuid, p_review uuid, p_operation uuid, p_amount numeric, p_treasury bigint, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare r record; old petatoe_p10_refund.operations%rowtype; v_client bigint;
begin
 if p_actor is null or auth.uid() IS DISTINCT FROM p_actor or petatoe_p0913.actor_screen_p0932c(p_actor,'contractsSettlements','edit') IS NOT TRUE then raise exception 'P10_REFUND_ADMIN_DENIED' using errcode='42501';end if;
 if p_review is null or p_operation is null or p_amount is null or p_amount<=0 or p_amount>999999999999.99 or p_amount<>round(p_amount,2) or p_treasury is null or p_treasury not between 1 and 999999999999999 or p_date is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
 select s.id,c.id contract_id,c.customer_id into r from public.p10_contract_settlement_reviews s join public.customer_contracts c on c.id=s.contract_id where s.id=p_review and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend') for share of s,c;
 if not found then raise exception 'P10_REFUND_REVIEW_HOLD';end if;
 IF petatoe_p0913.contract_settlement_actor_p0932e(p_actor,r.contract_id,'edit') IS NOT TRUE THEN RAISE EXCEPTION 'P0932E_REFUND_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||r.customer_id::text,0));
 if exists(select 1 from petatoe_p0913.p10_contract_opening_credits z where z.customer_id=r.customer_id) then raise exception 'P10_OPENING_CREDIT_REFUND_REVIEW_REQUIRED';end if;
 select l.daftra_id into strict v_client from public.daftra_customer_links l where l.crm_id=r.customer_id and l.branch_id=1 for share;
 if v_client is null or v_client not between 1 and 999999999999999 then raise exception 'P10_REFUND_LINK_HOLD';end if;
 select * into old from petatoe_p10_refund.operations where operation_id=p_operation or review_id=p_review;
 if found then
  if old.state<>'review_hold' or old.operation_id is distinct from p_operation or old.review_id is distinct from p_review or old.contract_id is distinct from r.contract_id or old.customer_id is distinct from r.customer_id or old.remote_client_id is distinct from v_client or old.amount is distinct from p_amount or old.treasury_id is distinct from p_treasury or old.refund_date is distinct from p_date or old.actor_id is distinct from p_actor then raise exception 'P10_REFUND_RESERVATION_CONFLICT';end if;
  return jsonb_build_object('state','review_hold','operationId',old.operation_id,'replay',true,'dispatchAllowed',false,'refundAllowed',false);
 end if;
 if exists(select 1 from petatoe_p10_refund.operations where customer_id=r.customer_id and state='review_hold') then raise exception 'P10_REFUND_RESERVATION_CONFLICT';end if;
 insert into petatoe_p10_refund.operations(operation_id,review_id,contract_id,customer_id,actor_id,remote_client_id,branch_id,currency,amount,treasury_id,refund_date,reference)
 values(p_operation,p_review,r.contract_id,r.customer_id,p_actor,v_client,1,'SAR',p_amount,p_treasury,p_date,'PETATOE-P10-REFUND:'||p_operation::text);
 return jsonb_build_object('state','review_hold','operationId',p_operation,'replay',false,'dispatchAllowed',false,'refundAllowed',false);
end $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_change(p_op uuid, p_contract uuid, p_kind text, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; prior public.p10_contract_changes%rowtype; s public.p10_contract_sessions%rowtype;
 a record; v uuid; sd date; st time; team uuid; car uuid; result jsonb; d date; l jsonb; n integer:=0; total numeric:=0; amount numeric; base jsonb; plans jsonb;
begin
 if (CASE p_kind WHEN 'reschedule' THEN petatoe_p0913.contract_permission_p0932d('contractsList','edit') WHEN 'extend' THEN petatoe_p0913.contract_permission_p0932d('contractsRenewals','edit') WHEN 'renewal_draft' THEN petatoe_p0913.contract_permission_p0932d('contractsRenewals','add') AND petatoe_p0913.contract_permission_p0932d('contractsNew','add') WHEN 'due_plan' THEN petatoe_p0913.contract_permission_p0932d('contractsReceipts','edit') ELSE false END) is not true then raise exception 'P0932D_CHANGE_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if p_op is null or p_contract is null or p_input is null or jsonb_typeof(p_input)<>'object' or octet_length(p_input::text)>262144 then raise exception 'P10_INVALID_CHANGE';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_CHANGE:'||p_op::text,0));
 select * into prior from public.p10_contract_changes where operation_id=p_op;
 if found then
  if prior.actor_id<>auth.uid() or prior.contract_id<>p_contract or prior.kind<>p_kind or prior.input<>p_input then raise exception 'P10_CHANGE_REPLAY_CONFLICT';end if;
  return prior.result;
 end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or not exists(select 1 from public.p10_contract_sessions where contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 if p_kind='reschedule' then
  if not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) then raise exception 'P10_BOOKING_RELEASE_HOLD';end if;
  if c.status<>'نشط' or not public.has_screen_permission('installationSchedule','edit') then raise exception 'P10_CHANGE_NOT_ALLOWED';end if;
  select * into s from public.p10_contract_sessions where contract_id=c.id and id=(p_input->>'session_id')::uuid for update;
  if not found then raise exception 'P10_SESSION_NOT_FOUND';end if;
  perform 1 from public.installation_requests where id=s.request_id for update;
  perform 1 from public.installation_execution_visits where installation_request_id=s.request_id order by id for update;
  if not public.p10_session_unstarted(s.request_id) or (select count(*) from public.installation_execution_visits where installation_request_id=s.request_id)<>1 then raise exception 'P10_SESSION_STARTED_OR_COMPLEX';end if;
  sd:=(p_input->>'date')::date;st:=(p_input->>'time')::time;team:=(p_input->>'team_id')::uuid;car:=(p_input->>'car_id')::uuid;
  if sd is null or sd<c.start_date or sd>c.end_date or st is null or st not in (time '12:00',time '14:00',time '16:00',time '18:00',time '20:00',time '22:00') or team is null or car is null then raise exception 'P10_INVALID_SLOT';end if;
  select * into a from public.installation_team_assignment_at(team,sd);
  if not found or a.appointment_car_id is distinct from car or nullif(trim(a.groomer_name),'') is null then raise exception 'P10_ASSIGNMENT_CHANGED';end if;
  perform pg_advisory_xact_lock(hashtextextended('P10_SLOT:'||sd::text||':'||st::text,0));
  v:=public.schedule_installation_request_visit(s.request_id,sd,st,team,a.groomer_name,'P10 contract reschedule');
  if v is distinct from s.initial_visit_id or not exists(select 1 from public.installation_execution_visits x where x.id=v and x.scheduled_date=sd and x.scheduled_time=st and x.installation_team_id=team) then raise exception 'P10_RESCHEDULE_READBACK';end if;
  -- Retain original agreed snapshot; current schedule follows canonical appointment.
  result:=jsonb_build_object('state','rescheduled','request_id',s.request_id,'visit_id',v,'date',sd,'time',st,'team_id',team,'car_id',car);
 elsif p_kind='extend' then
  if c.status<>'نشط' then raise exception 'P10_CHANGE_NOT_ALLOWED';end if;
  d:=(p_input->>'end_date')::date;
  if d is null or d<=c.end_date or d>c.start_date+3660 then raise exception 'P10_INVALID_EXTENSION';end if;
  update public.customer_contracts set end_date=d,updated_at=now() where id=c.id;
  result:=jsonb_build_object('state','extended','old_end',c.end_date,'end_date',d);
 elsif p_kind='renewal_draft' then
  if c.status not in ('نشط','منتهي') then raise exception 'P10_CHANGE_NOT_ALLOWED';end if;
  d:=(p_input->>'start_date')::date;
  if d is null or d<=c.end_date then raise exception 'P10_RENEWAL_START';end if;
  select payload into base from public.p10_contract_drafts where approved_contract_id=c.id;
  if base is null then raise exception 'P10_ORIGINAL_SNAPSHOT_MISSING';end if;
  -- Copy agreed sessions only; clear bookings, collections and identifiers.
  select jsonb_agg(jsonb_build_object('date',d,'time','12:00','team_id','','car_id','','duration',ss.snapshot->'duration','discount',ss.snapshot->'discount','services',ss.snapshot->'services','animals',coalesce(ss.snapshot->'animals','[]'::jsonb)) order by ss.ordinal)
  into plans from public.p10_contract_sessions ss where ss.contract_id=c.id;
  base:=jsonb_build_object('name',c.contract_type,'customer_id',c.customer_id,'neighborhood_id',base->'neighborhood_id','map_url',base->'map_url','notes','','start_date',d,'end_date',d+(c.end_date-c.start_date),'sessions',plans,'expected_total',to_char(c.contract_value,'FM999999999999990.00'),'renewal_of',c.id);
  insert into public.p10_contract_drafts(id,actor_id,customer_id,payload) values(p_op,auth.uid(),c.customer_id,base);
  insert into public.p10_contract_renewals(draft_id,previous_contract_id) values(p_op,c.id);
  result:=jsonb_build_object('state','renewal_draft','draft_id',p_op,'previous_contract_id',c.id,'bookings_created',0);
 elsif p_kind='due_plan' then
  if c.status<>'نشط' or jsonb_typeof(p_input->'rows') is distinct from 'array' or jsonb_array_length(p_input->'rows')>120 then raise exception 'P10_INVALID_DUE_PLAN';end if;
  for l in select value from jsonb_array_elements(p_input->'rows') loop
   d:=(l->>'date')::date;amount:=(l->>'amount')::numeric;
   if d is null or d<c.start_date or d>c.end_date or amount is null or amount<=0 or amount<>round(amount,2) then raise exception 'P10_INVALID_DUE_ROW';end if;
   total:=total+amount;n:=n+1;
  end loop;
  if n>0 and total<>(case when petatoe_p0913.contract_opening_credit_p10(c.id)>0 or exists(select 1 from public.p10_contract_drafts d0 where d0.approved_contract_id=c.id and d0.payload ? 'initial_due_plan') then greatest(c.contract_value-petatoe_p0913.contract_opening_credit_p10(c.id)-(select coalesce(sum(e.amount),0) from public.p10_contract_receipt_evidence e where e.contract_id=c.id),0) else c.contract_value end) then raise exception 'P10_DUE_TOTAL_MISMATCH';end if;
  delete from public.p10_contract_due_plan where contract_id=c.id;
  insert into public.p10_contract_due_plan(contract_id,ordinal,due_date,amount)
  select c.id,j.ordinality::integer,(j.value->>'date')::date,(j.value->>'amount')::numeric
  from jsonb_array_elements(p_input->'rows') with ordinality as j(value,ordinality);
  result:=jsonb_build_object('state','due_plan_saved','count',n,'planned_total',total,'receipts_created',0);
 else raise exception 'P10_UNSUPPORTED_CHANGE';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 insert into public.p10_contract_changes(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_financial_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; declared numeric; result jsonb; matched numeric; billed numeric; billed_count bigint; pending_count bigint; receipt_hold boolean; invoice_hold boolean;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_FINANCE_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found or not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;

 select coalesce(sum(e.amount) filter(where d.state='verified'),0),
        coalesce(bool_or(e.customer_id is distinct from c.customer_id OR e.currency is distinct from 'SAR' OR e.amount<=0 OR e.amount<>round(e.amount,2)),false)
 into matched,receipt_hold
 from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.contract_id=c.id;
 declared:=declared+petatoe_p0913.contract_opening_credit_p10(c.id); matched:=matched+petatoe_p0913.contract_opening_credit_p10(c.id);
 select coalesce(sum(i.final_amount) filter(where i.status='صادرة'),0),count(*) filter(where i.status='صادرة'),
 coalesce(bool_or(
   CASE WHEN i.status='صادرة' THEN
    i.customer_id is distinct from c.customer_id OR i.is_without_invoice is distinct from false OR i.final_amount is distinct from s.agreed_value
    OR NOT EXISTS(select 1 from petatoe_p12.finalization_evidence f join public.daftra_invoice_issue_requests q on q.id=f.issue join petatoe_p0913.collection_finalization cf on cf.issue=q.id where f.local_invoice=i.id and f.electronic_status='Valid' and q.request_id=s.request_id and q.status='complete' and cf.gross=i.final_amount and cf.collected=0 and cf.payment_count=0)
   WHEN i.status='ملغاة' THEN NOT EXISTS(select 1 from petatoe_p0913.correction_cycles cy where cy.original_invoice=i.id and cy.request_id=s.request_id and cy.state='released' and cy.gross=i.final_amount)
   ELSE true END),false)
 into billed,billed_count,invoice_hold
 from public.p10_contract_sessions s join public.sales_invoices i on i.installation_request_id=s.request_id where s.contract_id=c.id;
 select count(*) into pending_count from public.daftra_invoice_issue_requests q join public.p10_contract_sessions s on s.request_id=q.request_id where s.contract_id=c.id and q.status='awaiting_issue';
 invoice_hold:=invoice_hold OR EXISTS(select 1 from public.p10_contract_sessions s join public.sales_invoices i on i.installation_request_id=s.request_id and i.status='صادرة' where s.contract_id=c.id group by s.request_id having count(*)>1)
 OR EXISTS(select 1 from petatoe_p0913.correction_cycles cy join public.p10_contract_sessions s on s.request_id=cy.request_id where s.contract_id=c.id and cy.state<>'released')
 OR EXISTS(select 1 from petatoe_p0913.refund_operations ro join public.sales_invoices i on i.id=ro.local_invoice join public.p10_contract_sessions s on s.request_id=i.installation_request_id where s.contract_id=c.id)
 OR EXISTS(select 1 from petatoe_p10_refund.operations op left join petatoe_p10_refund.observations ob on ob.operation_id=op.operation_id where op.contract_id=c.id and (op.state<>'withdrawn' OR ob.operation_id is not null));
 select jsonb_build_object(
 'contract_id',c.id,'capture_ready',g.evidence_capture_ready,'dispatch_ready',false,
 'opening_credit_total',petatoe_p0913.contract_opening_credit_p10(c.id),'actual_receipt_total',declared-petatoe_p0913.contract_opening_credit_p10(c.id),'opening_credit_evidence',(select coalesce(jsonb_agg(jsonb_build_object('source_kind',z.source_kind,'source_number',z.source_number,'source_date',z.source_date,'journal_number',z.journal_number,'amount',z.amount,'approved_at',z.approved_at) order by z.source_date,z.journal_line_id),'[]'::jsonb) from petatoe_p0913.p10_contract_opening_credits z where z.contract_id=c.id),'declared_received',declared,'remaining_against_declarations',greatest(c.contract_value-declared,0),
 'remote_verified_received',null,'allocated_total',null,'refund_due',null,
 'local_contract_balance',petatoe_p0913.contract_local_balance_p10(c.contract_value,declared,matched,billed,billed_count,pending_count,receipt_hold OR invoice_hold),
 'receipts',coalesce((select jsonb_agg(to_jsonb(x) order by x.received_date,x.recorded_at,x.id) from (select id,amount,received_date,currency,method,reference,treasury_label,note,recorded_at,remote_state from public.p10_contract_receipt_evidence where contract_id=c.id) x),'[]'::jsonb),
 'reviews',coalesce((select jsonb_agg(to_jsonb(y) order by y.created_at desc) from (select id,kind,reason,snapshot,created_at,withdrawn_at,resolved_at,resolution from public.p10_contract_settlement_reviews where contract_id=c.id order by created_at desc limit 100) y),'[]'::jsonb)
 ) into result from public.p10_contract_capture_gate g where singleton;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_financial_submit(p_op uuid, p_contract uuid, p_kind text, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; old_op public.p10_contract_finance_commands%rowtype;
 amt numeric; received date; method_key text; ref text; treasury text; memo text; review_kind text; why text; review_id uuid;
 declared numeric; snapshot jsonb; result jsonb;
begin
 if (CASE p_kind WHEN 'receipt_evidence' THEN petatoe_p0913.contract_permission_p0932d('contractsReceipts','add') WHEN 'settlement_review' THEN petatoe_p0913.contract_permission_p0932d('contractsSettlements','add') WHEN 'withdraw_review' THEN petatoe_p0913.contract_permission_p0932d('contractsSettlements','edit') ELSE false END) is not true then raise exception 'P0932D_FINANCE_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if p_op is null or p_contract is null or p_input is null or jsonb_typeof(p_input)<>'object' or octet_length(p_input::text)>16000
 or p_kind is null or p_kind not in ('receipt_evidence','settlement_review','withdraw_review') then raise exception 'P10_INVALID_FINANCE_COMMAND';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_FINANCE:'||p_op::text,0));
 select * into old_op from public.p10_contract_finance_commands where operation_id=p_op;
 if found then
  if old_op.actor_id<>auth.uid() or old_op.contract_id<>p_contract or old_op.kind<>p_kind or old_op.input<>p_input then raise exception 'P10_FINANCE_REPLAY_CONFLICT';end if;
  return old_op.result;
 end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 if p_kind='receipt_evidence' then
  if not exists(select 1 from public.p10_contract_capture_gate where singleton and evidence_capture_ready) then raise exception 'P10_CAPTURE_RELEASE_HOLD';end if;
  if c.status not in ('نشط','منتهي') then raise exception 'P10_RECEIPT_CONTRACT_STATE';end if;
  if p_input-'amount'-'received_date'-'method'-'reference'-'treasury_label'-'note'-'actual_received'<>'{}'::jsonb or p_input->'actual_received' is distinct from 'true'::jsonb then raise exception 'P10_ACTUAL_RECEIPT_REQUIRED';end if;
  if coalesce(p_input->>'amount','') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or coalesce(p_input->>'received_date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'P10_INVALID_RECEIPT';end if;
  amt:=(p_input->>'amount')::numeric;received:=(p_input->>'received_date')::date;method_key:=p_input->>'method';
  ref:=trim(coalesce(p_input->>'reference',''));treasury:=trim(coalesce(p_input->>'treasury_label',''));memo:=trim(coalesce(p_input->>'note',''));
  if amt<=0 or received>(now() at time zone 'Asia/Riyadh')::date or received<'2000-01-01'::date or method_key is null or method_key not in ('cash','bank','card','online','cheque') or length(ref) not between 1 and 160 or length(treasury) not between 1 and 120 or length(memo)>1000 then raise exception 'P10_INVALID_RECEIPT';end if;
  if exists(select 1 from public.p10_contract_settlement_reviews x where x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  select coalesce(sum(r.amount),0)+petatoe_p0913.contract_opening_credit_p10(c.id) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
  if declared+amt>c.contract_value then raise exception 'P10_RECEIPT_EXCEEDS_CONTRACT';end if;
  if exists(select 1 from public.p10_contract_receipt_evidence r where r.method=method_key and lower(trim(r.reference))=lower(ref)) then raise exception 'P10_RECEIPT_REFERENCE_EXISTS';end if;
  insert into public.p10_contract_receipt_evidence(id,contract_id,customer_id,actor_id,amount,received_date,method,reference,treasury_label,note)
  values(p_op,c.id,c.customer_id,auth.uid(),amt,received,method_key,ref,treasury,memo);
  result:=jsonb_build_object('state','receipt_evidence_saved','receipt_id',p_op,'remote_state','not_dispatched','declared_received',declared+amt,'remote_payment_created',false);
 elsif p_kind='settlement_review' then
  if c.status<>'نشط' then raise exception 'P10_REVIEW_CONTRACT_STATE';end if;
  review_kind:=p_input->>'kind';why:=trim(coalesce(p_input->>'reason',''));
  if p_input-'kind'-'reason'<>'{}'::jsonb or review_kind is null or review_kind not in ('pause','cancel','amend') or length(why) not between 1 and 1000 then raise exception 'P10_INVALID_REVIEW';end if;
  if exists(select 1 from public.p10_contract_settlement_reviews x where x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  -- Snapshot is a review artifact, not a financial balance or authorisation to cancel.
  snapshot:=public.p10_contract_detail(c.id);
  select coalesce(sum(r.amount),0)+petatoe_p0913.contract_opening_credit_p10(c.id) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
  snapshot:=jsonb_build_object('contract',snapshot->'contract','sessions',snapshot->'sessions','invoices',snapshot->'invoices','due_plan',snapshot->'due_plan','declared_received',declared,'remote_verified_received',null,'refund_due',null,'execution_authorized',false);
  insert into public.p10_contract_settlement_reviews(id,contract_id,actor_id,kind,reason,snapshot) values(p_op,c.id,auth.uid(),review_kind,why,snapshot);
  result:=jsonb_build_object('state','review_saved','review_id',p_op,'appointments_changed',false,'refund_created',false);
 else
  if p_input-'review_id'<>'{}'::jsonb then raise exception 'P10_INVALID_REVIEW';end if;
  review_id:=(p_input->>'review_id')::uuid;
  update public.p10_contract_settlement_reviews x set withdrawn_at=now(),withdrawn_by=auth.uid() where x.id=review_id and x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null;
  if not found then raise exception 'P10_OPEN_REVIEW_NOT_FOUND';end if;
  result:=jsonb_build_object('state','review_withdrawn','review_id',review_id,'appointments_changed',false,'refund_created',false);
 end if;
 insert into public.p10_contract_finance_commands(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_operational_submit(p_op uuid, p_contract uuid, p_kind text, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; prior public.p10_contract_operational_commands%rowtype;
 rev public.p10_contract_settlement_reviews%rowtype; hold_state text; result jsonb; detail_now jsonb; affected integer; held_ids uuid[]; pending_review uuid;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','edit')) is not true then raise exception 'P0932D_SETTLEMENT_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if p_op is null or p_contract is null or p_kind is null or p_kind not in ('execute_review','resume','hold_for_settlement') or p_input is null or jsonb_typeof(p_input)<>'object' then raise exception 'P10_INVALID_OPERATION';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_OPERATIONAL:'||p_op::text,0));
 select * into prior from public.p10_contract_operational_commands where operation_id=p_op;
 if found then
  if prior.actor_id<>auth.uid() or prior.contract_id<>p_contract or prior.kind<>p_kind or prior.input<>p_input then raise exception 'P10_OPERATIONAL_REPLAY_CONFLICT';end if;
  return prior.result;
 end if;
 if not exists(select 1 from public.p10_contract_operational_gate where singleton and ready) or not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) then raise exception 'P10_OPERATIONAL_RELEASE_HOLD';end if;
 if public.has_screen_permission('installationSchedule','edit') is distinct from true then raise exception 'P10_PERMISSION_DENIED' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or c.status<>'نشط' or not exists(select 1 from public.p10_contract_sessions where contract_id=c.id) then raise exception 'P10_CONTRACT_STATE_HOLD';end if;
 perform 1 from public.installation_requests r join public.p10_contract_sessions s on s.request_id=r.id where s.contract_id=c.id order by r.id for update of r;
 perform 1 from public.installation_execution_visits v join public.p10_contract_sessions s on s.request_id=v.installation_request_id where s.contract_id=c.id order by v.id for update of v;
 select h.state,h.request_ids,h.pending_review_id into hold_state,held_ids,pending_review from public.p10_contract_operational_holds h where h.contract_id=c.id for update;
 if p_kind='resume' then
  if p_input<>'{}'::jsonb or hold_state is distinct from 'paused' then raise exception 'P10_NOT_PAUSED';end if;
  if pending_review is not null and exists(select 1 from public.p10_contract_settlement_reviews x where x.id=pending_review and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  if exists(select 1 from public.installation_requests r where r.id=any(held_ids) and (r.scheduled_date is null or r.scheduled_time is null or (r.scheduled_date+r.scheduled_time)<=(now() at time zone 'Asia/Riyadh'))) then raise exception 'P10_PAUSED_SLOTS_EXPIRED_REVIEW_REQUIRED';end if;
  delete from public.p10_contract_operational_holds where contract_id=c.id;
  result:=jsonb_build_object('state','resumed','appointments_changed',false,'refund_created',false);
 else
  if p_input-'review_id'<>'{}'::jsonb or hold_state is not null then raise exception 'P10_OPERATIONAL_INPUT_OR_HOLD';end if;
  select * into rev from public.p10_contract_settlement_reviews x where x.id=(p_input->>'review_id')::uuid and x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null for update;
  if not found or rev.kind not in ('pause','cancel') or (p_kind='hold_for_settlement' and rev.kind<>'cancel') then raise exception 'P10_REVIEW_NOT_EXECUTABLE';end if;
  detail_now:=public.p10_contract_detail(c.id);
  if detail_now->'sessions' is distinct from rev.snapshot->'sessions' or detail_now->'contract' is distinct from rev.snapshot->'contract' or detail_now->'invoices' is distinct from rev.snapshot->'invoices' or detail_now->'due_plan' is distinct from rev.snapshot->'due_plan' then raise exception 'P10_REVIEW_SNAPSHOT_STALE';end if;
  if rev.kind='cancel' and p_kind='execute_review' then
   if exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id and (not public.p10_session_unstarted(s.request_id) or (select count(*) from public.installation_execution_visits v where v.installation_request_id=s.request_id)<>1 or exists(select 1 from public.daftra_invoice_issue_requests q where q.request_id=s.request_id))) then raise exception 'P10_PROTECTED_SESSIONS_REVIEW_REQUIRED';end if;
   select array_agg(s.request_id order by s.request_id) into held_ids from public.p10_contract_sessions s where s.contract_id=c.id;
   if petatoe_p0913.contract_opening_credit_p10(c.id)>0 or exists(select 1 from public.p10_contract_receipt_evidence r where r.contract_id=c.id) or jsonb_array_length(detail_now->'invoices')<>0 then raise exception 'P10_FINANCIAL_SETTLEMENT_REQUIRED';end if;
   update public.installation_execution_visits v set status='ملغاة' from public.p10_contract_sessions s where s.contract_id=c.id and s.request_id=v.installation_request_id;
   update public.installation_requests r set status='ملغي' from public.p10_contract_sessions s where s.contract_id=c.id and s.request_id=r.id;
   update public.customer_contracts set status='ملغي',updated_at=now() where id=c.id;
   if exists(select 1 from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id join public.installation_execution_visits v on v.id=s.initial_visit_id where s.contract_id=c.id and (r.status<>'ملغي' or v.status<>'ملغاة')) then raise exception 'P10_CANCEL_READBACK';end if;
   hold_state:='cancelled';
  else
   hold_state:='paused';held_ids:=public.p10_future_hold_requests(c.id);
   if cardinality(held_ids)=0 then raise exception 'P10_NO_ELIGIBLE_FUTURE_SESSIONS';end if;
   if p_kind='hold_for_settlement' then pending_review:=rev.id;end if;
  end if;
  insert into public.p10_contract_operational_holds(contract_id,state,reason,actor_id,request_ids,pending_review_id) values(c.id,hold_state,rev.reason,auth.uid(),held_ids,pending_review);
  if pending_review is null then update public.p10_contract_settlement_reviews set resolved_at=now(),resolved_by=auth.uid(),resolution=hold_state where id=rev.id;end if;
  affected:=cardinality(held_ids);
  result:=jsonb_build_object('state',hold_state,'session_count',affected,'settlement_pending',pending_review is not null,'appointments_changed',hold_state='cancelled','reservations_retained',hold_state='paused','refund_created',false);
 end if;
 insert into public.p10_contract_operational_commands(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_scoped_context_p0932d(p_screen text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE w jsonb; b jsonb; a jsonb; show_drafts boolean; show_customers boolean; show_teams boolean; show_routes boolean;
BEGIN
 IF p_screen IS NULL OR p_screen NOT IN ('contractsNew','contractsList','contractsReceipts','contractsRenewals','contractsSettlements','contractsTemplates','contractsSettings') OR petatoe_p0913.contract_permission_p0932d(p_screen,'view') IS NOT TRUE THEN RAISE EXCEPTION 'P0932D_SCREEN_DENIED' USING ERRCODE='42501'; END IF;
 show_drafts:=p_screen IN ('contractsNew','contractsList','contractsRenewals') AND petatoe_p0913.contract_permission_p0932d('contractsNew','view');
 show_customers:=p_screen='contractsNew' AND (petatoe_p0913.contract_permission_p0932d('contractsNew','add') OR petatoe_p0913.contract_permission_p0932d('contractsNew','edit'));
 show_teams:=p_screen IN ('contractsNew','contractsList','contractsSettlements') AND (petatoe_p0913.contract_permission_p0932d(p_screen,'add') OR petatoe_p0913.contract_permission_p0932d(p_screen,'edit'));
 show_routes:=p_screen IN ('contractsNew','contractsReceipts','contractsSettlements') AND petatoe_p0913.contract_permission_p0932d('contractsReceipts','view');
 SELECT jsonb_build_object('booking_ready',g.booking_ready,'financial_ready',g.financial_ready,
 'drafts',coalesce((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.updated_at DESC) FROM (SELECT id,customer_id,revision,payload,approved_contract_id,updated_at FROM public.p10_contract_drafts WHERE show_drafts AND actor_id=auth.uid() AND petatoe_p0913.contract_customer_scope_p0932d(customer_id) ORDER BY updated_at DESC LIMIT 200)d),'[]'::jsonb),
 'contracts',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.created_at DESC) FROM (SELECT c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,c.customer_id,c.contract_type,c.start_date,c.end_date,c.contract_value,c.status,c.created_at,(SELECT count(*) FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) session_count, CASE WHEN (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) IS TRUE THEN ((SELECT coalesce(sum(e.amount),0) FROM public.p10_contract_receipt_evidence e WHERE e.contract_id=c.id)+petatoe_p0913.contract_opening_credit_p10(c.id)) ELSE NULL END AS received_total, CASE WHEN (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) IS TRUE THEN (SELECT count(DISTINCT s.id) FROM public.p10_contract_sessions s JOIN public.sales_invoices i ON i.installation_request_id=s.request_id AND i.status='صادرة' WHERE s.contract_id=c.id) ELSE NULL END AS billed_sessions FROM public.customer_contracts c WHERE p_screen IN ('contractsList','contractsReceipts','contractsRenewals','contractsSettlements') AND petatoe_p0913.contract_scope_p0932d(c.id) AND EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) ORDER BY c.created_at DESC LIMIT 200)c),'[]'::jsonb)) INTO w FROM public.p10_contract_release_gate g WHERE singleton;
 SELECT jsonb_build_object(
 'customers',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.customer_name,'neighborhood_id',c.neighborhood_id) ORDER BY c.customer_name) FROM public.customers c WHERE show_customers AND petatoe_p0913.contract_customer_scope_p0932d(c.id)),'[]'::jsonb),
 'neighborhoods',coalesce((SELECT jsonb_agg(jsonb_build_object('id',n.id,'name',n.name) ORDER BY n.name) FROM public.installation_neighborhoods n WHERE n.is_active AND show_customers),'[]'::jsonb),
 'services',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'default_price',s.default_price) ORDER BY s.name) FROM public.installation_service_types s WHERE s.is_active AND p_screen IN ('contractsNew','contractsTemplates','contractsSettlements')),'[]'::jsonb),
 'receipt_routes',coalesce((SELECT jsonb_agg(jsonb_build_object('method',r.method,'treasury_label',r.treasury_label) ORDER BY r.method) FROM public.p10_receipt_routes r WHERE r.approved AND r.branch_id=1 AND show_routes),'[]'::jsonb),
 'teams',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'car_id',t.appointment_car_id,'car_name',a.name) ORDER BY t.name) FROM public.installation_teams t JOIN public.appointment_cars a ON a.id=t.appointment_car_id WHERE show_teams AND t.status NOT IN ('غير نشطة','إجازة') AND a.is_active AND (public.current_user_role()<>'viewer' OR public.can_access_installation_team(t.id))),'[]'::jsonb)) INTO b;
 SELECT jsonb_build_object('templates',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.updated_at DESC) FROM (SELECT id,name,duration_days,revision,sessions,archived,updated_at FROM public.p10_contract_templates WHERE NOT archived AND p_screen IN ('contractsNew','contractsTemplates') AND petatoe_p0913.contract_permission_p0932d('contractsTemplates','view') ORDER BY updated_at DESC LIMIT 200)t),'[]'::jsonb),'sessions','[]'::jsonb,'counts',jsonb_build_object('contracts',0,'sessions',0,'completed',0,'contracted_value',0)) INTO a;
 RETURN jsonb_build_object('workspace',w,'catalog',b,'admin',a);
END $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_settlement_evidence(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; result jsonb; eligible uuid[]; declared numeric; verified numeric; unknown_amount numeric; unsent numeric; remote_link boolean;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_SETTLEMENT_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if public.has_screen_permission('contractsSettlements','view') is distinct from true then raise exception 'P10_SETTLEMENT_EVIDENCE_DENIED' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract and exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract);
 if not found then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 eligible:=public.p10_future_hold_requests(p_contract);
 select coalesce(sum(e.amount),0),coalesce(sum(e.amount) filter(where d.state='verified'),0),coalesce(sum(e.amount) filter(where d.state='sent_unknown'),0),coalesce(sum(e.amount) filter(where d.receipt_id is null),0)
 into declared,verified,unknown_amount,unsent from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.contract_id=c.id;
 declared:=declared+petatoe_p0913.contract_opening_credit_p10(c.id); verified:=verified+petatoe_p0913.contract_opening_credit_p10(c.id);
 select count(*)=1 into remote_link from public.daftra_customer_links l where l.crm_id=c.customer_id and l.branch_id=1 and l.daftra_id>0;
 with sessions as (
 select s.id,s.request_id,s.ordinal,s.agreed_value,r.status,
 case when s.request_id=any(eligible) then 'eligible_future' when exists(select 1 from public.sales_invoices i where i.installation_request_id=s.request_id) then 'invoice_history' when exists(select 1 from public.daftra_invoice_issue_requests q where q.request_id=s.request_id) then 'issuance_history' else 'protected_other' end as category
 from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where s.contract_id=c.id
 ), totals as (
 select coalesce(sum(agreed_value),0) agreed,coalesce(sum(agreed_value) filter(where category='eligible_future'),0) future,coalesce(sum(agreed_value) filter(where category<>'eligible_future'),0) protected,count(*) filter(where category='eligible_future') future_count from sessions
 )
 select jsonb_build_object('contract_id',c.id,'as_of',now(),'contract_value',c.contract_value,'session_total',totals.agreed,'session_total_matches',totals.agreed=c.contract_value,
 'future_agreed_value',totals.future,'protected_agreed_value',totals.protected,'future_count',totals.future_count,
 'opening_credit_total',petatoe_p0913.contract_opening_credit_p10(c.id),'declared_received',declared,'previously_matched_received',verified,'unknown_dispatch_amount',unknown_amount,'unsent_amount',unsent,
 'linked_customer',remote_link,'financial_state','review_required','refund_due',null,'allocation_allowed',false,'refund_allowed',false,
 'sessions',(select coalesce(jsonb_agg(to_jsonb(s) order by s.ordinal),'[]'::jsonb) from sessions s),
 'invoice_history_count',(select count(*) from public.sales_invoices i join sessions s on s.request_id=i.installation_request_id),
 'issue_history_count',(select count(*) from public.daftra_invoice_issue_requests q join sessions s on s.request_id=q.request_id))
 into result from totals;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 perform public.p10_assert_admin();
 select jsonb_build_object(
 'booking_ready',g.booking_ready,'financial_ready',g.financial_ready,
 'drafts',coalesce((select jsonb_agg(to_jsonb(d) order by d.updated_at desc) from (select id,customer_id,revision,payload,approved_contract_id,updated_at from public.p10_contract_drafts where actor_id=auth.uid() order by updated_at desc limit 200) d),'[]'::jsonb),
 'contracts',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from (select c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,c.customer_id,c.contract_type,c.start_date,c.end_date,c.contract_value,c.status,c.created_at,(select count(*) from public.p10_contract_sessions s where s.contract_id=c.id) session_count, CASE WHEN (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) IS TRUE THEN ((SELECT coalesce(sum(e.amount),0) FROM public.p10_contract_receipt_evidence e WHERE e.contract_id=c.id)+petatoe_p0913.contract_opening_credit_p10(c.id)) ELSE NULL END AS received_total, CASE WHEN (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) IS TRUE THEN (SELECT count(DISTINCT s.id) FROM public.p10_contract_sessions s JOIN public.sales_invoices i ON i.installation_request_id=s.request_id AND i.status='صادرة' WHERE s.contract_id=c.id) ELSE NULL END AS billed_sessions from public.customer_contracts c where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) order by c.created_at desc limit 200) c),'[]'::jsonb)
 ) into result from public.p10_contract_release_gate g where singleton;
 return result;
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
 if exists(select 1 from petatoe_p0913.p10_contract_opening_credits z where z.customer_id=c.customer_id) then return jsonb_build_object('contractId',c.id,'reason','P10_OPENING_CREDIT_LEDGER_REVIEW_REQUIRED','ready',false);end if;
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

CREATE OR REPLACE FUNCTION public.p10_value_amend_eligible(p_contract uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from public.customer_contracts c where c.id=p_contract and c.status='نشط')
 and exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract)
 and not exists(select 1 from public.p10_contract_operational_holds h where h.contract_id=p_contract)
 and petatoe_p0913.contract_opening_credit_p10(p_contract)=0
 and not exists(select 1 from public.p10_contract_receipt_evidence r where r.contract_id=p_contract)
 and not exists(select 1 from public.p10_contract_due_plan d where d.contract_id=p_contract)
 and not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract and
  (not public.p10_session_unstarted(s.request_id) or (select count(*) from public.installation_execution_visits v where v.installation_request_id=s.request_id)<>1
   or exists(select 1 from public.daftra_invoice_issue_requests q where q.request_id=s.request_id)
   or exists(select 1 from public.installation_collection_receipt_evidence e where e.request_id=s.request_id)
   or exists(select 1 from public.installation_execution_visit_services v where v.visit_id=s.initial_visit_id and coalesce(v.executed_quantity,0)<>0)))
$function$;
DO $verify$ BEGIN
IF (SELECT proacl::text FROM pg_proc WHERE oid='petatoe_p10_refund.reserve_review(uuid, uuid, uuid, numeric, bigint, date)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres}' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_ACL'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_change(uuid, uuid, text, jsonb)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_ACL'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_financial_read(uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,service_role=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_ACL'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_financial_submit(uuid, uuid, text, jsonb)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,service_role=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_ACL'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_operational_submit(uuid, uuid, text, jsonb)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,service_role=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_ACL'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_scoped_context_p0932d(text)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_ACL'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_settlement_evidence(uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_ACL'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_workspace()'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_ACL'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_pooled_credit_scope(uuid, uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_ACL'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_value_amend_eligible(uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres}' THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_ACL'; END IF;
IF has_table_privilege('authenticated','petatoe_p0913.p10_contract_opening_credits','SELECT') OR has_table_privilege('anon','petatoe_p0913.p10_contract_opening_credits','SELECT') OR has_table_privilege('service_role','petatoe_p0913.p10_contract_opening_credits','INSERT') OR has_function_privilege('authenticated','petatoe_p0913.contract_opening_credit_p10(uuid)','EXECUTE') THEN RAISE EXCEPTION 'P10_OPENING_CREDIT_GRANT'; END IF;
END $verify$;