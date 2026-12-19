-- P09.25H: record independently confirmed administrative correction without rewriting source receipts.
CREATE TABLE petatoe_p0913.collection_amount_correction(
 request_id uuid PRIMARY KEY REFERENCES public.installation_requests(id),
 visit_id uuid NOT NULL UNIQUE REFERENCES public.installation_execution_visits(id),
 original_event_id bigint NOT NULL UNIQUE REFERENCES public.installation_collection_receipt_evidence(event_id),
 correction_event_id bigint NOT NULL UNIQUE REFERENCES public.installation_collection_events(event_id),
 original_amount numeric(14,2) NOT NULL CHECK(original_amount>0),
 confirmed_amount numeric(14,2) NOT NULL CHECK(confirmed_amount>0 AND confirmed_amount<>original_amount),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 recorded_by text NOT NULL DEFAULT current_user,
 confirmation_source text NOT NULL CHECK(confirmation_source='explicit_operator_confirmation'),
 CHECK(correction_event_id>original_event_id)
);
ALTER TABLE petatoe_p0913.collection_amount_correction ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.collection_amount_correction FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.reviewed_multi_receipt(p_request uuid,p_visit uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $f$
 SELECT jsonb_build_object('eventId',e.event_id,'amount',coalesce(c.confirmed_amount,e.amount),'paymentMethod',e.payment_method,'collectedAt',e.collected_at,'visitIds',e.visit_ids)
 || CASE WHEN c.request_id IS NOT NULL THEN jsonb_build_object('originalAmount',c.original_amount,'correctionEventId',c.correction_event_id,'correctionRecordedAt',c.recorded_at,'confirmationSource',c.confirmation_source) ELSE '{}'::jsonb END
 FROM public.installation_collection_receipt_evidence e
 JOIN public.installation_request_collection co ON co.installation_request_id=e.request_id
 JOIN public.installation_collection_events o ON o.event_id=e.event_id AND o.request_id=e.request_id
 LEFT JOIN petatoe_p0913.collection_amount_correction c ON c.request_id=e.request_id
 LEFT JOIN public.installation_collection_events z ON z.event_id=c.correction_event_id AND z.request_id=e.request_id
 WHERE e.request_id=p_request AND e.anchor_visit_id=p_visit AND e.visit_ids=ARRAY[p_visit]
 AND (SELECT count(*) FROM public.installation_collection_receipt_evidence x WHERE x.request_id=p_request)=1
 AND e.amount>0 AND e.amount=round(e.amount,2) AND e.payment_method=co.payment_method AND e.collected_at=co.collected_at
 AND o.change_kind IN ('INSERT','UPDATE') AND coalesce(o.old_amount,0)=0 AND o.new_amount=e.amount AND o.actor_id=e.actor_id AND o.new_collected_by=e.actor_id AND o.new_method=e.payment_method AND o.new_collected_at=e.collected_at
 AND EXISTS(SELECT 1 FROM public.installation_financial_operations f WHERE f.user_id=e.actor_id AND f.operation_key=e.operation_key AND f.operation_type='collection' AND f.payload_hash=e.payload_hash AND f.installation_request_id=p_request AND f.installation_execution_visit_id=p_visit AND (f.result->>'amountCollected')::numeric=e.amount AND f.result->>'paymentMethod'=e.payment_method)
 AND ((c.request_id IS NULL AND e.amount=co.amount_collected AND (SELECT count(*) FROM public.installation_collection_events x WHERE x.request_id=p_request)=1)
 OR (c.visit_id=p_visit AND c.original_event_id=e.event_id AND c.original_amount=e.amount AND c.confirmed_amount=co.amount_collected AND (SELECT count(*) FROM public.installation_collection_events x WHERE x.request_id=p_request)=2
 AND z.change_kind='UPDATE' AND z.old_amount=e.amount AND z.new_amount=c.confirmed_amount AND z.old_method=e.payment_method AND z.new_method=e.payment_method AND z.old_collected_at=e.collected_at AND z.new_collected_at=e.collected_at AND z.old_collected_by=e.actor_id AND z.new_collected_by=e.actor_id AND z.old_reference IS NOT DISTINCT FROM z.new_reference AND z.new_reference IS NOT DISTINCT FROM co.collection_reference
 AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=z.actor_id AND u.is_active AND u.role='super_admin')))
