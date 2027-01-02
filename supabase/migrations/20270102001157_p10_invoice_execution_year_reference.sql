-- Invoice display only: year comes from the frozen execution date, not creation or issue date.
LOCK TABLE public.daftra_invoice_issue_requests IN SHARE ROW EXCLUSIVE MODE;
DO $guard$ BEGIN
 IF md5(pg_get_functiondef('petatoe_p0913.build_paid_service_plan(uuid)'::regprocedure)) <> '03a9e3c0cadf281894d207718c1af789' OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE created_at >= '2027-01-01 18:55:51.563114+00'::timestamptz) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>now()) OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger WHERE state in ('reserved','sent_unknown')) THEN RAISE EXCEPTION 'P10_EXECUTION_YEAR_CUTOVER_HOLD'; END IF;
END $guard$;
CREATE FUNCTION petatoe_p0913.invoice_execution_reference_p10(p_number text,p_executed date)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $fn$
BEGIN
 IF coalesce(p_number,'') !~ '^INS-[0-9]{4}-[0-9]{6,12}$' OR p_executed IS NULL OR NOT isfinite(p_executed) OR extract(year from p_executed) NOT BETWEEN 1 AND 9999 THEN RAISE EXCEPTION 'P10_INVOICE_EXECUTION_REFERENCE_HOLD' USING ERRCODE='22023'; END IF;
 RETURN 'INS-'||lpad(extract(year from p_executed)::integer::text,4,'0')||'-'||split_part(p_number,'-',3);
END $fn$;
REVOKE ALL ON FUNCTION petatoe_p0913.invoice_execution_reference_p10(text,date) FROM PUBLIC,anon,authenticated,service_role;
DO $test$
BEGIN
 IF EXISTS(SELECT 1 FROM (VALUES ('INS-2026-000888','2027-01-01'::date,'INS-2027-000888'),('INS-2026-000867','2027-01-01'::date,'INS-2027-000867'),('INS-2026-000862','2026-12-31'::date,'INS-2026-000862'),('INS-2027-000900','2027-02-01'::date,'INS-2027-000900'),('INS-2027-000901','2028-01-01'::date,'INS-2028-000901'),('INS-2026-123456789012','2027-01-01'::date,'INS-2027-123456789012')) v(original,executed,expected) WHERE petatoe_p0913.invoice_execution_reference_p10(original,executed) IS DISTINCT FROM expected) THEN RAISE EXCEPTION 'P10_EXECUTION_YEAR_TEST';END IF;
 BEGIN PERFORM petatoe_p0913.invoice_execution_reference_p10('invalid',DATE '2027-01-01'); RAISE EXCEPTION 'P10_TEST_INVALID_ACCEPTED'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM petatoe_p0913.invoice_execution_reference_p10('INS-2026-000888',NULL); RAISE EXCEPTION 'P10_TEST_NULL_ACCEPTED'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $test$;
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
   appointment_no:=petatoe_p0913.invoice_execution_reference_p10(appointment_no,(display_plan#>>'{intent,executionDate}')::date);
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
DO $check$ BEGIN
 IF (SELECT proacl::text FROM pg_proc WHERE oid='petatoe_p0913.build_paid_service_plan(uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres}' OR has_function_privilege('authenticated','petatoe_p0913.invoice_execution_reference_p10(text,date)','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.invoice_execution_reference_p10(text,date)','EXECUTE') THEN RAISE EXCEPTION 'P10_EXECUTION_YEAR_ACL';END IF;
END $check$;