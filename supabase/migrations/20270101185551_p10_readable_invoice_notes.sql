-- Versioned readable notes; retain immutable older plans and idempotency reference.
LOCK TABLE public.daftra_invoice_issue_requests IN SHARE ROW EXCLUSIVE MODE;
DO $guard$ BEGIN
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE created_at >= '2027-01-01 18:55:51.563114+00'::timestamptz) THEN RAISE EXCEPTION 'P10_INVOICE_DISPLAY_CUTOVER_RACE';END IF;
 IF md5(pg_get_functiondef('petatoe_p0913.build_paid_service_plan(uuid)'::regprocedure)) <> '151ead590f9eca9b618d59dd46557f50' THEN RAISE EXCEPTION 'P10_INVOICE_DISPLAY_BASELINE';END IF;
IF md5(pg_get_functiondef('public.daftra_p0930_known_customer_documents(uuid, uuid, bigint)'::regprocedure)) <> 'b31978620f0cbf7e933376e747bc8318' THEN RAISE EXCEPTION 'P10_INVOICE_DISPLAY_BASELINE';END IF;
IF md5(pg_get_functiondef('public.p10_pooled_credit_scope(uuid, uuid)'::regprocedure)) <> '92fffd81e2e3cc4120588c5671c2cee0' THEN RAISE EXCEPTION 'P10_INVOICE_DISPLAY_BASELINE';END IF;
END $guard$;
CREATE OR REPLACE FUNCTION petatoe_p0913.build_paid_service_plan(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s jsonb; x jsonb; c record; rr petatoe_p0913.route_review%ROWTYPE; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; source bigint; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid; display_plan jsonb; display_note jsonb; appointment_no text; display_contract text;
BEGIN
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 s:=q.snapshot;
 IF s->>'planSchemaVersion'='3' THEN RETURN petatoe_p0913.build_fixed_discount_plan(q.id,q.request_id,q.anchor_visit_id,q.visit_ids,s,q.snapshot_sha256); END IF;
 IF s->>'planSchemaVersion'='2' THEN
  display_plan:=petatoe_p0913.build_expanded_plan(q.id,q.request_id,q.anchor_visit_id,q.visit_ids,s,q.snapshot_sha256);
  IF q.created_at >= '2027-01-01 18:55:51.563114+00'::timestamptz AND display_plan#>>'{intent,roundingContract}'='EXPANDED_COLLECTION_V4' THEN
   SELECT r.request_number INTO STRICT appointment_no FROM public.installation_requests r WHERE r.id=q.request_id;
   IF coalesce(appointment_no,'') !~ '^INS-[0-9]{4}-[0-9]{6,12}$' THEN RAISE EXCEPTION 'P10_INVOICE_DISPLAY_REFERENCE_HOLD'; END IF;
   display_note:=jsonb_build_object('appointmentNumber',appointment_no);
   IF (display_plan->'intent') ? 'contractSession' THEN
    SELECT petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) INTO STRICT display_contract FROM public.customer_contracts c JOIN public.p10_contract_sessions cs ON cs.contract_id=c.id WHERE cs.request_id=q.request_id;
    IF coalesce(display_contract,'') !~ '^CTR-[0-9]{4}-[0-9]{7,12}$' THEN RAISE EXCEPTION 'P10_INVOICE_DISPLAY_REFERENCE_HOLD'; END IF;
    display_note:=display_note||jsonb_build_object('contractDisplayNumber',display_contract);
   END IF;
   display_plan:=jsonb_set(display_plan,'{intent,invoiceDisplay}',display_note,true);
  END IF;
  RETURN display_plan;
 END IF;
 IF s ? 'planSchemaVersion' THEN RAISE EXCEPTION 'P0919F_PLAN_VERSION_HOLD'; END IF;
 IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR (s->>'requestDiscount')::numeric IS DISTINCT FROM 0::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 100 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')<>1 THEN RAISE EXCEPTION 'P0913_UNSUPPORTED_PLAN'; END IF;
 day:=(s->>'executionDate')::date;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ids FROM unnest(q.visit_ids) v;
 IF coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR cardinality(ids) IS DISTINCT FROM cardinality(q.visit_ids) THEN RAISE EXCEPTION 'P0913_VISITS'; END IF;
 SELECT d.daftra_id INTO STRICT customer FROM public.daftra_customer_links d WHERE d.crm_id=(s->>'customerId')::uuid AND d.branch_id=1;
 SELECT d.daftra_id INTO STRICT source FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 WHERE h.installation_team_id=(s->>'teamId')::uuid AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day);
 SELECT * INTO STRICT rr FROM petatoe_p0913.route_review WHERE source_id=source;
 FOR x IN SELECT value FROM jsonb_array_elements(s->'lines') LOOP
 SELECT d.daftra_id,d.observation INTO STRICT c FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(x->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active;
 -- Scoped approval checked after quantity and price normalization.
 qty:=(x->>'quantity')::numeric; net_unit:=(x->>'unitPrice')::numeric;
 IF qty IS NULL OR qty<=0 OR qty<>trunc(qty) OR net_unit IS NULL OR net_unit<=0 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0913_LINE_AMOUNT'; END IF;
 gross_unit:=round(net_unit*1.15,2);
 IF NOT petatoe_p0913.service_contract_eligible((x->>'typeId')::uuid,c.daftra_id,qty,gross_unit,source,rr.store_id,jsonb_array_length(s->'lines')) THEN RAISE EXCEPTION 'P0913_ITEM_REVIEW_REQUIRED'; END IF;
 IF round(gross_unit*qty/1.15,2)<>net_unit*qty THEN RAISE EXCEPTION 'P0913_LINE_ROUNDING'; END IF;
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00')));
 END LOOP;
 receipt:=s->'receipts'->0;
 SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=receipt->>'paymentMethod';
 IF net_total IS DISTINCT FROM (s->>'net')::numeric OR gross_total IS DISTINCT FROM (s->>'gross')::numeric OR gross_total IS DISTINCT FROM (receipt->>'amount')::numeric OR ((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day OR coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]*$' THEN RAISE EXCEPTION 'P0913_FINANCIAL_TOTAL'; END IF;
 ref:=substr(petatoe_p0913.correction_invoice_scope(ids,q.id::text),8);
 pay:=md5('p090607e:payment:'||q.id::text||':'||(receipt->>'eventId'))::uuid;
 RETURN jsonb_build_object('schemaVersion',1,'environment','production','requestId',q.request_id,'anchorVisitId',q.anchor_visit_id,'issueRequestId',q.id,'snapshotSha256',q.snapshot_sha256,'intent',jsonb_build_object('reference','PETATOE-'||ref,'executionDate',day::text,'branchId','1','clientId',customer::text,'storeId',rr.store_id::text,'sourceId',source::text,'gross',to_char(gross_total,'FM999999999999990.00'),'net',to_char(net_total,'FM999999999999990.00'),'vat',to_char(gross_total-net_total,'FM999999999999990.00'),'lines',lines),'paymentEvents',jsonb_build_array(jsonb_build_object('paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',day::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(gross_total,'FM999999999999990.00'))));
END $function$;

CREATE OR REPLACE FUNCTION public.daftra_p0930_known_customer_documents(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p jsonb; inv jsonb; output jsonb:='[]'::jsonb; meta jsonb; display jsonb; matches integer;
begin
 -- Original guard retains its actor/service role, revision, snapshot and customer scope validation.
 p:=public.p10_known_customer_documents_original(p_actor,p_issue,p_revision);
 if jsonb_typeof(p->'invoices') is distinct from 'array' then raise exception 'P10_KNOWN_DOCUMENT_SHAPE_HOLD';end if;
 for inv in select value from jsonb_array_elements(p->'invoices') loop
  select count(*),max((l.plan#>'{intent,contractSession}')::text)::jsonb,max((l.plan#>'{intent,invoiceDisplay}')::text)::jsonb into matches,meta,display
  from public.daftra_p0906_operation_ledger l
  where l.state='complete' and l.remote_id::text=inv->>'id' and l.plan#>>'{intent,reference}'=inv->>'reference'
  and ((l.plan->'intent') ? 'contractSession' or (l.plan->'intent') ? 'invoiceDisplay');
  if matches>1 then raise exception 'P10_KNOWN_CONTRACT_DOCUMENT_AMBIGUOUS';end if;
  if matches=1 and meta is not null then inv:=inv||jsonb_build_object('contractSession',meta);end if;
  if matches=1 and display is not null then inv:=inv||jsonb_build_object('invoiceDisplay',display);end if;
  output:=output||jsonb_build_array(inv);
 end loop;
 return jsonb_set(p,'{invoices}',output,false);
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
 if exists(select 1 from petatoe_p0913.p10_contract_opening_credits z where z.customer_id=c.customer_id) and n<>1 then
  -- Still not ready for allocation/refund audit. Only the read-only ledger report may use this identity.
  return jsonb_build_object('contractId',c.id,'reason','P10_OPENING_CREDIT_LEDGER_REVIEW_REQUIRED','ready',false,'ledgerReportReady',n=1,'clientId',case when n=1 then client else null end,'singleActiveContract',c.status='نشط' and (select count(*) from public.customer_contracts x where x.customer_id=c.customer_id and x.status='نشط')=1);
 end if;
 if n<>1 then return jsonb_build_object('contractId',c.id,'reason','P10_POOLED_CUSTOMER_LINK_HOLD','ready',false);end if;
 if (select count(*) from public.p10_contract_sessions where contract_id=c.id)>120 or (select count(*) from public.p10_contract_receipt_evidence where customer_id=c.customer_id)>1000 then raise exception 'P10_POOLED_SCOPE_LIMIT';end if;
 -- A local invoice without uniquely bound finalization is not a known remote document.
 with docs as (
 select s.id,s.ordinal,s.agreed_value,not public.p10_session_unstarted(s.request_id) as protected,
 (select count(*) from public.sales_invoices i where i.installation_request_id=s.request_id) as local_count,
 (select count(*) from public.daftra_invoice_issue_requests q where q.request_id=s.request_id) as issue_count,
 (select count(*) from public.daftra_invoice_issue_requests q join petatoe_p12.finalization_evidence f on f.issue=q.id join public.sales_invoices i on i.id=f.local_invoice where q.request_id=s.request_id and q.status='complete' and q.anchor_visit_id=s.initial_visit_id and i.installation_request_id=s.request_id and i.customer_id=c.customer_id and i.final_amount=s.agreed_value and i.is_without_invoice=false and f.electronic_status='Valid' and f.remote_invoice>0 and f.remote_payment is null and f.payment_journal is null) as verified_count,
 (select min(f.remote_invoice) from public.daftra_invoice_issue_requests q join petatoe_p12.finalization_evidence f on f.issue=q.id join public.sales_invoices i on i.id=f.local_invoice where q.request_id=s.request_id and q.status='complete' and q.anchor_visit_id=s.initial_visit_id and i.installation_request_id=s.request_id and i.customer_id=c.customer_id and i.final_amount=s.agreed_value and i.is_without_invoice=false and f.electronic_status='Valid' and f.remote_invoice>0 and f.remote_payment is null and f.payment_journal is null) as remote_id
 ,(select l.plan#>'{intent,invoiceDisplay}' from public.daftra_p0906_operation_ledger l join public.daftra_invoice_issue_requests q on q.id::text=l.plan->>'issueRequestId' join petatoe_p12.finalization_evidence f on f.issue=q.id and f.remote_invoice::text=l.remote_id::text where q.request_id=s.request_id and q.status='complete' and l.state='complete' and (l.plan->'intent') ? 'invoiceDisplay') as invoice_display
 from public.p10_contract_sessions s where s.contract_id=c.id
 )
 select jsonb_build_object('contractId',c.id,'customerId',c.customer_id,'clientId',client,'contractNumber',c.contract_number,'contractDisplayNumber',petatoe_p0913.contract_display_number_p10(c.id,c.contract_number),'ready',true,'reason','P10_POOLED_SCOPE_READY','sessions',coalesce(jsonb_agg(jsonb_build_object('ordinal',ordinal,'amount',to_char(agreed_value,'FM999999999999990.00'),'protected',protected,'state',case when local_count=0 and issue_count=0 then 'unissued' when local_count=1 and issue_count=1 and verified_count=1 then 'linked' else 'review' end,'remoteId',case when local_count=1 and issue_count=1 and verified_count=1 then remote_id else null end,'invoiceDisplay',case when local_count=1 and issue_count=1 and verified_count=1 then invoice_display else null end) order by ordinal),'[]'::jsonb))
 into result from docs;
 if exists(select 1 from petatoe_p0913.p10_contract_opening_credits z where z.customer_id=c.customer_id) then
  return result||jsonb_build_object('reason','P10_OPENING_CREDIT_LEDGER_REVIEW_REQUIRED','ready',false,'ledgerReportReady',true,'singleActiveContract',c.status='نشط' and (select count(*) from public.customer_contracts x where x.customer_id=c.customer_id and x.status='نشط')=1);
 end if;
 select count(*) into pending from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.customer_id=c.customer_id and (d.state is distinct from 'verified' or d.remote_id is null);
 return result||jsonb_build_object('contractValue',to_char(c.contract_value,'FM999999999999990.00'),'refundEvidence',(select coalesce(jsonb_agg(jsonb_build_object('operationId',o.operation_id,'amount',to_char(o.amount,'FM999999999999990.00'),'date',o.refund_date,'journalId',v.journal_id,'expenseId',v.expense_id) order by o.operation_id),'[]'::jsonb) from petatoe_p10_refund.operations o join petatoe_p10_refund.observations v on v.operation_id=o.operation_id where o.contract_id=c.id),'pendingReceiptCount',pending,'knownReceipts',(select coalesce(jsonb_agg(jsonb_build_object('remoteId',d.remote_id,'plan',d.plan,'contractId',e.contract_id) order by e.id),'[]'::jsonb) from public.p10_contract_receipt_evidence e join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.customer_id=c.customer_id and d.state='verified'));
end $function$;
DO $check$ BEGIN
 IF (SELECT proacl::text FROM pg_proc WHERE oid='petatoe_p0913.build_paid_service_plan(uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres}' THEN RAISE EXCEPTION 'P10_INVOICE_DISPLAY_ACL';END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.daftra_p0930_known_customer_documents(uuid, uuid, bigint)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_INVOICE_DISPLAY_ACL';END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_pooled_credit_scope(uuid, uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_INVOICE_DISPLAY_ACL';END IF;
END $check$;