$f$;
REVOKE ALL ON FUNCTION petatoe_p0913.reviewed_multi_receipt(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.multi_service_scope_safe(p_request uuid, p_visit uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_approval a
 JOIN public.daftra_integration_settings s ON s.singleton AND s.revision=a.settings_revision AND s.requested_mode='manual'
 JOIN public.installation_requests r ON r.id=a.request_id
 JOIN public.installation_execution_visits v ON v.id=a.visit_id AND v.installation_request_id=r.id
 JOIN public.installation_request_collection co ON co.installation_request_id=r.id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.user_profiles u ON u.id=a.actor_id AND u.is_active AND u.role='super_admin'
 WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.issue_date=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
 AND EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline t JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete' JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint WHERE t.branch_id=1 AND t.staff_id=3 AND t.role_id=4 AND t.settings_revision=a.settings_revision AND t.expires_at>clock_timestamp()+interval '2 minutes' AND t.observed_at>clock_timestamp()-interval '13 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb)
 AND a.execution_date=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date
 AND v.status IN ('بانتظار التأكيد','مؤكدة') AND (SELECT count(*) FROM public.installation_execution_visits x WHERE x.installation_request_id=r.id)=1
 AND r.tax_rate=15 AND r.discount_amount=0 AND r.total_services_amount>0 AND r.tax_amount=round(r.total_services_amount*.15,2) AND r.final_amount=r.total_services_amount+r.tax_amount
 AND (SELECT count(*) FROM public.installation_request_services x WHERE x.installation_request_id=r.id) BETWEEN 2 AND 20
 AND (SELECT count(*) FROM public.installation_request_services x WHERE x.installation_request_id=r.id)=(SELECT count(*) FROM public.installation_execution_visit_services x WHERE x.visit_id=v.id)
 AND r.total_services_amount=(SELECT sum(x.unit_price*x.quantity) FROM public.installation_request_services x WHERE x.installation_request_id=r.id)
 AND NOT EXISTS(SELECT 1 FROM public.installation_request_services rs WHERE rs.installation_request_id=r.id AND
  (rs.quantity NOT BETWEEN 1 AND 999999 OR rs.quantity<>trunc(rs.quantity) OR rs.unit_price<=0 OR rs.unit_price<>round(rs.unit_price,2)
   OR NOT EXISTS(SELECT 1 FROM public.installation_execution_visit_services vs WHERE vs.visit_id=v.id AND vs.request_service_id=rs.id AND vs.scheduled_quantity=rs.quantity AND (vs.executed_quantity IS NULL OR vs.executed_quantity=rs.quantity))
   OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d JOIN petatoe_p0913.unit_catalog_observation uo ON uo.product_id=d.daftra_id WHERE d.kind='item' AND d.crm_id=rs.service_type_id AND d.branch_id=1 AND d.crm_active
   AND d.observation->'production_review' @> '{"track_stock":false,"type":2,"catalog_verified":true,"tax1":1,"vat_rate":15,"tax_included":true,"price_authority":"crm_executed_appointment","tracking_type":"quantity_only"}'::jsonb AND uo.observation='no_factor_returned' AND petatoe_p0913.approved_base_unit(d.daftra_id) IS NULL)))
 AND co.collection_status='محصل بالكامل' AND co.amount_collected=r.final_amount AND nullif(btrim(co.invoice_number),'') IS NULL
 AND (co.collected_at AT TIME ZONE 'Asia/Riyadh')::date=a.execution_date
 AND co.payment_method='تحويل بنكي' AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review pr WHERE pr.local_method=co.payment_method AND (pr.remote_method IS DISTINCT FROM 'bank' OR pr.treasury_id IS DISTINCT FROM 2::bigint))
 AND petatoe_p0913.reviewed_multi_receipt(r.id,v.id) IS NOT NULL)
$function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.multi_service_amounts(p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
DECLARE l jsonb; rec record; n numeric; q numeric; g numeric; net numeric:=0; exact_gross numeric:=0; gross numeric; delta numeric; out_lines jsonb:='[]'; candidate jsonb; sum_rounded numeric; count_adjusted int;
BEGIN
 IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) NOT BETWEEN 2 AND 20 OR (SELECT count(DISTINCT x->>'productId') FROM jsonb_array_elements(p_lines) x)<>jsonb_array_length(p_lines) THEN RAISE EXCEPTION 'P0925F_MULTI_LINES';END IF;
 FOR l IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  IF coalesce(l->>'productId','') !~ '^[1-9][0-9]{0,14}$' OR l->'stock' IS DISTINCT FROM 'false'::jsonb OR l->>'expectedType' IS DISTINCT FROM '2' OR l->'approvedUnitBasis' IS DISTINCT FROM 'null'::jsonb OR coalesce(l->>'quantity','') !~ '^[1-9][0-9]{0,5}(\.0{1,6})?$' OR coalesce(l->>'netUnit','') !~ '^[0-9]{1,8}(\.[0-9]{1,2})?$' THEN RAISE EXCEPTION 'P0925F_MULTI_LINE'; END IF;
  q:=(l->>'quantity')::numeric;n:=(l->>'netUnit')::numeric;g:=n*1.15;
  IF n NOT BETWEEN .01 AND 10000000 THEN RAISE EXCEPTION 'P0925F_MULTI_AMOUNT';END IF;
  net:=net+n*q;exact_gross:=exact_gross+g*q;
  out_lines:=out_lines||jsonb_build_array(jsonb_build_object('productId',l->>'productId','taxId','1','quantity',trunc(q)::text,'grossUnit',to_char(g,'FM999999999999990.0000'),'netUnit',to_char(n,'FM999999999999990.00'),'stock',false,'expectedType','2','approvedUnitBasis',NULL));
 END LOOP;
 gross:=round(exact_gross,2);delta:=gross-exact_gross;
 IF gross<>net+round(net*.15,2) OR round(gross/1.15,2)<>net OR abs(delta)>.005 THEN RAISE EXCEPTION 'P0925F_MULTI_TOTAL';END IF;
 -- Deterministic one-line sub-cent allocation; never alter stored CRM net amounts.
 FOR rec IN SELECT value l,ordinality-1 idx FROM jsonb_array_elements(out_lines) WITH ORDINALITY ORDER BY (value->>'productId')::bigint LOOP
  q:=(rec.l->>'quantity')::numeric;g:=(rec.l->>'grossUnit')::numeric+delta/q;
  IF g<=0 OR g<>round(g,4) THEN CONTINUE; END IF;
  candidate:=jsonb_set(out_lines,ARRAY[rec.idx::text,'grossUnit'],to_jsonb(to_char(g,'FM999999999999990.0000')));
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(candidate) x WHERE round((x->>'grossUnit')::numeric/1.15,2)<>(x->>'netUnit')::numeric OR round((x->>'grossUnit')::numeric*(x->>'quantity')::numeric/1.15,2)<>(x->>'netUnit')::numeric*(x->>'quantity')::numeric) THEN CONTINUE;END IF;
  SELECT sum(round((x->>'grossUnit')::numeric*(x->>'quantity')::numeric,2)) INTO sum_rounded FROM jsonb_array_elements(candidate) x;
  IF abs(sum_rounded-gross)>.01 OR (SELECT sum((x->>'grossUnit')::numeric*(x->>'quantity')::numeric) FROM jsonb_array_elements(candidate) x)<>gross THEN CONTINUE;END IF;
  RETURN jsonb_build_object('lines',candidate,'net',net,'vat',gross-net,'gross',gross);
 END LOOP;
 RAISE EXCEPTION 'P0925F_MULTI_EXACT_PAYABLE_HOLD';
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_general_issue_request(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); ready jsonb; plan jsonb; s public.daftra_integration_settings%ROWTYPE; r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; prior public.daftra_invoice_issue_requests%ROWTYPE;
 ids uuid[]; after_ids uuid[]; review jsonb; intent_data jsonb; frozen jsonb; line_data jsonb; receipts jsonb; f record; req_id uuid; day date; cname text; collected numeric; multi_issue_date date; op_key text:=nullif(btrim(p_operation_key),'');
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=uid AND p.is_active AND p.role='super_admin') OR NOT coalesce(public.has_screen_permission('installationCompletion','edit'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','view'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','add'),false) THEN RAISE EXCEPTION 'P090607B_DENIED' USING ERRCODE='42501'; END IF;
 IF p_request IS NULL OR p_visit IS NULL OR op_key IS NULL OR length(op_key)>200 OR p_remaining_action IS DISTINCT FROM 'completed' OR p_expected_scope_sha256 IS NULL OR p_expected_scope_sha256 !~ '^[0-9a-f]{64}$' OR current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P090607B_INVALID_HANDOFF' USING ERRCODE='22023'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_expected_revision OR NOT ((s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled FOR SHARE)) OR petatoe_p0913.controlled_scope_allowed(uid,p_request,p_visit,p_expected_revision,p_expected_scope_sha256)) THEN RAISE EXCEPTION 'P090607B_HANDOFF_NOT_ACTIVATED' USING ERRCODE='55000'; END IF;
 IF op_key IS DISTINCT FROM ('p0913:'||p_expected_scope_sha256) OR p_schedule IS NOT NULL OR length(coalesce(p_notes,''))>4000 THEN RAISE EXCEPTION 'P090607C_UNSUPPORTED_INPUT' USING ERRCODE='22023'; END IF;

 IF coalesce(cardinality(p_expected_visit_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_expected_visit_ids,NULL::uuid) IS NOT NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'P090607B_INVALID_INPUT' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P090607B_INVALID_LINES' USING ERRCODE='22023'; END IF;
 SELECT array_agg(x ORDER BY x) INTO ids FROM unnest(p_expected_visit_ids) x;
 intent_data:=jsonb_build_object('requestId',p_request,'visitId',p_visit,'visitIds',ids,'revision',p_expected_revision,'scopeSha256',p_expected_scope_sha256,'lines',p_lines,'remainingAction',p_remaining_action,'schedule',p_schedule,'notes',p_notes);
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P090607B_REQUEST_BUSY' USING ERRCODE='55P03'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended(uid::text||':'||op_key,0)) THEN RAISE EXCEPTION 'P090607B_OPERATION_BUSY' USING ERRCODE='55P03'; END IF;
 SELECT * INTO prior FROM public.daftra_invoice_issue_requests WHERE actor_id=uid AND operation_key=op_key;
 IF FOUND THEN
  IF prior.intent IS DISTINCT FROM intent_data OR prior.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(prior.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P090607B_REPLAY_CONFLICT'; END IF;
  RETURN jsonb_build_object('id',prior.id,'replay',true,'dispatchAllowed',false);
 END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 PERFORM 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) ORDER BY x.id FOR UPDATE;
 review:=public.daftra_p09_review_issue_handoff(p_request,p_visit,ids,p_lines);
 IF review->'scopeReady' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'P090607B_SCOPE_HOLD: %',review->'blockers'; END IF;

 IF review->>'scopeSha256' IS DISTINCT FROM p_expected_scope_sha256 THEN RAISE EXCEPTION 'P090607B_SOURCE_CHANGED' USING ERRCODE='40001'; END IF;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 SELECT a.issue_date INTO multi_issue_date FROM petatoe_p0913.multi_service_approval a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=uid AND a.settings_revision=s.revision AND a.execution_date=day AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.multi_service_scope_safe(p_request,p_visit);
 IF day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND multi_issue_date IS NULL THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request) THEN RAISE EXCEPTION 'P0913_EXISTING_FINANCIAL_SCOPE'; END IF;
 PERFORM public.reconcile_installation_collection_stage_for_completion(p_request,p_visit);
 PERFORM public.confirm_installation_actual_quantities_safe_v1(p_request,p_visit,cardinality(ids)>1,p_lines,p_remaining_action,p_schedule,p_notes,op_key);
 SELECT array_agg(x ORDER BY x) INTO after_ids FROM unnest(public.get_installation_execution_group_visit_ids(p_request,p_visit)) x;
 IF EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.installation_request_id=p_request AND NOT(x.id=ANY(ids)) AND x.status NOT IN ('مؤكدة','ملغاة')) THEN RAISE EXCEPTION 'P090607B_UNEXPECTED_REMAINING_VISIT'; END IF;
 IF after_ids IS DISTINCT FROM ids OR EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) AND (x.status IS DISTINCT FROM 'مؤكدة' OR x.confirmed_at IS NULL)) THEN RAISE EXCEPTION 'P090607B_CONFIRMATION_SCOPE_CHANGED'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices q WHERE q.installation_request_id=p_request AND (q.installation_execution_visit_id IS NULL OR q.installation_execution_visit_id=ANY(ids)) AND q.status IS DISTINCT FROM 'ملغاة') THEN RAISE EXCEPTION 'P090607B_UNEXPECTED_LOCAL_INVOICE'; END IF;
 -- Verify that the existing confirmation routine stored exactly the submitted quantities,
 -- including zero lines, before a request is queued. No client price is accepted.
 IF EXISTS(WITH submitted AS (SELECT (x->>'requestServiceId')::uuid sid,(x->>'executedQuantity')::numeric qty FROM jsonb_array_elements(p_lines) x), actual AS (SELECT request_service_id sid,coalesce(sum(executed_quantity),0) qty FROM public.installation_execution_visit_services WHERE visit_id=ANY(ids) GROUP BY request_service_id) SELECT 1 FROM submitted a FULL JOIN actual b USING(sid) WHERE coalesce(a.qty,0) IS DISTINCT FROM coalesce(b.qty,0)) THEN RAISE EXCEPTION 'P090607B_CONFIRMED_QUANTITY_MISMATCH'; END IF;
 IF EXISTS(SELECT 1 FROM public.installation_execution_visit_services x WHERE x.visit_id=ANY(ids) AND x.executed_quantity IS NULL) THEN RAISE EXCEPTION 'P090607B_QUANTITY_NOT_FINAL'; END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request;
 SELECT coalesce(jsonb_agg(jsonb_build_object('serviceId',q.request_service_id,'typeId',rs.service_type_id,'name',coalesce(st.name,''),'quantity',q.qty,'unitPrice',rs.unit_price) ORDER BY q.request_service_id),'[]'::jsonb) INTO line_data FROM (SELECT vs.request_service_id,sum(vs.executed_quantity) qty FROM public.installation_execution_visit_services vs WHERE vs.visit_id=ANY(ids) GROUP BY vs.request_service_id HAVING sum(vs.executed_quantity)>0) q JOIN public.installation_request_services rs ON rs.id=q.request_service_id AND rs.installation_request_id=p_request LEFT JOIN public.installation_service_types st ON st.id=rs.service_type_id;
 IF jsonb_array_length(line_data) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P090607B_EMPTY_CONFIRMED_LINES'; END IF;
 SELECT * INTO STRICT f FROM public.get_installation_execution_group_invoice_financials(p_request,p_visit);
 IF f.invoice_amount IS NULL OR f.final_amount_including_tax IS NULL OR f.invoice_amount<0 OR f.final_amount_including_tax<f.invoice_amount THEN RAISE EXCEPTION 'P090607B_FINANCIAL_TOTAL_INVALID'; END IF;
 SELECT coalesce(c.customer_name,'') INTO cname FROM public.customers c WHERE c.id=r.customer_id;
 SELECT c.amount_collected INTO collected FROM public.installation_request_collection c WHERE c.installation_request_id=p_request;
 SELECT coalesce(jsonb_agg(jsonb_build_object('eventId',e.event_id,'amount',e.amount,'paymentMethod',e.payment_method,'collectedAt',e.collected_at,'visitIds',e.visit_ids) ORDER BY e.event_id),'[]'::jsonb) INTO receipts FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request AND cardinality(e.visit_ids)>0 AND e.visit_ids<@ids;
 IF multi_issue_date IS NOT NULL THEN
  IF petatoe_p0913.reviewed_multi_receipt(p_request,p_visit) IS NULL THEN RAISE EXCEPTION 'P0925H_RECEIPT_HOLD'; END IF;
  receipts:=jsonb_build_array(petatoe_p0913.reviewed_multi_receipt(p_request,p_visit));
 END IF;
 frozen:=jsonb_build_object('requestNumber',r.request_number,'customerId',r.customer_id,'customerName',coalesce(cname,''),'executionDate',day,'teamId',v.installation_team_id,'visitCount',cardinality(ids),'lines',line_data,'net',f.invoice_amount,'gross',f.final_amount_including_tax,'taxRate',r.tax_rate,'requestDiscount',r.discount_amount,'priceBasis','stored_petatoe_unit_price_requires_remote_mapping','cumulativeCollectionInformational',collected,'receiptEventIds',(SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY (x->>'eventId')::bigint),'[]'::jsonb) FROM jsonb_array_elements(receipts) x),'receipts',receipts,'financialApproved',false,'scopeSha256',p_expected_scope_sha256,'modeRevision',s.revision);
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2) THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.service_only AND (petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR (multi_issue_date IS NOT NULL AND petatoe_p0913.multi_service_scope_safe(p_request,p_visit)))) AND NOT petatoe_p0913.expanded_dispatch_active(s.revision) THEN RAISE EXCEPTION 'P0919F_EXPANDED_DISABLED'; END IF;
  frozen:=frozen||jsonb_build_object('planSchemaVersion',2);
  IF multi_issue_date IS NOT NULL THEN IF NOT petatoe_p0913.multi_service_scope_safe(p_request,p_visit) THEN RAISE EXCEPTION 'P0925F_MULTI_SCOPE_HOLD';END IF; frozen:=frozen||jsonb_build_object('roundingContract','MULTI_SERVICE_EXACT_4DP','issueDate',multi_issue_date); END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=3) THEN
  frozen:=frozen||jsonb_build_object('planSchemaVersion',3,'discountType',r.discount_type,'discountValue',r.discount_value);
 END IF;
 INSERT INTO public.daftra_invoice_issue_requests(request_id,anchor_visit_id,visit_ids,actor_id,operation_key,intent,snapshot,snapshot_sha256) VALUES(p_request,p_visit,ids,uid,op_key,intent_data,frozen,encode(sha256(convert_to(frozen::text,'UTF8')),'hex')) RETURNING id INTO req_id;
 INSERT INTO public.daftra_invoice_issue_request_visits(visit_id,issue_request_id) SELECT x,req_id FROM unnest(ids) x;
 ready:=petatoe_p0913.read_issue(req_id);
 IF (ready @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR coalesce((ready->>'lineCount')::int,0)<1 OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 -- Any failed financial contract rolls back confirmation, receipt reconciliation and queue insertion together.
 plan:=petatoe_p0913.build_paid_service_plan(req_id);
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.actor_id=uid AND c.scope_sha256=p_expected_scope_sha256 AND c.service_only) AND (plan->>'schemaVersion' IS DISTINCT FROM '2' OR (multi_issue_date IS NULL AND jsonb_array_length(plan->'intent'->'lines')<>1) OR (multi_issue_date IS NOT NULL AND (plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'MULTI_SERVICE_EXACT_4DP' OR plan#>>'{intent,issueDate}' IS DISTINCT FROM multi_issue_date::text)) OR EXISTS(SELECT 1 FROM jsonb_array_elements(plan->'intent'->'lines') x WHERE x->'stock' IS DISTINCT FROM 'false'::jsonb OR x->>'expectedType' IS DISTINCT FROM '2')) THEN RAISE EXCEPTION 'P0925_SERVICE_PLAN_HOLD'; END IF;
 IF plan->>'issueRequestId' IS DISTINCT FROM req_id::text OR plan->>'requestId' IS DISTINCT FROM p_request::text OR plan->>'snapshotSha256' IS DISTINCT FROM encode(sha256(convert_to(frozen::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_PLAN_INTEGRITY'; END IF;
 RETURN jsonb_build_object('id',req_id,'replay',false,'dispatchAllowed',false,'planPrepared',true);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.read_issue(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE;
s public.daftra_integration_settings%ROWTYPE;
members uuid[]; canonical uuid[]; group_ids uuid[]; plan jsonb; f record;
client_count bigint; client_id bigint; source_count bigint; source_id bigint;
line_count bigint; matched_count bigint; receipts jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','NOT_FOUND','dispatchAllowed',false); END IF;
 IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN
 RETURN jsonb_build_object('status','SNAPSHOT_HOLD','dispatchAllowed',false); END IF;
 SELECT array_agg(v.visit_id ORDER BY v.visit_id) INTO members FROM public.daftra_invoice_issue_request_visits v WHERE v.issue_request_id=q.id;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO canonical FROM unnest(q.visit_ids) v;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO group_ids FROM unnest(public.get_installation_execution_group_visit_ids(q.request_id,q.anchor_visit_id)) v;
 IF cardinality(canonical) IS DISTINCT FROM cardinality(q.visit_ids) OR canonical IS DISTINCT FROM members OR canonical IS DISTINCT FROM group_ids OR NOT(q.anchor_visit_id=ANY(canonical)) THEN RETURN jsonb_build_object('status','MEMBERSHIP_HOLD','dispatchAllowed',false); END IF;
 IF (SELECT count(*) FROM public.installation_execution_visits v WHERE v.id=ANY(canonical) AND v.installation_request_id=q.request_id AND v.status='مؤكدة' AND v.confirmed_at IS NOT NULL AND (v.completed_at AT TIME ZONE 'Asia/Riyadh')::date=(q.snapshot->>'executionDate')::date AND v.installation_team_id=(q.snapshot->>'teamId')::uuid) IS DISTINCT FROM cardinality(canonical)::bigint THEN RETURN jsonb_build_object('status','VISIT_HOLD','dispatchAllowed',false); END IF;
 SELECT * INTO STRICT f FROM public.get_installation_execution_group_invoice_financials(q.request_id,q.anchor_visit_id);
 SELECT count(*),min(d.daftra_id) INTO client_count,client_id FROM public.installation_requests r JOIN public.daftra_customer_links d ON d.crm_id=r.customer_id AND d.branch_id=1 WHERE r.id=q.request_id AND r.customer_id=(q.snapshot->>'customerId')::uuid;
 SELECT count(*),min(d.daftra_id) INTO source_count,source_id FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 WHERE h.installation_team_id=(q.snapshot->>'teamId')::uuid AND h.effective_from<=(q.snapshot->>'executionDate')::date AND (h.effective_to IS NULL OR h.effective_to>=(q.snapshot->>'executionDate')::date);
 SELECT count(*),count(*) FILTER (WHERE (SELECT count(*) FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(l->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active AND d.daftra_id>0)=1) INTO line_count,matched_count FROM jsonb_array_elements(q.snapshot->'lines') l;
 SELECT coalesce(jsonb_agg(jsonb_build_object('eventId',e.event_id,'amount',e.amount,'paymentMethod',e.payment_method,'collectedAt',e.collected_at,'visitIds',e.visit_ids) ORDER BY e.event_id),'[]'::jsonb) INTO receipts FROM public.installation_collection_receipt_evidence e WHERE e.request_id=q.request_id AND cardinality(e.visit_ids)>0 AND e.visit_ids<@canonical;
 IF q.snapshot->>'roundingContract'='MULTI_SERVICE_EXACT_4DP' THEN
  IF petatoe_p0913.reviewed_multi_receipt(q.request_id,q.anchor_visit_id) IS NULL THEN RETURN jsonb_build_object('status','RECEIPT_HOLD','dispatchAllowed',false); END IF;
  receipts:=jsonb_build_array(petatoe_p0913.reviewed_multi_receipt(q.request_id,q.anchor_visit_id));
 END IF;
 plan:=public.daftra_p09_internal_invoice_plan(canonical);
 RETURN jsonb_build_object('status','READ_ONLY','issueId',q.id,'queueState',q.status,'mode',s.requested_mode,'settingsRevision',s.revision,'snapshotIntegrity',true,'membershipExact',true,'clientMappingMatched',client_count=1,'sourceMappingMatched',source_count=1,'lineCount',line_count,'matchedLineCount',matched_count,'financialTotalsMatch',f.invoice_amount IS NOT DISTINCT FROM (q.snapshot->>'net')::numeric AND f.final_amount_including_tax IS NOT DISTINCT FROM (q.snapshot->>'gross')::numeric,'receiptEvidenceMatch',receipts IS NOT DISTINCT FROM q.snapshot->'receipts','ledgerReason',plan->>'reason','ledgerState',plan->>'ledgerState','ledgerRevision',plan->'ledgerRevision','localInvoiceCount',(SELECT count(*) FROM public.sales_invoices i WHERE i.installation_request_id=q.request_id AND (i.installation_execution_visit_id IS NULL OR i.installation_execution_visit_id=ANY(canonical)) AND i.status IS DISTINCT FROM 'ملغاة'),'dispatchAllowed',false,'reservationAllowed',false,'localConfirmationAllowed',false);
END
$function$;
