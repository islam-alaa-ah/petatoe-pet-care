-- Shared operations on completed, independently verified invoices. Pending issue dispatch remains owner-bound.
DO $check$ BEGIN
IF replace(pg_get_functiondef('petatoe_p0913.authorize_controlled_live(uuid,uuid,uuid,bigint,uuid[],jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $b0$CREATE OR REPLACE FUNCTION petatoe_p0913.authorize_controlled_live(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; v public.installation_execution_visits%ROWTYPE; b jsonb; prior_sub text; prior_claims text; day date; exp timestamptz; line jsonb; authorized_now timestamptz; plan_version integer:=1; only_service boolean:=false; stock_exp timestamptz;
BEGIN
 -- The settings row is share-locked by the existing write guard; serialize with those writes.
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) OR s.requested_mode<>'manual' OR s.revision IS DISTINCT FROM p_revision OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'CONTROLLED_MODE_HOLD'; END IF;
 IF petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit) IS NOT TRUE THEN RAISE EXCEPTION 'CONTROLLED_ACTOR_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_SCOPE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'CONTROLLED_BUSY'; END IF;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR (day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND NOT ((petatoe_p0913.expanded_dispatch_active(p_revision) AND day IS NOT NULL AND day<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day)) OR petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor))) THEN RAISE EXCEPTION 'CONTROLLED_DATE_OR_STATUS_HOLD'; END IF;
 IF petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_INVOICE_HOLD'; END IF;
 SELECT max(least(t.expires_at,t.observed_at+interval '15 minutes')) INTO exp FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.settings_revision=s.revision AND t.expires_at>clock_timestamp() AND t.observed_at>clock_timestamp()-interval '15 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb;
 IF exp IS NULL OR exp<=clock_timestamp()+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 prior_sub:=current_setting('request.jwt.claim.sub',true);prior_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_visit_ids,p_lines);
 PERFORM set_config('request.jwt.claim.sub',coalesce(prior_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(prior_claims,''),true);
 IF b->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR b->>'scopeSha256' IS NULL OR b->>'revision' IS DISTINCT FROM p_revision::text THEN RAISE EXCEPTION 'CONTROLLED_SCOPE_HOLD'; END IF;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN
  IF NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.id=petatoe_p0913.correction_open_cycle(p_request) AND c.actor=p_actor) THEN RAISE EXCEPTION 'P0929C_CORRECTION_CANDIDATE_HOLD';END IF;
  plan_version:=2;only_service:=false;
 ELSIF petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=3;
 ELSIF petatoe_p0913.expanded_dispatch_active(p_revision) AND day IS NOT NULL AND day<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=2;
 ELSIF petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,day) OR (petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor)) THEN
  stock_exp:=petatoe_p0913.service_only_stock_expiry(p_revision);
  IF stock_exp IS NULL THEN RAISE EXCEPTION 'P0925_SERVICE_STOCK_COVERAGE_HOLD'; END IF;
  exp:=least(exp,stock_exp);
  plan_version:=2;only_service:=true;
 ELSE
 IF (SELECT count(*) FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0)<>1 THEN RAISE EXCEPTION 'CONTROLLED_LINE_SCOPE'; END IF;
 SELECT x INTO STRICT line FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0;
 IF (line->>'executedQuantity')::numeric<>1 OR NOT EXISTS(
 SELECT 1 FROM public.installation_request_services rs JOIN public.daftra_p0906_catalog_candidates d ON d.crm_id=rs.service_type_id AND d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id=247
 JOIN public.installation_requests r ON r.id=rs.installation_request_id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.installation_team_assignment_history h ON h.installation_team_id=v.installation_team_id AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day)
 JOIN public.appointment_cars car ON car.id=h.appointment_car_id
 JOIN public.daftra_p0906_catalog_candidates src ON src.kind='source' AND src.crm_id=car.id AND src.crm_name=car.name AND src.branch_id=1 AND src.daftra_id=2
 WHERE rs.id=(line->>'requestServiceId')::uuid AND rs.installation_request_id=p_request AND rs.unit_price=300 AND r.tax_rate=15 AND r.discount_amount=0
 AND petatoe_p0913.service_contract_eligible(rs.service_type_id,247,1,345,2,3,1)
 ) THEN RAISE EXCEPTION 'CONTROLLED_CONTRACT_HOLD'; END IF;
 END IF;
 IF petatoe_p0913.invoice_queue_blocks(p_request,p_revision,plan_version=2 AND NOT only_service) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_SCOPE_HOLD'; END IF;
 authorized_now:=clock_timestamp();
 exp:=least(exp,authorized_now+interval '15 minutes');
 IF exp<=authorized_now+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
 VALUES(true,p_request,p_visit,p_actor,p_revision,b->>'scopeSha256',day,authorized_now,exp,plan_version,only_service)
 ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,plan_schema_version=excluded.plan_schema_version,service_only=excluded.service_only;
 RETURN jsonb_build_object('scopeAuthorized',true,'mode','manual','requestId',p_request,'visitId',p_visit,'expiresAt',exp,'dispatchAllowed',false);
END $function$
$b0$ THEN RAISE EXCEPTION 'P0932F_BASELINE_0';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.correction_actor_p0932c(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b1$CREATE OR REPLACE FUNCTION petatoe_p0913.correction_actor_p0932c(p_actor uuid, p_issue uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) AND petatoe_p0913.actor_screen_p0932c(p_actor,'salesInvoices','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraCorrection','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraCorrection','add') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraCorrection','edit')
 $function$
$b1$ THEN RAISE EXCEPTION 'P0932F_BASELINE_1';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.correction_bind_replacement()'::regprocedure),chr(13),'') IS DISTINCT FROM $b2$CREATE OR REPLACE FUNCTION petatoe_p0913.correction_bind_replacement()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE request_id=NEW.request_id AND state='released' AND replacement_issue IS NULL AND replacement_local_invoice IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN NEW;END IF;
 IF NEW.status<>'awaiting_issue' OR NEW.actor_id<>c.actor OR NEW.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR (SELECT array_agg(x ORDER BY x) FROM unnest(NEW.visit_ids) x) IS DISTINCT FROM (SELECT array_agg(x ORDER BY x) FROM unnest(c.visit_ids) x) OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_tx_permit p WHERE p.tx=pg_current_xact_id() AND p.cycle_id=c.id AND p.actor=c.actor AND p.action='handoff') THEN RAISE EXCEPTION 'P0929C_REPLACEMENT_BIND_HOLD';END IF;
 UPDATE petatoe_p0913.correction_cycles SET replacement_issue=NEW.id WHERE id=c.id;
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='handoff';
 RETURN NEW;
END $function$
$b2$ THEN RAISE EXCEPTION 'P0932F_BASELINE_2';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.correction_origin(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $b3$CREATE OR REPLACE FUNCTION petatoe_p0913.correction_origin(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s jsonb; ids uuid[]; m jsonb; src jsonb; prev petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0929C_BUSY';END IF;
 SELECT * INTO STRICT f FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND approved_actor=p_actor AND electronic_status='Valid';
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=f.operation AND kind='invoice' AND state='complete' AND remote_id=f.remote_invoice AND plan->>'issueRequestId'=q.id::text;
 s:=public.daftra_p0913_execution_port(p_actor,p_issue,'audit',p_revision);
 IF s->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR s#>>'{snapshot,fingerprint}' IS DISTINCT FROM l.fingerprint OR s#>>'{snapshot,operationId}' IS DISTINCT FROM l.id::text OR s#>>'{finalization,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0929C_ORIGIN_INTEGRITY';END IF;
 SELECT array_agg(x ORDER BY x) INTO ids FROM unnest(q.visit_ids) x;
 IF ids IS DISTINCT FROM (SELECT array_agg(visit_id ORDER BY visit_id) FROM public.daftra_invoice_issue_request_visits WHERE issue_request_id=q.id) OR ids IS DISTINCT FROM (SELECT array_agg(visit_id ORDER BY visit_id) FROM public.daftra_p0906_operation_visits WHERE operation_id=l.id) OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=q.request_id AND id=ANY(ids) AND status='مؤكدة')<>cardinality(ids) OR NOT EXISTS(SELECT 1 FROM public.sales_invoices WHERE id=f.local_invoice AND installation_request_id=q.request_id AND status='صادرة' AND NOT is_without_invoice) THEN RAISE EXCEPTION 'P0929C_ORIGIN_MEMBERSHIP';END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations WHERE issue=q.id) THEN RAISE EXCEPTION 'P0929C_LEGACY_REFUND_HOLD';END IF;
 SELECT * INTO prev FROM petatoe_p0913.correction_cycles WHERE replacement_issue=q.id AND state='released';
 IF EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.request_id=q.request_id AND c.id IS DISTINCT FROM prev.id AND c.replacement_issue IS NULL AND c.original_issue<>q.id) THEN RAISE EXCEPTION 'P0929C_OTHER_CYCLE';END IF;
 m:=petatoe_p0913.correction_receipt_manifest(q.id,s);
 src:=jsonb_build_object('request',(SELECT to_jsonb(r) FROM public.installation_requests r WHERE id=q.request_id),
 'issue',to_jsonb(q),'ledger',to_jsonb(l),'finalization',to_jsonb(f),'activeVisitIds',to_jsonb(ids),
 'ledgerAudit',(SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.revision),'[]'::jsonb) FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id),
 'issueMembership',(SELECT jsonb_agg(to_jsonb(a) ORDER BY a.visit_id) FROM public.daftra_invoice_issue_request_visits a WHERE a.issue_request_id=q.id),
 'operationMembership',(SELECT jsonb_agg(to_jsonb(a) ORDER BY a.visit_id) FROM public.daftra_p0906_operation_visits a WHERE a.operation_id=l.id),
 'visits',(SELECT coalesce(jsonb_agg(to_jsonb(v) ORDER BY v.id),'[]'::jsonb) FROM public.installation_execution_visits v WHERE v.installation_request_id=q.request_id),
 'services',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]'::jsonb) FROM public.installation_request_services x WHERE x.installation_request_id=q.request_id),
 'visitServices',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]'::jsonb) FROM public.installation_execution_visit_services x JOIN public.installation_execution_visits v ON v.id=x.visit_id WHERE v.installation_request_id=q.request_id),
 'collection',(SELECT to_jsonb(c) FROM public.installation_request_collection c WHERE c.installation_request_id=q.request_id),
 'invoice',(SELECT to_jsonb(i) FROM public.sales_invoices i WHERE i.id=f.local_invoice),
 'completionReports',(SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id),'[]'::jsonb) FROM public.installation_completion_reports c WHERE c.installation_request_id=q.request_id),
 'collectionEvents',(SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.event_id),'[]'::jsonb) FROM public.installation_collection_events e WHERE e.request_id=q.request_id),
 'receiptEvidence',(SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.event_id),'[]'::jsonb) FROM public.installation_collection_receipt_evidence e WHERE e.request_id=q.request_id),
 'paymentManifest',m,
 'stockPending',(SELECT to_jsonb(i) FROM petatoe_p0913.inventory_dispatch_pending i WHERE i.issue=q.id),
 'stockEvidence',(SELECT to_jsonb(i) FROM petatoe_p0913.inventory_finalization_evidence i WHERE i.issue=q.id),
 'warehouseActions',(SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY i.id),'[]'::jsonb) FROM petatoe_p0913.warehouse_actions i WHERE i.issue=q.id),
 'laterReceipts',(SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY i.id),'[]'::jsonb) FROM petatoe_p0913.later_collection_receipts i WHERE i.issue=q.id));
 RETURN jsonb_build_object('origin',src,'originSha256',encode(sha256(convert_to(src::text,'UTF8')),'hex'),'previousCycle',prev.id,'generation',coalesce(prev.generation,0)+1,'receipts',m,'gross',to_char((l.plan#>>'{intent,gross}')::numeric,'FM999999999999990.00'),'collected',to_char(coalesce((SELECT sum((x->>'amount')::numeric) FROM jsonb_array_elements(m) x),0),'FM999999999999990.00'));
END $function$
$b3$ THEN RAISE EXCEPTION 'P0932F_BASELINE_3';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.correction_record_new_collection(uuid,uuid,uuid[],uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b4$CREATE OR REPLACE FUNCTION petatoe_p0913.correction_record_new_collection(p_request uuid, p_visit uuid, p_ids uuid[], p_actor uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE;co public.installation_request_collection%ROWTYPE;r public.installation_requests%ROWTYPE;amount numeric;method text;dt timestamptz;ref text;op text;ph text;floor bigint;ev bigint;n integer;
BEGIN
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released' AND replacement_issue IS NULL AND replacement_local_invoice IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN;END IF;
 IF c.actor<>p_actor OR auth.uid() IS DISTINCT FROM p_actor OR NOT(p_visit=ANY(p_ids)) OR (SELECT array_agg(x ORDER BY x) FROM unnest(c.visit_ids) x) IS DISTINCT FROM p_ids OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.request_id=p_request AND s.actor_id=p_actor AND s.plan_schema_version=2 AND NOT s.service_only AND s.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929C_HANDOFF_SCOPE';END IF;
 SELECT * INTO STRICT co FROM public.installation_request_collection WHERE installation_request_id=p_request FOR UPDATE;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request;
 amount:=co.amount_collected;method:=co.payment_method;
 IF amount<0 OR amount<>round(amount,2) OR amount>r.final_amount OR (amount>0 AND method NOT IN ('نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة')) OR (amount>0 AND method IS NULL) OR co.invoice_number IS NOT NULL OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence WHERE request_id=p_request AND event_id>c.receipt_boundary) THEN RAISE EXCEPTION 'P0929C_NEW_COLLECTION_HOLD';END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,p_actor,'handoff');
 -- Separate the draft changes from the single receipt created at final confirmation.
 UPDATE public.installation_request_collection SET amount_collected=0,collection_status='غير محصل',payment_method=NULL,collection_reference=NULL,collected_at=NULL,collected_by=NULL,updated_at=clock_timestamp() WHERE installation_request_id=p_request;
 SELECT coalesce(max(event_id),0) INTO floor FROM public.installation_collection_events WHERE request_id=p_request;
 UPDATE petatoe_p0913.correction_cycles SET receipt_boundary=floor WHERE id=c.id;
 IF amount=0 THEN RETURN;END IF;
 dt:=clock_timestamp();ref:='PETATOE-CORR-'||c.id::text;op:='p0929c:collection:'||c.id::text;
 ph:=md5(jsonb_build_object('requestId',p_request,'visitId',p_visit,'amount',amount,'paymentMethod',method,'reference',ref,'notes','correction reissue')::text);
 UPDATE public.installation_request_collection SET amount_collected=amount,collection_status=CASE WHEN amount=r.final_amount THEN 'محصل بالكامل' ELSE 'محصل جزئيًا' END,payment_method=method,collection_reference=ref,collected_at=dt,collected_by=p_actor,updated_at=dt WHERE installation_request_id=p_request;
 SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND event_id>floor AND transaction_id=pg_current_xact_id() AND old_amount=0 AND new_amount=amount AND new_method=method AND new_collected_at=dt AND new_collected_by=p_actor AND actor_id=p_actor AND new_reference=ref;
 IF n<>1 THEN RAISE EXCEPTION 'P0929C_NEW_RECEIPT_EVENT';END IF;
 INSERT INTO public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
 VALUES(p_actor,op,'collection',p_request,p_visit,ph,jsonb_build_object('ok',true,'amountCollected',amount,'collectionAt',dt,'paymentMethod',method,'visitIds',to_jsonb(p_ids),'correctionCycle',c.id));
 INSERT INTO public.installation_collection_receipt_evidence(event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,amount,payment_method,collected_at)
 VALUES(ev,p_actor,op,ph,p_request,p_visit,p_ids,amount,method,dt);
END $function$
$b4$ THEN RAISE EXCEPTION 'P0932F_BASELINE_4';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.finish_no_invoice_correction(uuid,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $b5$CREATE OR REPLACE FUNCTION petatoe_p0913.finish_no_invoice_correction(p_cycle uuid, p_result jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; local_id uuid;
BEGIN
 IF p_cycle IS NULL THEN RETURN; END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE id=p_cycle FOR UPDATE;
 IF c.state<>'released' OR c.actor IS DISTINCT FROM auth.uid() OR c.replacement_issue IS NOT NULL OR c.replacement_local_invoice IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_tx_permit p WHERE p.tx=pg_current_xact_id() AND p.cycle_id=c.id AND p.actor=c.actor AND p.action='no_invoice')
  OR p_result->'withoutInvoice' IS DISTINCT FROM 'true'::jsonb OR p_result->'invoiceNumber' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_FINAL_PROOF'; END IF;
 local_id:=(p_result->>'invoiceId')::uuid;
 IF NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=local_id AND i.installation_request_id=c.request_id
  AND i.installation_execution_visit_id=ANY(c.visit_ids) AND i.source_type='installation' AND i.status='صادرة'
  AND i.is_without_invoice AND i.invoice_number LIKE 'NOINV-%')
  OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=ANY(c.visit_ids)
  AND (v.status IS DISTINCT FROM 'مؤكدة' OR v.confirmed_at IS NULL))
  OR EXISTS(SELECT 1 FROM public.installation_request_collection co WHERE co.installation_request_id=c.request_id
  AND nullif(btrim(co.invoice_number),'') IS NOT NULL)
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_FINAL_RESULT'; END IF;
 UPDATE petatoe_p0913.correction_cycles SET replacement_local_invoice=local_id WHERE id=c.id;
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='no_invoice';
END $function$
$b5$ THEN RAISE EXCEPTION 'P0932F_BASELINE_5';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.later_actor_p0932c(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b6$CREATE OR REPLACE FUNCTION petatoe_p0913.later_actor_p0932c(p_actor uuid, p_issue uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) AND petatoe_p0913.actor_screen_p0932c(p_actor,'salesInvoices','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraIssueInvoice','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'installationExecution','edit')
 $function$
$b6$ THEN RAISE EXCEPTION 'P0932F_BASELINE_6';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.prepare_no_invoice_correction(uuid,uuid,text,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $b7$CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_no_invoice_correction(p_request uuid, p_visit uuid, p_remaining text, p_number text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; proof jsonb; r public.installation_requests%ROWTYPE;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released'
  AND replacement_issue IS NULL AND replacement_local_invoice IS NULL) THEN RETURN NULL; END IF;
 IF current_setting('transaction_isolation')<>'read committed'
  OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P09_NO_INVOICE_BUSY'; END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released'
  AND replacement_issue IS NULL AND replacement_local_invoice IS NULL FOR UPDATE;
 IF c.actor IS DISTINCT FROM auth.uid() OR c.visit_ids IS DISTINCT FROM ARRAY[p_visit]
  OR p_remaining IS DISTINCT FROM 'completed' OR nullif(btrim(p_number),'') IS NOT NULL
  OR public.has_screen_permission('salesInvoices','add') IS NOT TRUE
  OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.request_id=p_request AND s.expires_at>clock_timestamp())
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_SCOPE'; END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 IF proof->>'state' IS DISTINCT FROM 'replacement_draft' OR proof->>'cycleId' IS DISTINCT FROM c.id::text
  OR proof->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb
  OR (proof->>'total')::numeric>r.final_amount OR r.final_amount IS NULL
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_PROOF'; END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,c.actor,'no_invoice');
 RETURN c.id;
END $function$
$b7$ THEN RAISE EXCEPTION 'P0932F_BASELINE_7';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.release_correction(uuid,uuid,bigint,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b8$CREATE OR REPLACE FUNCTION petatoe_p0913.release_correction(p_actor uuid, p_issue uuid, p_revision bigint, p_cycle uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE;q public.daftra_invoice_issue_requests%ROWTYPE;o jsonb;old_sub text;old_claims text;n integer;floor bigint;
BEGIN
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE id=p_cycle AND original_issue=p_issue AND actor=p_actor FOR UPDATE;
 IF c.state='released' THEN RETURN jsonb_build_object('released',true,'replay',true,'cycleId',c.id,'requestId',c.request_id,'unlockAllowed',true,'dispatchAllowed',false);END IF;
 IF c.state<>'financial_verified' OR c.remote_refund IS NULL OR c.refund_journal IS NULL OR (SELECT count(*) FROM petatoe_p0913.correction_receipts WHERE cycle_id=c.id AND reverse_payment IS NOT NULL AND reverse_journal IS NOT NULL)<>c.receipt_count OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.controlled_mode_active(p_revision) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929C_RELEASE_HOLD';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND request_id=c.request_id AND status='complete';
 IF date_trunc('month',(q.snapshot->>'executionDate')::date::timestamp) IS DISTINCT FROM date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh') THEN RAISE EXCEPTION 'P0929C_RELEASE_DATE_HOLD';END IF;
 o:=petatoe_p0913.correction_origin(p_actor,p_issue,p_revision);
 IF o->>'originSha256' IS DISTINCT FROM c.origin_sha256 OR o#>'{origin,stockPending}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,stockEvidence}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,warehouseActions}' IS DISTINCT FROM '[]'::jsonb OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.installation_request_id=c.request_id AND NOT(v.id=ANY(c.visit_ids))) OR (SELECT count(*) FROM public.installation_request_collection WHERE installation_request_id=c.request_id)<>1 THEN RAISE EXCEPTION 'P0929C_RELEASE_SCOPE';END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,p_actor,'release');
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 UPDATE public.sales_invoices SET status='ملغاة' WHERE id=c.original_invoice AND status='صادرة';GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'P0929C_ORIGINAL_INVOICE_HOLD';END IF;
 PERFORM public.cancel_installation_execution_visit_confirmation_group(c.request_id,c.visit_ids,'PETATOE-RET-'||c.id::text||' | '||c.reason);
 IF (SELECT count(*) FROM public.installation_execution_visits v WHERE v.installation_request_id=c.request_id AND v.id=ANY(c.visit_ids) AND v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.confirmed_at IS NULL)<>cardinality(c.visit_ids) THEN RAISE EXCEPTION 'P0929C_VISIT_REOPEN_HOLD';END IF;
 UPDATE public.installation_request_collection SET amount_collected=0,collection_status='غير محصل',payment_method=NULL,collection_reference=NULL,collection_notes=NULL,collected_at=NULL,collected_by=NULL,invoice_number=NULL,appointment_status='بانتظار التأكيد',updated_at=clock_timestamp() WHERE installation_request_id=c.request_id;
 GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'P0929C_COLLECTION_RESET_HOLD';END IF;
 SELECT coalesce(max(event_id),0) INTO floor FROM public.installation_collection_events WHERE request_id=c.request_id;
 DELETE FROM public.daftra_invoice_issue_request_visits WHERE issue_request_id=c.original_issue AND visit_id=ANY(c.visit_ids);GET DIAGNOSTICS n=ROW_COUNT;IF n<>cardinality(c.visit_ids) THEN RAISE EXCEPTION 'P0929C_QUEUE_MEMBERSHIP_HOLD';END IF;
 DELETE FROM public.daftra_p0906_operation_visits WHERE operation_id=c.original_operation AND visit_id=ANY(c.visit_ids);GET DIAGNOSTICS n=ROW_COUNT;IF n<>cardinality(c.visit_ids) THEN RAISE EXCEPTION 'P0929C_LEDGER_MEMBERSHIP_HOLD';END IF;
 UPDATE petatoe_p0913.correction_cycles SET state='released',release_at=clock_timestamp(),receipt_boundary=floor WHERE id=c.id;
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='release';
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 RETURN jsonb_build_object('released',true,'replay',false,'cycleId',c.id,'requestId',c.request_id,'unlockAllowed',true,'dispatchAllowed',false);
END $function$
$b8$ THEN RAISE EXCEPTION 'P0932F_BASELINE_8';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.return_actor_p0932c(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b9$CREATE OR REPLACE FUNCTION petatoe_p0913.return_actor_p0932c(p_actor uuid, p_issue uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) AND petatoe_p0913.actor_screen_p0932c(p_actor,'salesInvoices','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraFullReturn','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraFullReturn','add')
 $function$
$b9$ THEN RAISE EXCEPTION 'P0932F_BASELINE_9';END IF;
IF replace(pg_get_functiondef('public.cancel_installation_execution_visit_confirmation_group(uuid,uuid[],text)'::regprocedure),chr(13),'') IS DISTINCT FROM $b10$CREATE OR REPLACE FUNCTION public.cancel_installation_execution_visit_confirmation_group(p_request_id uuid, p_visit_ids uuid[], p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.installation_requests%rowtype;
  v_group_visit_ids uuid[];
  v_confirmed_visit_ids uuid[];
  v_min_visit_no integer;
begin
  if public.current_user_role() is distinct from 'super_admin'::public.app_role then
    raise exception 'إلغاء الكمية المنفذة متاح لمدير النظام فقط';
  end if;
  if p_request_id is null or coalesce(array_length(p_visit_ids,1),0)=0 then
    raise exception 'بيانات زيارة التنفيذ غير مكتملة';
  end if;

  select * into r from public.installation_requests where id=p_request_id for update;
  if not found then raise exception 'طلب التركيب غير موجود'; end if;

  -- Expand every supplied visit anchor to its canonical same-day/same-team execution group.
  select coalesce(array_agg(distinct g.id),array[]::uuid[])
    into v_group_visit_ids
  from unnest(p_visit_ids) as p(id)
  cross join lateral unnest(public.get_installation_execution_group_visit_ids(p_request_id,p.id)) as g(id);

  if coalesce(array_length(v_group_visit_ids,1),0)=0 then
    v_group_visit_ids:=p_visit_ids;
  end if;

  -- Cancel every confirmed visit in that logical execution group as one unit.
  select array_agg(v.id order by v.visit_no), min(v.visit_no)
    into v_confirmed_visit_ids, v_min_visit_no
  from public.installation_execution_visits v
  where v.installation_request_id=p_request_id
    and v.id=any(v_group_visit_ids)
    and v.status='مؤكدة';

  if coalesce(array_length(v_confirmed_visit_ids,1),0)=0 then
    raise exception 'لا توجد زيارة بكمية منفذة مؤكدة قابلة للإلغاء';
  end if;

  if exists(
    select 1 from public.sales_invoices si
    where si.status<>'ملغاة'
      and (
        si.installation_execution_visit_id=any(v_confirmed_visit_ids)
        or (si.installation_request_id=p_request_id and si.installation_execution_visit_id is null)
      )
  ) then
    raise exception 'لا يمكن إلغاء الكمية المنفذة بعد إصدار فاتورة لها';
  end if;

  -- Preserve the real multi-visit safety rule, but exclude siblings in the SAME canonical
  -- execution group. Their stage timestamps are intentionally mirrored by the grouped workflow.
  if exists(
    select 1
    from public.installation_execution_visits later
    where later.installation_request_id=p_request_id
      and not (later.id=any(v_group_visit_ids))
      and later.visit_no > v_min_visit_no
      and (
        later.on_route_at is not null or later.map_opened_at is not null or later.arrived_at is not null
        or later.started_at is not null or later.completed_at is not null
        or later.status in ('قيد التنفيذ','مؤكدة')
      )
  ) then
    raise exception 'لا يمكن إلغاء هذه الكمية بعد بدء أو تأكيد زيارة تنفيذ لاحقة مستقلة';
  end if;

  insert into public.installation_execution_quantity_audit(
    installation_request_id,visit_id,request_service_id,scheduled_quantity,confirmed_quantity,remaining_quantity,action,notes,created_by
  )
  select p_request_id,vs.visit_id,vs.request_service_id,coalesce(vs.scheduled_quantity,0),0,
         greatest(coalesce(rs.quantity,0)-coalesce((
           select sum(coalesce(other.executed_quantity,0))
           from public.installation_execution_visit_services other
           join public.installation_execution_visits ov on ov.id=other.visit_id
           where ov.installation_request_id=p_request_id
             and ov.status='مؤكدة'
             and not(other.visit_id=any(v_confirmed_visit_ids))
             and other.request_service_id=vs.request_service_id
         ),0),0),
         'confirmation_cancelled',nullif(trim(coalesce(p_reason,'')),''),auth.uid()
  from public.installation_execution_visit_services vs
  join public.installation_request_services rs on rs.id=vs.request_service_id
  where vs.visit_id=any(v_confirmed_visit_ids);

  update public.installation_execution_visit_services
  set executed_quantity=0,updated_at=now()
  where visit_id=any(v_confirmed_visit_ids);

  update public.installation_execution_visits
  set status='بانتظار التأكيد',
      confirmation_cancelled_at=now(),
      confirmation_cancelled_by=auth.uid(),
      confirmation_cancel_reason=nullif(trim(coalesce(p_reason,'')),''),
      confirmed_at=null,
      confirmed_by=null,
      confirmation_notes=null,
      selected_for_execution_at=null,
      selected_for_execution_by=null,
      updated_at=now()
  where installation_request_id=p_request_id and id=any(v_confirmed_visit_ids);

  update public.installation_requests
  set status='مكتمل',updated_at=now()
  where id=p_request_id;
end;
$function$
$b10$ THEN RAISE EXCEPTION 'P0932F_BASELINE_10';END IF;
IF replace(pg_get_functiondef('public.daftra_p0913_execution_port(uuid,uuid,text,bigint,uuid,text,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b11$CREATE OR REPLACE FUNCTION public.daftra_p0913_execution_port(p_actor uuid, p_issue uuid, p_action text, p_revision bigint, p_operation uuid DEFAULT NULL::uuid, p_fingerprint text DEFAULT NULL::text, p_ticket uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; a boolean;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT a FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action='status' THEN RETURN jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision),'ledger',CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END); END IF;
 IF p_action='audit' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_AUDIT_INPUT'; END IF;
  e:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text OR e#>>'{plan,snapshotSha256}' IS DISTINCT FROM q.snapshot_sha256 OR e->>'ledgerState' NOT IN ('remote_verified','complete') OR e->>'remoteId' IS NULL THEN
   RETURN jsonb_build_object('reason','REMOTE_ID_NOT_VERIFIED','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'dispatchAllowed',false);
  END IF;
  RETURN jsonb_build_object('reason','AUDIT_SCOPE_READY','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'snapshot',e,'dispatchAllowed',false,
   'finalization',(SELECT jsonb_build_object('remoteInvoice',f.remote_invoice,'remotePayment',f.remote_payment,'invoiceJournal',f.invoice_journal,'paymentJournal',f.payment_journal,'electronicStatus',f.electronic_status)||CASE WHEN f.executed_by='p0928_collection_v4' THEN jsonb_build_object('collection',(SELECT jsonb_build_object('gross',c.gross,'collected',c.collected,'outstanding',c.outstanding,'paymentCount',c.payment_count,'payments',(SELECT coalesce(jsonb_agg(p.proof ORDER BY p.event_id),'[]'::jsonb) FROM petatoe_p0913.collection_payment_evidence p WHERE p.issue=f.issue)) FROM petatoe_p0913.collection_finalization c WHERE c.issue=f.issue)) ELSE '{}'::jsonb END
    FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id AND f.operation=(e->>'operationId')::uuid AND f.remote_invoice=(e->>'remoteId')::bigint AND f.approved_actor=p_actor));
 END IF;
 IF p_action='preview' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_PREVIEW_INPUT'; END IF;
  RETURN petatoe_p0913.preview_paid_service(q.id,p_actor,p_revision)||jsonb_build_object('controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision));
 END IF;
 IF NOT ((s.requested_mode='live' AND a) OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF p_action='reserve' THEN RETURN petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 ELSIF p_action='claim' THEN RETURN petatoe_p0913.claim_reserved(p_issue,p_actor,p_operation,p_fingerprint,p_revision);
 ELSIF p_action='consume' THEN RETURN petatoe_p0913.consume_ticket(p_issue,p_operation,p_actor,p_ticket,p_fingerprint,p_revision);
 END IF;
 RAISE EXCEPTION 'P0913_ACTION';
END $function$
$b11$ THEN RAISE EXCEPTION 'P0932F_BASELINE_11';END IF;
IF replace(pg_get_functiondef('public.daftra_p0914_return_rows(uuid[])'::regprocedure),chr(13),'') IS DISTINCT FROM $b12$CREATE OR REPLACE FUNCTION public.daftra_p0914_return_rows(p_invoice_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); s public.daftra_integration_settings%ROWTYPE; x record; l jsonb; result jsonb:='[]'; stock_state text;
BEGIN
 IF uid IS NULL OR NOT (petatoe_p0913.actor_screen_p0932c(uid,'daftraCorrection','view') OR petatoe_p0913.actor_screen_p0932c(uid,'daftraFullReturn','view'))
 OR public.has_screen_permission('salesInvoices','edit') IS NOT TRUE
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE
 OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_RETURN_DENIED' USING ERRCODE='42501';END IF;
 IF coalesce(cardinality(p_invoice_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_invoice_ids,NULL::uuid) IS NOT NULL THEN RAISE EXCEPTION 'P0914_RETURN_INPUT' USING ERRCODE='22023';END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 FOR x IN
  SELECT q.id,q.request_id,q.visit_ids,q.snapshot,q.snapshot_sha256,i.id local_id,i.invoice_number,i.request_number local_number,e.operation,e.remote_invoice
  FROM petatoe_p12.finalization_evidence e
  JOIN public.daftra_invoice_issue_requests q ON q.id=e.issue AND q.actor_id=uid AND q.status='complete'
  JOIN public.sales_invoices i ON i.id=e.local_invoice AND i.installation_request_id=q.request_id
  JOIN public.installation_requests r ON r.id=q.request_id
  WHERE e.local_invoice=ANY(p_invoice_ids) AND e.approved_actor=uid AND e.electronic_status='Valid' AND (petatoe_p0913.correction_actor_p0932c(uid,q.id) OR petatoe_p0913.return_actor_p0932c(uid,q.id))
  AND i.source_type='installation' AND i.status='صادرة' AND i.is_without_invoice IS FALSE
  AND i.invoice_number IS NOT NULL AND btrim(i.invoice_number)<>''
  AND public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) IS TRUE
  AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released')
  ORDER BY i.id
 LOOP
  IF x.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(x.snapshot::text,'UTF8')),'hex') THEN CONTINUE;END IF;
  l:=public.daftra_p09_internal_invoice_plan(x.visit_ids);
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete'
  OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM x.id::text OR l->>'operationId' IS DISTINCT FROM x.operation::text
  OR l->>'remoteId' IS DISTINCT FROM x.remote_invoice::text THEN CONTINUE;END IF;
  stock_state:=CASE
   WHEN EXISTS(SELECT 1 FROM jsonb_array_elements(l#>'{plan,intent,lines}') z WHERE z->'stock' IS DISTINCT FROM 'false'::jsonb AND NOT(l#>>'{plan,schemaVersion}'='1' AND z->>'productId'='247' AND z->>'quantity'='1' AND NOT(z?'stock')))
   OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_dispatch_pending WHERE issue=x.id)
   OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=x.id)
   OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=x.id)
   THEN 'review_required' ELSE 'nonstock' END;
  result:=result||jsonb_build_array(jsonb_build_object('localInvoiceId',x.local_id,'localRequestNumber',x.local_number,'issueId',x.id,'requestNumber',x.snapshot->'requestNumber','customerName',x.snapshot->'customerName','executionDate',x.snapshot->'executionDate','visitCount',x.snapshot->'visitCount','net',x.snapshot->'net','gross',x.snapshot->'gross','lines',x.snapshot->'lines','status','complete','executionState','complete','verifiedNumber',x.invoice_number,'stockReturnState',stock_state));
 END LOOP;
 RETURN jsonb_build_object('code','P0914_RETURN_ROWS','revision',s.revision,'completed',result,'dispatchAllowed',false);
END $function$
$b12$ THEN RAISE EXCEPTION 'P0932F_BASELINE_12';END IF;
IF replace(pg_get_functiondef('public.daftra_p0914_workspace()'::regprocedure),chr(13),'') IS DISTINCT FROM $b13$CREATE OR REPLACE FUNCTION public.daftra_p0914_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; item jsonb; q public.daftra_invoice_issue_requests%ROWTYPE; rows_out jsonb:='[]'; completed jsonb:='[]'; l jsonb; n text;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active)
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_DENIED' USING ERRCODE='42501'; END IF;
 b:=public.daftra_p09_workspace_r2();
 IF b->>'code' IS DISTINCT FROM 'P090607_INVOICE_WORKSPACE' OR b->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'P0914_WORKSPACE_HOLD'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(b->'queue') LOOP
  -- Only the original actor may invoke general execution review.
  SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='awaiting_issue' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) AND request_id::text=item->>'requestId' AND anchor_visit_id::text=item->>'visitId' AND snapshot_sha256=encode(sha256(convert_to(snapshot::text,'UTF8')),'hex');
  IF FOUND AND petatoe_p0913.invoice_issue_p0932c(auth.uid(),q.id) THEN item:=item||jsonb_build_object('issueId',q.id,'controlledLive',petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,(b->>'revision')::bigint)); END IF;
  rows_out:=rows_out||jsonb_build_array(item);
 END LOOP;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE (actor_id=auth.uid() OR public.current_user_role()<>'super_admin') AND status='complete' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND (i.status='صادرة' OR (i.status='ملغاة' AND l->>'historical'='true')) AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'canExecute',petatoe_p0913.invoice_issue_p0932c(auth.uid(),q.id),'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState',CASE WHEN l->>'historical'='true' THEN 'reversed' ELSE 'complete' END,'verifiedNumber',n,'refundId',l->>'refund'));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $function$
$b13$ THEN RAISE EXCEPTION 'P0932F_BASELINE_13';END IF;
IF replace(pg_get_functiondef('public.daftra_p0922_progress_read(uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b14$CREATE OR REPLACE FUNCTION public.daftra_p0922_progress_read(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; p petatoe_p0913.issue_progress%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL OR petatoe_p0913.invoice_issue_p0932c(auth.uid(),p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=auth.uid();
 IF NOT FOUND THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO p FROM petatoe_p0913.issue_progress WHERE issue_id=q.id ORDER BY started_at DESC,run_id DESC LIMIT 1;
 RETURN jsonb_build_object('code','P0922_PROGRESS','issueId',q.id,'queueState',q.status,'stage',CASE WHEN q.status='complete' THEN 7 ELSE coalesce(p.stage,0) END,'state',CASE WHEN q.status='complete' THEN 'complete' ELSE coalesce(p.state,'idle') END,'reason',CASE WHEN q.status='complete' THEN NULL ELSE p.reason END,'action',p.action,'updatedAt',p.updated_at,'fresh',coalesce(p.updated_at>statement_timestamp()-interval '180 seconds',false));
END $function$
$b14$ THEN RAISE EXCEPTION 'P0932F_BASELINE_14';END IF;
IF replace(pg_get_functiondef('public.daftra_p0929_correction_dispatch_port(uuid,uuid,bigint,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $b15$CREATE OR REPLACE FUNCTION public.daftra_p0929_correction_dispatch_port(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE st jsonb; c petatoe_p0913.correction_cycles%ROWTYPE; body jsonb; sha text; o jsonb;
BEGIN
 -- Existing port supplies the same actor/revision/request-lock policy as C.
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'P0929D_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('status','claim') OR (p_action='status' AND p_payload IS NOT NULL)
 THEN RAISE EXCEPTION 'P0929D_INPUT'; END IF;
 st:=public.daftra_p0929_correction_port(p_actor,p_issue,p_revision,'status',null);
 IF st->>'state'='none' THEN
  IF p_action='claim' THEN RAISE EXCEPTION 'P0929D_NO_CYCLE'; END IF;
  RETURN jsonb_build_object('state','none','claimed',false,'dispatchAllowed',false,'retryAllowed',false,'unlockAllowed',false);
 END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE original_issue=p_issue FOR UPDATE;
 body:=petatoe_p0913.correction_dispatch_body(c);
 sha:=encode(sha256(convert_to(body::text,'UTF8')),'hex');
 IF c.dispatch_claimed_at IS NOT NULL AND
 (c.dispatch_body IS DISTINCT FROM body OR c.dispatch_sha256 IS DISTINCT FROM sha)
 THEN RAISE EXCEPTION 'P0929D_DISPATCH_INTEGRITY'; END IF;
 IF p_action='claim' THEN
  IF c.dispatch_claimed_at IS NOT NULL THEN RAISE EXCEPTION 'P0929D_ALREADY_CLAIMED'; END IF;
  IF c.state<>'reserved' OR c.issue_date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
   OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.controlled_mode_active(p_revision)
   OR NOT petatoe_p0913.controlled_coverage_fresh()
   OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue')
   OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp())
  THEN RAISE EXCEPTION 'P0929D_CLAIM_HOLD'; END IF;
  IF p_payload IS DISTINCT FROM jsonb_build_object('cycleId',c.id,'originSha256',c.origin_sha256,'body',body)
  THEN RAISE EXCEPTION 'P0929D_BODY_MISMATCH'; END IF;
  o:=petatoe_p0913.correction_origin(p_actor,p_issue,p_revision);
  IF o->>'originSha256' IS DISTINCT FROM c.origin_sha256 THEN RAISE EXCEPTION 'P0929D_ORIGIN_CHANGED'; END IF;
  UPDATE petatoe_p0913.correction_cycles SET dispatch_body=body,dispatch_sha256=sha,dispatch_claimed_at=clock_timestamp()
  WHERE id=c.id AND dispatch_claimed_at IS NULL RETURNING * INTO STRICT c;
 END IF;
 RETURN jsonb_build_object('state',CASE WHEN c.state='reserved' AND c.dispatch_claimed_at IS NOT NULL THEN 'sent_unknown' ELSE c.state END,
 'claimed',p_action='claim','claimRecorded',c.dispatch_claimed_at IS NOT NULL,'cycleId',c.id,
 'originSha256',c.origin_sha256,'reference','PETATOE-RET-'||c.id::text,'date',c.issue_date,
 'body',body,'bodySha256',sha,'reversalPlan',c.reversal_plan,
 'originalPlan',c.origin#>'{ledger,plan}','claimedAt',c.dispatch_claimed_at,
 'refund',c.remote_refund::text,'refundJournal',c.refund_journal::text,'replacementIssue',c.replacement_issue,
 'dispatchAllowed',false,'retryAllowed',false,'unlockAllowed',false);
END $function$
$b15$ THEN RAISE EXCEPTION 'P0932F_BASELINE_15';END IF;
IF replace(pg_get_functiondef('public.daftra_p0929_correction_port(uuid,uuid,bigint,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $b16$CREATE OR REPLACE FUNCTION public.daftra_p0929_correction_port(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; o jsonb; x jsonb; m jsonb; plan jsonb; rr bigint; rj bigint; pay bigint; pj bigint; rc petatoe_p0913.correction_receipts%ROWTYPE;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.correction_actor_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0929C_DENIED' USING ERRCODE='42501';END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0929C_REVISION';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0929C_BUSY';END IF;
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE original_issue=q.id FOR UPDATE;
 IF p_action='status' AND p_payload IS NULL THEN
  IF c.id IS NULL THEN RETURN jsonb_build_object('state','none','origin',petatoe_p0913.correction_origin(p_actor,q.id,p_revision),'dispatchAllowed',false,'unlockAllowed',false);END IF;
  IF c.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(c.origin::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0929C_ARCHIVE_INTEGRITY';END IF;
  RETURN jsonb_build_object('state',c.state,'cycleId',c.id,'generation',c.generation,'reference','PETATOE-RET-'||c.id::text,'originSha256',c.origin_sha256,'gross',to_char(c.gross,'FM999999999999990.00'),'collected',to_char(c.collected,'FM999999999999990.00'),'receiptCount',c.receipt_count,'refund',c.remote_refund::text,'refundJournal',c.refund_journal::text,'replacementIssue',c.replacement_issue,'dispatchAllowed',false,'unlockAllowed',false);
 END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'P0929C_INPUT';END IF;
 IF p_action='reserve' THEN
  IF c.id IS NOT NULL OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.controlled_mode_active(p_revision) OR NOT petatoe_p0913.controlled_coverage_fresh() OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929C_RESERVE_HOLD';END IF;
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['date','originSha256','plan','reason'] OR p_payload->>'date' IS DISTINCT FROM ((clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date)::text OR length(btrim(coalesce(p_payload->>'reason',''))) NOT BETWEEN 3 AND 300 THEN RAISE EXCEPTION 'P0929C_INPUT';END IF;
  o:=petatoe_p0913.correction_origin(p_actor,q.id,p_revision);m:=o->'receipts';plan:=p_payload->'plan';
  IF date_trunc('month',(q.snapshot->>'executionDate')::date::timestamp) IS DISTINCT FROM date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh') OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.installation_request_id=q.request_id AND NOT(v.id=ANY(q.visit_ids))) THEN RAISE EXCEPTION 'P0929C_CORRECTION_SCOPE_NOT_READY';END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(o#>'{origin,ledger,plan,intent,lines}') line_row WHERE line_row->'stock' IS DISTINCT FROM 'false'::jsonb AND NOT (o#>>'{origin,ledger,plan,schemaVersion}'='1' AND line_row->>'productId'='247' AND line_row->>'quantity'='1' AND NOT(line_row ? 'stock'))) OR o#>'{origin,stockPending}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,stockEvidence}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,warehouseActions}' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'P0929C_STOCK_REVERSAL_NOT_READY';END IF;
  IF p_payload->>'originSha256' IS DISTINCT FROM o->>'originSha256' OR plan->>'contract' IS DISTINCT FROM 'FULL_RECEIPT_REVERSAL_V1' OR plan->>'remoteInvoice' IS DISTINCT FROM o#>>'{origin,finalization,remote_invoice}' OR plan->>'originalInvoiceJournal' IS DISTINCT FROM o#>>'{origin,finalization,invoice_journal}' OR plan->>'clientId' IS DISTINCT FROM o#>>'{origin,ledger,plan,intent,clientId}' OR plan->>'gross' IS DISTINCT FROM o->>'gross' OR plan->>'reversedTotal' IS DISTINCT FROM o->>'collected' OR (plan->>'uncollected')::numeric IS DISTINCT FROM (o->>'gross')::numeric-(o->>'collected')::numeric OR jsonb_typeof(plan->'payments') IS DISTINCT FROM 'array' OR jsonb_array_length(plan->'payments')<>jsonb_array_length(m) OR EXISTS(SELECT 1 FROM jsonb_array_elements(m) z WHERE (SELECT count(*) FROM jsonb_array_elements(plan->'payments') y WHERE (y-ARRAY['clientAccount','treasuryAccount'])=z AND coalesce(y->>'clientAccount','') ~ '^[1-9][0-9]{0,14}$' AND coalesce(y->>'treasuryAccount','') ~ '^[1-9][0-9]{0,14}$' AND y->>'clientAccount'<>y->>'treasuryAccount')<>1) THEN RAISE EXCEPTION 'P0929C_PLAN_MISMATCH';END IF;
  INSERT INTO petatoe_p0913.correction_cycles(original_issue,request_id,original_operation,original_invoice,original_remote,original_journal,original_fingerprint,previous_cycle,generation,visit_ids,origin,origin_sha256,gross,collected,receipt_count,reversal_plan,reason,actor,issue_date)
  VALUES(q.id,q.request_id,(o#>>'{origin,ledger,id}')::uuid,(o#>>'{origin,finalization,local_invoice}')::uuid,(o#>>'{origin,finalization,remote_invoice}')::bigint,(o#>>'{origin,finalization,invoice_journal}')::bigint,o#>>'{origin,ledger,fingerprint}',(o->>'previousCycle')::uuid,(o->>'generation')::int,q.visit_ids,o->'origin',o->>'originSha256',(o->>'gross')::numeric,(o->>'collected')::numeric,jsonb_array_length(m),plan,btrim(p_payload->>'reason'),p_actor,(p_payload->>'date')::date) RETURNING * INTO c;
  INSERT INTO petatoe_p0913.correction_receipts(cycle_id,original_payment,original_journal,amount,method,treasury_id,original_date,original_reference)
  SELECT c.id,(z->>'remotePayment')::bigint,(z->>'paymentJournal')::bigint,(z->>'amount')::numeric,z->>'method',(z->>'treasuryId')::bigint,(z->>'date')::date,z->>'reference' FROM jsonb_array_elements(m) z;
  RETURN jsonb_build_object('reserved',true,'cycleId',c.id,'reference','PETATOE-RET-'||c.id::text,'originSha256',c.origin_sha256,'dispatchAllowed',false,'unlockAllowed',false);
 ELSIF p_action='verify_financial' THEN
  IF c.id IS NULL OR c.state NOT IN ('reserved','financial_verified') OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['cycleId','payments','reference','refund','refundJournal','reversedTotal'] OR p_payload->>'cycleId' IS DISTINCT FROM c.id::text OR p_payload->>'reference' IS DISTINCT FROM 'PETATOE-RET-'||c.id::text OR p_payload->>'reversedTotal' IS DISTINCT FROM to_char(c.collected,'FM999999999999990.00') OR coalesce(p_payload->>'refund','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_payload->>'refundJournal','') !~ '^[1-9][0-9]{0,14}$' OR jsonb_typeof(p_payload->'payments') IS DISTINCT FROM 'array' OR jsonb_array_length(p_payload->'payments')<>c.receipt_count THEN RAISE EXCEPTION 'P0929C_PROOF_HOLD';END IF;
  rr:=(p_payload->>'refund')::bigint;rj:=(p_payload->>'refundJournal')::bigint;
  IF c.state='reserved' THEN
   o:=petatoe_p0913.correction_origin(p_actor,q.id,p_revision);
   IF o->>'originSha256' IS DISTINCT FROM c.origin_sha256 THEN RAISE EXCEPTION 'P0929C_ORIGIN_CHANGED';END IF;
  ELSIF c.remote_refund IS DISTINCT FROM rr OR c.refund_journal IS DISTINCT FROM rj THEN RAISE EXCEPTION 'P0929C_PROOF_CONFLICT';END IF;
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_invoice=rr OR invoice_journal=rj OR payment_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE payment_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE payment_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations WHERE remote_refund=rr OR refund_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_receipts WHERE original_journal=rj OR reverse_journal=rj) THEN RAISE EXCEPTION 'P0929C_PROOF_CONFLICT';END IF;
  FOR x IN SELECT value FROM jsonb_array_elements(p_payload->'payments') LOOP
   IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(x) k) IS DISTINCT FROM ARRAY['amount','date','method','originalJournal','originalPayment','reference','reverseJournal','reversePayment','treasuryId'] OR coalesce(x->>'originalPayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(x->>'reversePayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(x->>'reverseJournal','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0929C_PAYMENT_PROOF';END IF;
   SELECT * INTO STRICT rc FROM petatoe_p0913.correction_receipts WHERE cycle_id=c.id AND original_payment=(x->>'originalPayment')::bigint FOR UPDATE;
   pay:=(x->>'reversePayment')::bigint;pj:=(x->>'reverseJournal')::bigint;
   IF x->>'originalJournal' IS DISTINCT FROM rc.original_journal::text OR x->>'amount' IS DISTINCT FROM to_char(rc.amount,'FM999999999999990.00') OR x->>'method' IS DISTINCT FROM rc.method OR x->>'treasuryId' IS DISTINCT FROM rc.treasury_id::text OR x->>'date' IS DISTINCT FROM c.issue_date::text OR x->>'reference' IS DISTINCT FROM 'PETATOE-REV-'||c.id::text||'-'||rc.original_payment::text OR pj=rj OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_payment=pay OR invoice_journal=pj OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE remote_payment=pay OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE remote_payment=pay OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations WHERE refund_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE original_journal=pj OR refund_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_receipts WHERE original_payment=pay OR original_journal=pj) THEN RAISE EXCEPTION 'P0929C_PAYMENT_PROOF';END IF;
   IF rc.reverse_payment IS NOT NULL THEN
    IF rc.reverse_payment IS DISTINCT FROM pay OR rc.reverse_journal IS DISTINCT FROM pj OR rc.reverse_reference IS DISTINCT FROM x->>'reference' THEN RAISE EXCEPTION 'P0929C_PAYMENT_CONFLICT';END IF;
   ELSE
    UPDATE petatoe_p0913.correction_receipts SET reverse_payment=pay,reverse_journal=pj,reverse_reference=x->>'reference',reversed_at=clock_timestamp() WHERE original_payment=rc.original_payment;
   END IF;
  END LOOP;
  IF (SELECT count(DISTINCT z->>'originalPayment') FROM jsonb_array_elements(p_payload->'payments') z)<>c.receipt_count OR (SELECT count(*) FROM petatoe_p0913.correction_receipts WHERE cycle_id=c.id AND reverse_payment IS NOT NULL)<>c.receipt_count THEN RAISE EXCEPTION 'P0929C_PAYMENT_INCOMPLETE';END IF;
  UPDATE petatoe_p0913.correction_cycles SET state='financial_verified',remote_refund=rr,refund_journal=rj,financial_verified_at=coalesce(financial_verified_at,clock_timestamp()) WHERE id=c.id;
  RETURN jsonb_build_object('financialVerified',true,'replay',c.state='financial_verified','cycleId',c.id,'dispatchAllowed',false,'unlockAllowed',false);
 ELSIF p_action='release' THEN
  IF c.id IS NULL OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['cycleId'] OR p_payload->>'cycleId' IS DISTINCT FROM c.id::text THEN RAISE EXCEPTION 'P0929C_RELEASE_INPUT';END IF;
  RETURN petatoe_p0913.release_correction(p_actor,q.id,p_revision,c.id);
 END IF;
 RAISE EXCEPTION 'P0929C_ACTION';
END $function$
$b16$ THEN RAISE EXCEPTION 'P0932F_BASELINE_16';END IF;
IF replace(pg_get_functiondef('public.daftra_p0929_refund_port(uuid,uuid,bigint,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $b17$CREATE OR REPLACE FUNCTION public.daftra_p0929_refund_port(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE;q public.daftra_invoice_issue_requests%ROWTYPE;f petatoe_p12.finalization_evidence%ROWTYPE;r petatoe_p0913.refund_operations%ROWTYPE;sc jsonb; i jsonb; gross numeric; paid numeric; active boolean; exists_row boolean; rid bigint; jid bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT (petatoe_p0913.return_actor_p0932c(p_actor,p_issue) OR (p_action='status' AND p_payload IS NULL AND petatoe_p0913.correction_actor_p0932c(p_actor,p_issue))) THEN RAISE EXCEPTION 'P0929_DENIED' USING ERRCODE='42501';END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0929_REVISION';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0929_BUSY';END IF;
 SELECT * INTO STRICT f FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND approved_actor=p_actor;
 sc:=public.daftra_p0913_execution_port(p_actor,p_issue,'audit',p_revision);
 IF sc->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR sc#>>'{snapshot,ledgerState}' IS DISTINCT FROM 'complete' OR sc#>>'{snapshot,remoteId}' IS DISTINCT FROM f.remote_invoice::text OR sc#>>'{finalization,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text OR NOT EXISTS(SELECT 1 FROM public.sales_invoices v WHERE v.id=f.local_invoice AND v.installation_request_id=q.request_id AND v.status='صادرة' AND NOT v.is_without_invoice) THEN RAISE EXCEPTION 'P0929_SCOPE_HOLD';END IF;
 i:=sc#>'{snapshot,plan,intent}';gross:=(i->>'gross')::numeric;
 SELECT coalesce(sum((x->>'amount')::numeric),0) INTO paid FROM jsonb_array_elements(sc#>'{snapshot,plan,paymentEvents}') x;
 active:=petatoe_p0913.expanded_dispatch_active(p_revision) AND petatoe_p0913.controlled_mode_active(p_revision);
 SELECT * INTO r FROM petatoe_p0913.refund_operations WHERE issue=q.id FOR UPDATE;exists_row:=FOUND;
 IF p_action='status' AND p_payload IS NULL THEN
 IF active AND NOT exists_row AND NOT petatoe_p0913.controlled_coverage_fresh() THEN PERFORM petatoe_p0913.evidence_tick(true);END IF;
 RETURN jsonb_build_object('scope',sc,'active',active,'coverageFresh',petatoe_p0913.controlled_coverage_fresh(),'operation',CASE WHEN exists_row THEN jsonb_build_object('id',r.id,'state',r.state,'reference','PETATOE-RET-'||r.id::text,'date',r.issue_date,'gross',to_char(r.gross,'FM999999999999990.00'),'retained',to_char(r.retained_amount,'FM999999999999990.00'),'reason',r.reason,'plan',r.plan,'remoteRefund',r.remote_refund::text,'refundJournal',r.refund_journal::text) ELSE NULL END);
 END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'P0929_INPUT';END IF;
 IF p_action='claim' THEN
 IF NOT active OR exists_row OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE issue=q.id) OR NOT petatoe_p0913.controlled_coverage_fresh() OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929_CLAIM_HOLD';END IF;
 IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['date','gross','plan','reason','retained'] OR p_payload->>'gross' IS DISTINCT FROM to_char(gross,'FM999999999999990.00') OR p_payload->>'retained' IS DISTINCT FROM to_char(paid,'FM999999999999990.00') OR p_payload->>'date' IS DISTINCT FROM ((clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date)::text OR length(btrim(coalesce(p_payload->>'reason',''))) NOT BETWEEN 3 AND 300 OR jsonb_typeof(p_payload->'plan') IS DISTINCT FROM 'object' OR octet_length((p_payload->'plan')::text)>40000 THEN RAISE EXCEPTION 'P0929_CLAIM_INPUT';END IF;
 IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload->'plan') k) IS DISTINCT FROM ARRAY['client','discount','gross','invoiceDate','journal','lines','net','paid','remoteInvoice','source','store','vat'] OR p_payload#>>'{plan,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text OR p_payload#>>'{plan,client}' IS DISTINCT FROM i->>'clientId' OR p_payload#>>'{plan,gross}' IS DISTINCT FROM p_payload->>'gross' OR p_payload#>>'{plan,store}' IS DISTINCT FROM i->>'storeId' OR p_payload#>>'{plan,source}' IS DISTINCT FROM i->>'sourceId' OR p_payload#>>'{plan,invoiceDate}' IS DISTINCT FROM coalesce(i->>'invoiceDate',i->>'executionDate') OR (p_payload#>>'{plan,net}')::numeric IS DISTINCT FROM (i->>'net')::numeric OR (p_payload#>>'{plan,vat}')::numeric IS DISTINCT FROM (i->>'vat')::numeric OR p_payload#>>'{plan,journal,id}' IS DISTINCT FROM f.invoice_journal::text OR jsonb_typeof(p_payload#>'{plan,lines}') IS DISTINCT FROM 'array' OR jsonb_array_length(p_payload#>'{plan,lines}')<>jsonb_array_length(i->'lines') OR jsonb_typeof(p_payload#>'{plan,paid}') IS DISTINCT FROM 'array' OR jsonb_array_length(p_payload#>'{plan,paid}')<>jsonb_array_length(sc#>'{snapshot,plan,paymentEvents}') THEN RAISE EXCEPTION 'P0929_FROZEN_PLAN_HOLD';END IF;
 IF gross<=0 OR paid<0 OR paid>gross OR EXISTS(SELECT 1 FROM jsonb_array_elements(i->'lines') x WHERE (x->'stock' IS DISTINCT FROM 'false'::jsonb AND NOT (sc#>>'{snapshot,plan,schemaVersion}'='1' AND x->>'productId'='247' AND x->>'quantity'='1' AND NOT (x ? 'stock')))) THEN RAISE EXCEPTION 'P0929_SERVICE_ONLY_HOLD';END IF;
 INSERT INTO petatoe_p0913.refund_operations(issue,local_invoice,actor,remote_invoice,fingerprint,issue_date,gross,retained_amount,reason,plan)
 VALUES(q.id,f.local_invoice,p_actor,f.remote_invoice,sc#>>'{snapshot,fingerprint}',(p_payload->>'date')::date,gross,paid,btrim(p_payload->>'reason'),p_payload->'plan') RETURNING * INTO r;
 RETURN jsonb_build_object('claimed',true,'id',r.id,'state',r.state,'reference','PETATOE-RET-'||r.id::text,'date',r.issue_date,'gross',to_char(gross,'FM999999999999990.00'),'retained',to_char(paid,'FM999999999999990.00'),'reason',r.reason,'plan',r.plan,'remoteRefund',null,'refundJournal',null);
 ELSIF p_action='finalize' THEN
 IF NOT exists_row OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['id','reference','refundJournal','remoteRefund'] OR p_payload->>'id' IS DISTINCT FROM r.id::text OR p_payload->>'reference' IS DISTINCT FROM 'PETATOE-RET-'||r.id::text OR coalesce(p_payload->>'remoteRefund','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_payload->>'refundJournal','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0929_PROOF_HOLD';END IF;
 rid:=(p_payload->>'remoteRefund')::bigint;jid:=(p_payload->>'refundJournal')::bigint;
 IF r.fingerprint IS DISTINCT FROM sc#>>'{snapshot,fingerprint}' OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_invoice=rid OR invoice_journal=jid OR payment_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE payment_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE payment_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=jid) THEN RAISE EXCEPTION 'P0929_PROOF_CONFLICT';END IF;
 IF r.state='verified' THEN IF r.remote_refund IS DISTINCT FROM rid OR r.refund_journal IS DISTINCT FROM jid THEN RAISE EXCEPTION 'P0929_PROOF_CONFLICT';END IF;RETURN jsonb_build_object('verified',true,'replay',true);END IF;
 UPDATE petatoe_p0913.refund_operations SET state='verified',remote_refund=rid,refund_journal=jid,verified_at=clock_timestamp() WHERE issue=q.id AND state='sent_unknown';
 RETURN jsonb_build_object('verified',true,'replay',false);
 END IF;
 RAISE EXCEPTION 'P0929_ACTION';
END $function$
$b17$ THEN RAISE EXCEPTION 'P0932F_BASELINE_17';END IF;
IF replace(pg_get_functiondef('public.daftra_p0931_confirmation_receipts(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b18$CREATE OR REPLACE FUNCTION public.daftra_p0931_confirmation_receipts(p_request uuid, p_visit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE mode jsonb; ids uuid[]; co public.installation_request_collection%ROWTYPE;
 rows jsonb; observed bigint; receipts bigint; bad bigint; total numeric; last_amount numeric; last_method text; genesis bigint; reset_id bigint; replacement petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
  IF petatoe_p0913.confirmation_scope_p0932(p_request,p_visit) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 mode:=public.daftra_p0931_confirmation_mode(p_request);
 IF mode->>'selected_mode' IS DISTINCT FROM 'controlled'
 OR NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=p_visit AND v.installation_request_id=p_request AND v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.confirmed_at IS NULL)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_SCOPE_HOLD' USING ERRCODE='42501'; END IF;
 ids:=public.get_installation_execution_group_visit_ids(p_request,p_visit);
 IF coalesce(cardinality(ids),0)<>1 OR NOT coalesce(p_visit=ANY(ids),false)
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 SELECT * INTO co FROM public.installation_request_collection WHERE installation_request_id=p_request;
 SELECT * INTO replacement FROM petatoe_p0913.correction_cycles c WHERE c.request_id=p_request AND c.state='released' AND c.replacement_issue IS NULL AND c.replacement_local_invoice IS NULL;
 IF FOUND THEN
  IF replacement.actor IS DISTINCT FROM auth.uid() OR petatoe_p0913.invoice_visit_p0932c(auth.uid(),p_request,p_visit) IS NOT TRUE
  OR public.has_screen_permission('installationExecution','edit') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE
  OR replacement.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR replacement.dispatch_claimed_at IS NULL OR replacement.release_at IS NULL OR replacement.receipt_boundary IS NULL
  OR replacement.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(replacement.origin::text,'UTF8')),'hex')
  OR replacement.remote_refund IS NULL OR replacement.refund_journal IS NULL OR replacement.financial_verified_at IS NULL
  OR (SELECT count(*) FROM petatoe_p0913.correction_receipts c WHERE c.cycle_id=replacement.id AND c.reverse_payment IS NOT NULL AND c.reverse_journal IS NOT NULL)<>replacement.receipt_count
  OR NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=replacement.original_invoice AND i.status='ملغاة' AND i.installation_request_id=p_request)
  OR petatoe_p0913.correction_active_finance(p_request)
  OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request AND e.event_id>replacement.receipt_boundary)
  OR EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.request_id=p_request)
  OR co.amount_collected IS NULL OR co.amount_collected>999999999999.99 OR co.amount_collected<0 OR co.amount_collected<>round(co.amount_collected,2) OR nullif(btrim(co.invoice_number),'') IS NOT NULL
  OR (co.amount_collected>0 AND coalesce(co.payment_method,'') NOT IN ('نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة'))
  THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false);END IF;
  RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','replacement_draft','rows','[]'::jsonb,'total',to_char(co.amount_collected,'FM999999999999990.00'),'method',co.payment_method,'cycleId',replacement.id,'dispatchAllowed',false);
 END IF;
 -- Only the earliest pristine zero INSERT is initialization, not a receipt.
 SELECT e.event_id INTO genesis FROM public.installation_collection_events e
 WHERE e.request_id=p_request AND e.event_id=(SELECT min(z.event_id) FROM public.installation_collection_events z WHERE z.request_id=p_request)
 AND e.change_kind='INSERT' AND e.old_amount IS NULL AND e.new_amount=0
 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id);
 reset_id:=petatoe_p0913.preissue_receipt_floor(p_request);
 IF reset_id>0 THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.preissue_collection_revisions a JOIN public.installation_collection_events e ON e.event_id=a.reset_event
    WHERE a.reset_event=reset_id AND a.request_id=p_request AND a.visit_id=p_visit AND e.request_id=p_request AND e.change_kind='UPDATE' AND e.actor_id=a.actor_id AND e.old_amount=a.old_total AND e.new_amount=0 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
    AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) THEN
    RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
  genesis:=reset_id;
 END IF;
 SELECT count(*) INTO observed FROM (SELECT 1 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0) AND NOT (petatoe_p0913.card_label_only(e) AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) LIMIT 1001) x;
 SELECT count(*) INTO receipts FROM (SELECT 1 FROM public.installation_collection_receipt_evidence WHERE request_id=p_request AND event_id>coalesce(genesis,0) LIMIT 21) x;
 IF observed=0 AND receipts=0 AND coalesce(co.amount_collected,0)=0 AND co.payment_method IS NULL AND co.collection_reference IS NULL AND co.collected_at IS NULL AND co.collected_by IS NULL THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','uncollected','rows','[]'::jsonb,'total','0.00','dispatchAllowed',false); END IF;
 IF observed<>receipts OR receipts NOT BETWEEN 1 AND 20 THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 WITH chain AS (
 SELECT e.*,lag(e.new_amount,1,0::numeric) OVER(ORDER BY e.event_id) prior,
 lag(e.new_method) OVER(ORDER BY e.event_id) prior_method,
 lag(e.new_reference) OVER(ORDER BY e.event_id) prior_reference,
 lag(e.new_collected_at) OVER(ORDER BY e.event_id) prior_stamp,
 lag(e.new_collected_by) OVER(ORDER BY e.event_id) prior_actor,
 petatoe_p0913.card_label_only(e) label_only
 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0)
 )
 SELECT count(*) INTO bad FROM chain e LEFT JOIN public.installation_collection_receipt_evidence r ON r.event_id=e.event_id
 WHERE CASE WHEN e.label_only AND r.event_id IS NULL THEN
 NOT (e.old_amount IS NOT DISTINCT FROM e.prior AND e.old_method IS NOT DISTINCT FROM e.prior_method
 AND e.old_reference IS NOT DISTINCT FROM e.prior_reference AND e.old_collected_at IS NOT DISTINCT FROM e.prior_stamp
 AND e.old_collected_by IS NOT DISTINCT FROM e.prior_actor)
 ELSE r.event_id IS NULL OR e.change_kind NOT IN ('INSERT','UPDATE') OR (e.change_kind='UPDATE' AND e.old_amount IS NULL)
 OR coalesce(e.old_amount,0) IS DISTINCT FROM e.prior OR e.new_amount IS NULL
 OR e.new_amount-coalesce(e.old_amount,0) IS DISTINCT FROM r.amount OR r.amount<=0 OR r.amount<>round(r.amount,2)
 OR r.request_id IS DISTINCT FROM p_request OR r.anchor_visit_id IS DISTINCT FROM p_visit
 OR r.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR e.actor_id IS DISTINCT FROM r.actor_id
 OR e.new_collected_by IS DISTINCT FROM r.actor_id OR e.new_collected_at IS DISTINCT FROM r.collected_at
 OR e.new_method IS DISTINCT FROM r.payment_method
 OR r.payment_method NOT IN ('نقدي','تحويل','تحويل بنكي','بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة')
 OR NOT EXISTS(SELECT 1 FROM public.installation_financial_operations o
 WHERE o.user_id=r.actor_id AND o.operation_key=r.operation_key AND o.operation_type='collection'
 AND o.payload_hash=r.payload_hash AND o.installation_request_id=p_request AND o.installation_execution_visit_id=p_visit
 AND o.result->'amountCollected'=to_jsonb(e.new_amount) AND o.result->>'paymentMethod'=r.payment_method) END;
 SELECT sum(r.amount),jsonb_agg(jsonb_build_object('eventId',r.event_id::text,'amount',to_char(r.amount,'FM999999999999990.00'),
 'method',r.payment_method,'reference',e.new_reference,'collectedAt',r.collected_at) ORDER BY r.event_id)
 INTO total,rows FROM public.installation_collection_receipt_evidence r JOIN public.installation_collection_events e ON e.event_id=r.event_id
 WHERE r.request_id=p_request AND r.event_id>coalesce(genesis,0);
 SELECT new_amount,new_method INTO last_amount,last_method FROM public.installation_collection_events
 WHERE request_id=p_request ORDER BY event_id DESC LIMIT 1;
 IF bad<>0 OR jsonb_array_length(rows) IS DISTINCT FROM receipts OR total IS DISTINCT FROM co.amount_collected OR total IS DISTINCT FROM last_amount OR co.payment_method IS DISTINCT FROM last_method THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','verified','rows',rows,
 'total',to_char(total,'FM999999999999990.00'),'dispatchAllowed',false);
END;
$function$
$b18$ THEN RAISE EXCEPTION 'P0932F_BASELINE_18';END IF;
IF replace(pg_get_functiondef('public.p10_p0928_later_collection_internal(uuid,uuid,bigint,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $b19$CREATE OR REPLACE FUNCTION public.p10_p0928_later_collection_internal(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; c petatoe_p0913.collection_finalization%ROWTYPE; l petatoe_p0913.later_collection_receipts%ROWTYPE; sc jsonb; rows jsonb; due numeric; n integer; can_send boolean; a numeric; meth text; ref text; dt date; tr bigint; rp bigint; pj bigint; result jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT (petatoe_p0913.later_actor_p0932c(p_actor,p_issue) OR (p_action='status' AND p_payload IS NULL AND petatoe_p0913.correction_actor_p0932c(p_actor,p_issue))) THEN RAISE EXCEPTION 'P0928_LATER_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0928_LATER_REVISION'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0928_LATER_BUSY';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete' FOR UPDATE;
 SELECT * INTO STRICT f FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND approved_actor=p_actor AND executed_by='p0928_collection_v4';
 SELECT * INTO STRICT c FROM petatoe_p0913.collection_finalization WHERE issue=q.id;
 IF NOT EXISTS(SELECT 1 FROM public.sales_invoices i JOIN public.installation_request_collection co ON co.installation_request_id=i.installation_request_id AND co.invoice_number=i.invoice_number WHERE i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice AND co.amount_collected=c.collected) THEN RAISE EXCEPTION 'P0928_LATER_LOCAL_HOLD';END IF;
 sc:=public.daftra_p0913_execution_port(p_actor,q.id,'audit',p_revision);
 IF sc->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR sc#>>'{snapshot,ledgerState}' IS DISTINCT FROM 'complete' OR sc#>>'{snapshot,plan,intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR sc#>>'{snapshot,remoteId}' IS DISTINCT FROM f.remote_invoice::text OR sc#>>'{finalization,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text THEN RAISE EXCEPTION 'P0928_LATER_SCOPE'; END IF;
 SELECT c.outstanding-coalesce(sum(amount) FILTER(WHERE state='complete'),0),count(*)::int,coalesce(jsonb_agg(jsonb_build_object('id',id,'state',state,'amount',to_char(amount,'FM999999999999990.00'),'date',paid_date,'method',method,'treasuryId',treasury_id::text,'reference','PETATOE-PAY-'||id::text,'remotePayment',remote_payment::text,'paymentJournal',payment_journal::text) ORDER BY created_at,id),'[]'::jsonb) INTO due,n,rows FROM petatoe_p0913.later_collection_receipts WHERE issue=q.id;
 IF due<0 OR n>20 THEN RAISE EXCEPTION 'P0928_LATER_TOTAL';END IF;
 can_send:=petatoe_p0913.expanded_dispatch_active(p_revision) AND ((s.requested_mode='manual' AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode WHERE singleton AND enabled AND settings_revision=p_revision)) OR (s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled)));
 result:=jsonb_build_object('scope',sc,'receipts',rows,'outstanding',to_char(due,'FM999999999999990.00'),'canSend',can_send,'count',n);
 IF p_action='status' AND p_payload IS NULL THEN RETURN result;END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'P0928_LATER_INPUT';END IF;
 IF p_action='claim' THEN
  IF NOT can_send OR n>=20 OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE issue=q.id AND state='sent_unknown') THEN RAISE EXCEPTION 'P0928_LATER_DISPATCH_HOLD';END IF;
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['amount','date','expectedCount','expectedOutstanding','method','receiptReference'] OR coalesce(p_payload->>'amount','') !~ '^[0-9]{1,8}[.][0-9]{2}$' OR coalesce(p_payload->>'receiptReference','') !~ '^[a-z0-9/_-]{3,96}$' OR p_payload->>'expectedCount' IS DISTINCT FROM n::text OR p_payload->>'expectedOutstanding' IS DISTINCT FROM to_char(due,'FM999999999999990.00') THEN RAISE EXCEPTION 'P0928_LATER_INPUT';END IF;
  a:=(p_payload->>'amount')::numeric;dt:=(p_payload->>'date')::date;meth:=p_payload->>'method';ref:=p_payload->>'receiptReference';tr:=CASE WHEN meth='cash' THEN 1 WHEN meth IN ('bank','manual_payment_20') THEN 2 ELSE NULL END;
  IF a<=0 OR a>due OR a>10000000 OR dt IS NULL OR dt IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR dt<(sc#>>'{snapshot,plan,intent,invoiceDate}')::date OR tr IS NULL OR (meth IN ('cash','bank') AND EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review WHERE (local_method=CASE WHEN meth='cash' THEN 'نقدي' ELSE 'تحويل بنكي' END AND (remote_method IS DISTINCT FROM meth OR treasury_id IS DISTINCT FROM tr)) OR (remote_method=meth AND treasury_id IS DISTINCT FROM tr))) OR (meth='manual_payment_20' AND (NOT EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review WHERE local_method='بطاقة' AND remote_method=meth AND treasury_id=tr) OR EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review WHERE local_method IN ('بطاقة','بطاقة / شبكة') AND (remote_method IS DISTINCT FROM meth OR treasury_id IS DISTINCT FROM tr)))) THEN RAISE EXCEPTION 'P0928_LATER_PAYMENT_HOLD';END IF;
  IF EXISTS(SELECT 1 FROM public.installation_collection_events WHERE request_id=q.request_id AND (lower(btrim(new_reference))=ref OR lower(btrim(old_reference))=ref)) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND lower(btrim(collection_reference))=ref) THEN RAISE EXCEPTION 'P0928_LATER_REFERENCE_REUSED';END IF;
  INSERT INTO petatoe_p0913.later_collection_receipts(issue,local_invoice,actor,receipt_reference,amount,paid_date,method,treasury_id) VALUES(q.id,f.local_invoice,p_actor,ref,a,dt,meth,tr) RETURNING * INTO l;
  RETURN jsonb_build_object('claimed',true,'id',l.id,'state',l.state,'remoteInvoice',f.remote_invoice::text,'amount',to_char(a,'FM999999999999990.00'),'date',dt,'method',meth,'treasuryId',tr::text,'reference','PETATOE-PAY-'||l.id::text);
 ELSIF p_action='finalize' THEN
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['amount','date','id','method','paymentJournal','reference','remoteInvoice','remotePayment','treasuryId'] OR coalesce(p_payload->>'remotePayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_payload->>'paymentJournal','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0928_LATER_PROOF';END IF;
  SELECT * INTO STRICT l FROM petatoe_p0913.later_collection_receipts WHERE id=(p_payload->>'id')::uuid AND issue=q.id AND actor=p_actor FOR UPDATE;
  rp:=(p_payload->>'remotePayment')::bigint;pj:=(p_payload->>'paymentJournal')::bigint;
  IF p_payload->>'remoteInvoice' IS DISTINCT FROM f.remote_invoice::text OR p_payload->>'reference' IS DISTINCT FROM 'PETATOE-PAY-'||l.id::text OR p_payload->>'amount' IS DISTINCT FROM to_char(l.amount,'FM999999999999990.00') OR p_payload->>'date' IS DISTINCT FROM l.paid_date::text OR p_payload->>'method' IS DISTINCT FROM l.method OR p_payload->>'treasuryId' IS DISTINCT FROM l.treasury_id::text THEN RAISE EXCEPTION 'P0928_LATER_PROOF';END IF;
  IF l.state='complete' THEN IF l.remote_payment IS DISTINCT FROM rp OR l.payment_journal IS DISTINCT FROM pj THEN RAISE EXCEPTION 'P0928_LATER_CONFLICT';END IF; RETURN jsonb_build_object('complete',true,'replay',true,'outstanding',to_char(due,'FM999999999999990.00'));END IF;
  IF l.amount>due OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_payment=rp OR invoice_journal=pj OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE remote_payment=rp OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=pj) THEN RAISE EXCEPTION 'P0928_LATER_CONFLICT';END IF;
  UPDATE petatoe_p0913.later_collection_receipts SET state='complete',remote_payment=rp,payment_journal=pj,verified_at=clock_timestamp() WHERE id=l.id AND state='sent_unknown';
  RETURN jsonb_build_object('complete',true,'replay',false,'outstanding',to_char(due-l.amount,'FM999999999999990.00'));
 END IF;
 RAISE EXCEPTION 'P0928_LATER_ACTION';
END $function$
$b19$ THEN RAISE EXCEPTION 'P0932F_BASELINE_19';END IF;
END $check$;
CREATE FUNCTION petatoe_p0913.completed_invoice_scope_p0932f(p_actor uuid,p_issue uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.invoice_actor_p0932c(p_actor) AND petatoe_p0913.issue_data_scope_p0932c(p_actor,p_issue) AND EXISTS(
 SELECT 1 FROM public.daftra_invoice_issue_requests q
 JOIN petatoe_p12.finalization_evidence f ON f.issue=q.id AND f.approved_actor=q.actor_id AND f.electronic_status='Valid'
 JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation AND l.kind='invoice' AND l.state='complete' AND l.remote_id=f.remote_invoice AND l.plan->>'issueRequestId'=q.id::text AND l.plan->>'snapshotSha256'=q.snapshot_sha256
 JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND NOT i.is_without_invoice AND i.status IN ('صادرة','ملغاة')
 WHERE q.id=p_issue AND q.status='complete' AND q.snapshot_sha256=encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex'))
 $f$;
CREATE FUNCTION petatoe_p0913.replacement_scope_p0932f(p_actor uuid,p_request uuid,p_visit uuid,p_cycle uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit) AND EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.id=p_cycle AND c.request_id=p_request AND p_visit=ANY(c.visit_ids) AND c.state='released' AND c.replacement_issue IS NULL AND c.replacement_local_invoice IS NULL AND petatoe_p0913.actor_visit_scope_p0932c(p_actor,p_request,c.visit_ids))
 $f$;
CREATE TABLE petatoe_p0913.shared_financial_action_audit(operation_kind text NOT NULL CHECK(operation_kind IN ('correction','legacy_return','later_collection')),operation_id uuid NOT NULL,issue_id uuid NOT NULL REFERENCES public.daftra_invoice_issue_requests(id),stage text NOT NULL CHECK(stage IN ('dispatch_claim','verified','released')),actor_id uuid NOT NULL REFERENCES public.user_profiles(id),recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(operation_kind,operation_id,stage));
ALTER TABLE petatoe_p0913.shared_financial_action_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE petatoe_p0913.shared_financial_action_audit FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION petatoe_p0913.completed_invoice_scope_p0932f(uuid,uuid),petatoe_p0913.replacement_scope_p0932f(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.authorize_controlled_live(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; v public.installation_execution_visits%ROWTYPE; b jsonb; prior_sub text; prior_claims text; day date; exp timestamptz; line jsonb; authorized_now timestamptz; plan_version integer:=1; only_service boolean:=false; stock_exp timestamptz;
BEGIN
 -- The settings row is share-locked by the existing write guard; serialize with those writes.
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) OR s.requested_mode<>'manual' OR s.revision IS DISTINCT FROM p_revision OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'CONTROLLED_MODE_HOLD'; END IF;
 IF petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit) IS NOT TRUE THEN RAISE EXCEPTION 'CONTROLLED_ACTOR_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_SCOPE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'CONTROLLED_BUSY'; END IF;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR (day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND NOT ((petatoe_p0913.expanded_dispatch_active(p_revision) AND day IS NOT NULL AND day<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day)) OR petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor))) THEN RAISE EXCEPTION 'CONTROLLED_DATE_OR_STATUS_HOLD'; END IF;
 IF petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_INVOICE_HOLD'; END IF;
 SELECT max(least(t.expires_at,t.observed_at+interval '15 minutes')) INTO exp FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.settings_revision=s.revision AND t.expires_at>clock_timestamp() AND t.observed_at>clock_timestamp()-interval '15 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb;
 IF exp IS NULL OR exp<=clock_timestamp()+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 prior_sub:=current_setting('request.jwt.claim.sub',true);prior_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_visit_ids,p_lines);
 PERFORM set_config('request.jwt.claim.sub',coalesce(prior_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(prior_claims,''),true);
 IF b->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR b->>'scopeSha256' IS NULL OR b->>'revision' IS DISTINCT FROM p_revision::text THEN RAISE EXCEPTION 'CONTROLLED_SCOPE_HOLD'; END IF;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN
  IF NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.id=petatoe_p0913.correction_open_cycle(p_request) AND petatoe_p0913.replacement_scope_p0932f(p_actor,p_request,p_visit,c.id)) THEN RAISE EXCEPTION 'P0929C_CORRECTION_CANDIDATE_HOLD';END IF;
  plan_version:=2;only_service:=false;
 ELSIF petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=3;
 ELSIF petatoe_p0913.expanded_dispatch_active(p_revision) AND day IS NOT NULL AND day<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=2;
 ELSIF petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,day) OR (petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor)) THEN
  stock_exp:=petatoe_p0913.service_only_stock_expiry(p_revision);
  IF stock_exp IS NULL THEN RAISE EXCEPTION 'P0925_SERVICE_STOCK_COVERAGE_HOLD'; END IF;
  exp:=least(exp,stock_exp);
  plan_version:=2;only_service:=true;
 ELSE
 IF (SELECT count(*) FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0)<>1 THEN RAISE EXCEPTION 'CONTROLLED_LINE_SCOPE'; END IF;
 SELECT x INTO STRICT line FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0;
 IF (line->>'executedQuantity')::numeric<>1 OR NOT EXISTS(
 SELECT 1 FROM public.installation_request_services rs JOIN public.daftra_p0906_catalog_candidates d ON d.crm_id=rs.service_type_id AND d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id=247
 JOIN public.installation_requests r ON r.id=rs.installation_request_id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.installation_team_assignment_history h ON h.installation_team_id=v.installation_team_id AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day)
 JOIN public.appointment_cars car ON car.id=h.appointment_car_id
 JOIN public.daftra_p0906_catalog_candidates src ON src.kind='source' AND src.crm_id=car.id AND src.crm_name=car.name AND src.branch_id=1 AND src.daftra_id=2
 WHERE rs.id=(line->>'requestServiceId')::uuid AND rs.installation_request_id=p_request AND rs.unit_price=300 AND r.tax_rate=15 AND r.discount_amount=0
 AND petatoe_p0913.service_contract_eligible(rs.service_type_id,247,1,345,2,3,1)
 ) THEN RAISE EXCEPTION 'CONTROLLED_CONTRACT_HOLD'; END IF;
 END IF;
 IF petatoe_p0913.invoice_queue_blocks(p_request,p_revision,plan_version=2 AND NOT only_service) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_SCOPE_HOLD'; END IF;
 authorized_now:=clock_timestamp();
 exp:=least(exp,authorized_now+interval '15 minutes');
 IF exp<=authorized_now+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
 VALUES(true,p_request,p_visit,p_actor,p_revision,b->>'scopeSha256',day,authorized_now,exp,plan_version,only_service)
 ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,plan_schema_version=excluded.plan_schema_version,service_only=excluded.service_only;
 RETURN jsonb_build_object('scopeAuthorized',true,'mode','manual','requestId',p_request,'visitId',p_visit,'expiresAt',exp,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.correction_actor_p0932c(p_actor uuid, p_issue uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT petatoe_p0913.completed_invoice_scope_p0932f(p_actor,p_issue) AND petatoe_p0913.actor_screen_p0932c(p_actor,'salesInvoices','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraCorrection','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraCorrection','add') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraCorrection','edit')
 $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.correction_bind_replacement()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE request_id=NEW.request_id AND state='released' AND replacement_issue IS NULL AND replacement_local_invoice IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN NEW;END IF;
 IF NEW.status<>'awaiting_issue' OR NEW.actor_id IS DISTINCT FROM auth.uid() OR petatoe_p0913.replacement_scope_p0932f(NEW.actor_id,NEW.request_id,NEW.anchor_visit_id,c.id) IS NOT TRUE OR NEW.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR (SELECT array_agg(x ORDER BY x) FROM unnest(NEW.visit_ids) x) IS DISTINCT FROM (SELECT array_agg(x ORDER BY x) FROM unnest(c.visit_ids) x) OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_tx_permit p WHERE p.tx=pg_current_xact_id() AND p.cycle_id=c.id AND p.actor=NEW.actor_id AND p.action='handoff') THEN RAISE EXCEPTION 'P0929C_REPLACEMENT_BIND_HOLD';END IF;
 UPDATE petatoe_p0913.correction_cycles SET replacement_issue=NEW.id WHERE id=c.id;
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='handoff';
 RETURN NEW;
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.correction_origin(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s jsonb; ids uuid[]; m jsonb; src jsonb; prev petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
 IF petatoe_p0913.correction_actor_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0932F_CORRECTION_DENIED' USING ERRCODE='42501';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0929C_BUSY';END IF;
 SELECT * INTO STRICT f FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND approved_actor=q.actor_id AND electronic_status='Valid';
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=f.operation AND kind='invoice' AND state='complete' AND remote_id=f.remote_invoice AND plan->>'issueRequestId'=q.id::text;
 s:=public.daftra_p0913_execution_port(p_actor,p_issue,'audit',p_revision);
 IF s->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR s#>>'{snapshot,fingerprint}' IS DISTINCT FROM l.fingerprint OR s#>>'{snapshot,operationId}' IS DISTINCT FROM l.id::text OR s#>>'{finalization,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0929C_ORIGIN_INTEGRITY';END IF;
 SELECT array_agg(x ORDER BY x) INTO ids FROM unnest(q.visit_ids) x;
 IF ids IS DISTINCT FROM (SELECT array_agg(visit_id ORDER BY visit_id) FROM public.daftra_invoice_issue_request_visits WHERE issue_request_id=q.id) OR ids IS DISTINCT FROM (SELECT array_agg(visit_id ORDER BY visit_id) FROM public.daftra_p0906_operation_visits WHERE operation_id=l.id) OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=q.request_id AND id=ANY(ids) AND status='مؤكدة')<>cardinality(ids) OR NOT EXISTS(SELECT 1 FROM public.sales_invoices WHERE id=f.local_invoice AND installation_request_id=q.request_id AND status='صادرة' AND NOT is_without_invoice) THEN RAISE EXCEPTION 'P0929C_ORIGIN_MEMBERSHIP';END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations WHERE issue=q.id) THEN RAISE EXCEPTION 'P0929C_LEGACY_REFUND_HOLD';END IF;
 SELECT * INTO prev FROM petatoe_p0913.correction_cycles WHERE replacement_issue=q.id AND state='released';
 IF EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.request_id=q.request_id AND c.id IS DISTINCT FROM prev.id AND c.replacement_issue IS NULL AND c.original_issue<>q.id) THEN RAISE EXCEPTION 'P0929C_OTHER_CYCLE';END IF;
 m:=petatoe_p0913.correction_receipt_manifest(q.id,s);
 src:=jsonb_build_object('request',(SELECT to_jsonb(r) FROM public.installation_requests r WHERE id=q.request_id),
 'issue',to_jsonb(q),'ledger',to_jsonb(l),'finalization',to_jsonb(f),'activeVisitIds',to_jsonb(ids),
 'ledgerAudit',(SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.revision),'[]'::jsonb) FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id),
 'issueMembership',(SELECT jsonb_agg(to_jsonb(a) ORDER BY a.visit_id) FROM public.daftra_invoice_issue_request_visits a WHERE a.issue_request_id=q.id),
 'operationMembership',(SELECT jsonb_agg(to_jsonb(a) ORDER BY a.visit_id) FROM public.daftra_p0906_operation_visits a WHERE a.operation_id=l.id),
 'visits',(SELECT coalesce(jsonb_agg(to_jsonb(v) ORDER BY v.id),'[]'::jsonb) FROM public.installation_execution_visits v WHERE v.installation_request_id=q.request_id),
 'services',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]'::jsonb) FROM public.installation_request_services x WHERE x.installation_request_id=q.request_id),
 'visitServices',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]'::jsonb) FROM public.installation_execution_visit_services x JOIN public.installation_execution_visits v ON v.id=x.visit_id WHERE v.installation_request_id=q.request_id),
 'collection',(SELECT to_jsonb(c) FROM public.installation_request_collection c WHERE c.installation_request_id=q.request_id),
 'invoice',(SELECT to_jsonb(i) FROM public.sales_invoices i WHERE i.id=f.local_invoice),
 'completionReports',(SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id),'[]'::jsonb) FROM public.installation_completion_reports c WHERE c.installation_request_id=q.request_id),
 'collectionEvents',(SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.event_id),'[]'::jsonb) FROM public.installation_collection_events e WHERE e.request_id=q.request_id),
 'receiptEvidence',(SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.event_id),'[]'::jsonb) FROM public.installation_collection_receipt_evidence e WHERE e.request_id=q.request_id),
 'paymentManifest',m,
 'stockPending',(SELECT to_jsonb(i) FROM petatoe_p0913.inventory_dispatch_pending i WHERE i.issue=q.id),
 'stockEvidence',(SELECT to_jsonb(i) FROM petatoe_p0913.inventory_finalization_evidence i WHERE i.issue=q.id),
 'warehouseActions',(SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY i.id),'[]'::jsonb) FROM petatoe_p0913.warehouse_actions i WHERE i.issue=q.id),
 'laterReceipts',(SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY i.id),'[]'::jsonb) FROM petatoe_p0913.later_collection_receipts i WHERE i.issue=q.id));
 RETURN jsonb_build_object('origin',src,'originSha256',encode(sha256(convert_to(src::text,'UTF8')),'hex'),'previousCycle',prev.id,'generation',coalesce(prev.generation,0)+1,'receipts',m,'gross',to_char((l.plan#>>'{intent,gross}')::numeric,'FM999999999999990.00'),'collected',to_char(coalesce((SELECT sum((x->>'amount')::numeric) FROM jsonb_array_elements(m) x),0),'FM999999999999990.00'));
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.correction_record_new_collection(p_request uuid, p_visit uuid, p_ids uuid[], p_actor uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE;co public.installation_request_collection%ROWTYPE;r public.installation_requests%ROWTYPE;amount numeric;method text;dt timestamptz;ref text;op text;ph text;floor bigint;ev bigint;n integer;
BEGIN
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released' AND replacement_issue IS NULL AND replacement_local_invoice IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN;END IF;
 IF petatoe_p0913.replacement_scope_p0932f(p_actor,p_request,p_visit,c.id) IS NOT TRUE OR auth.uid() IS DISTINCT FROM p_actor OR NOT(p_visit=ANY(p_ids)) OR (SELECT array_agg(x ORDER BY x) FROM unnest(c.visit_ids) x) IS DISTINCT FROM p_ids OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.request_id=p_request AND s.actor_id=p_actor AND s.plan_schema_version=2 AND NOT s.service_only AND s.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929C_HANDOFF_SCOPE';END IF;
 SELECT * INTO STRICT co FROM public.installation_request_collection WHERE installation_request_id=p_request FOR UPDATE;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request;
 amount:=co.amount_collected;method:=co.payment_method;
 IF amount<0 OR amount<>round(amount,2) OR amount>r.final_amount OR (amount>0 AND method NOT IN ('نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة')) OR (amount>0 AND method IS NULL) OR co.invoice_number IS NOT NULL OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence WHERE request_id=p_request AND event_id>c.receipt_boundary) THEN RAISE EXCEPTION 'P0929C_NEW_COLLECTION_HOLD';END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,p_actor,'handoff');
 -- Separate the draft changes from the single receipt created at final confirmation.
 UPDATE public.installation_request_collection SET amount_collected=0,collection_status='غير محصل',payment_method=NULL,collection_reference=NULL,collected_at=NULL,collected_by=NULL,updated_at=clock_timestamp() WHERE installation_request_id=p_request;
 SELECT coalesce(max(event_id),0) INTO floor FROM public.installation_collection_events WHERE request_id=p_request;
 UPDATE petatoe_p0913.correction_cycles SET receipt_boundary=floor WHERE id=c.id;
 IF amount=0 THEN RETURN;END IF;
 dt:=clock_timestamp();ref:='PETATOE-CORR-'||c.id::text;op:='p0929c:collection:'||c.id::text;
 ph:=md5(jsonb_build_object('requestId',p_request,'visitId',p_visit,'amount',amount,'paymentMethod',method,'reference',ref,'notes','correction reissue')::text);
 UPDATE public.installation_request_collection SET amount_collected=amount,collection_status=CASE WHEN amount=r.final_amount THEN 'محصل بالكامل' ELSE 'محصل جزئيًا' END,payment_method=method,collection_reference=ref,collected_at=dt,collected_by=p_actor,updated_at=dt WHERE installation_request_id=p_request;
 SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND event_id>floor AND transaction_id=pg_current_xact_id() AND old_amount=0 AND new_amount=amount AND new_method=method AND new_collected_at=dt AND new_collected_by=p_actor AND actor_id=p_actor AND new_reference=ref;
 IF n<>1 THEN RAISE EXCEPTION 'P0929C_NEW_RECEIPT_EVENT';END IF;
 INSERT INTO public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
 VALUES(p_actor,op,'collection',p_request,p_visit,ph,jsonb_build_object('ok',true,'amountCollected',amount,'collectionAt',dt,'paymentMethod',method,'visitIds',to_jsonb(p_ids),'correctionCycle',c.id));
 INSERT INTO public.installation_collection_receipt_evidence(event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,amount,payment_method,collected_at)
 VALUES(ev,p_actor,op,ph,p_request,p_visit,p_ids,amount,method,dt);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.finish_no_invoice_correction(p_cycle uuid, p_result jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; local_id uuid;
BEGIN
 IF p_cycle IS NULL THEN RETURN; END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE id=p_cycle FOR UPDATE;
 IF c.state<>'released' OR petatoe_p0913.replacement_scope_p0932f(auth.uid(),c.request_id,c.visit_ids[1],c.id) IS NOT TRUE OR petatoe_p0913.no_invoice_allowed_p0932() IS NOT TRUE OR c.replacement_issue IS NOT NULL OR c.replacement_local_invoice IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_tx_permit p WHERE p.tx=pg_current_xact_id() AND p.cycle_id=c.id AND p.actor=auth.uid() AND p.action='no_invoice')
  OR p_result->'withoutInvoice' IS DISTINCT FROM 'true'::jsonb OR p_result->'invoiceNumber' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_FINAL_PROOF'; END IF;
 local_id:=(p_result->>'invoiceId')::uuid;
 IF NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=local_id AND i.installation_request_id=c.request_id
  AND i.installation_execution_visit_id=ANY(c.visit_ids) AND i.source_type='installation' AND i.status='صادرة'
  AND i.is_without_invoice AND i.invoice_number LIKE 'NOINV-%')
  OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=ANY(c.visit_ids)
  AND (v.status IS DISTINCT FROM 'مؤكدة' OR v.confirmed_at IS NULL))
  OR EXISTS(SELECT 1 FROM public.installation_request_collection co WHERE co.installation_request_id=c.request_id
  AND nullif(btrim(co.invoice_number),'') IS NOT NULL)
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_FINAL_RESULT'; END IF;
 UPDATE petatoe_p0913.correction_cycles SET replacement_local_invoice=local_id WHERE id=c.id;
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='no_invoice';
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.later_actor_p0932c(p_actor uuid, p_issue uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT petatoe_p0913.completed_invoice_scope_p0932f(p_actor,p_issue) AND petatoe_p0913.actor_screen_p0932c(p_actor,'salesInvoices','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraIssueInvoice','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'installationExecution','edit')
 $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_no_invoice_correction(p_request uuid, p_visit uuid, p_remaining text, p_number text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; proof jsonb; r public.installation_requests%ROWTYPE;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released'
  AND replacement_issue IS NULL AND replacement_local_invoice IS NULL) THEN RETURN NULL; END IF;
 IF current_setting('transaction_isolation')<>'read committed'
  OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P09_NO_INVOICE_BUSY'; END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released'
  AND replacement_issue IS NULL AND replacement_local_invoice IS NULL FOR UPDATE;
 IF petatoe_p0913.replacement_scope_p0932f(auth.uid(),p_request,p_visit,c.id) IS NOT TRUE OR petatoe_p0913.no_invoice_allowed_p0932() IS NOT TRUE OR c.visit_ids IS DISTINCT FROM ARRAY[p_visit]
  OR p_remaining IS DISTINCT FROM 'completed' OR nullif(btrim(p_number),'') IS NOT NULL
  OR public.has_screen_permission('salesInvoices','add') IS NOT TRUE
  OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.request_id=p_request AND s.expires_at>clock_timestamp())
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_SCOPE'; END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 IF proof->>'state' IS DISTINCT FROM 'replacement_draft' OR proof->>'cycleId' IS DISTINCT FROM c.id::text
  OR proof->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb
  OR (proof->>'total')::numeric>r.final_amount OR r.final_amount IS NULL
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_PROOF'; END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,auth.uid(),'no_invoice');
 RETURN c.id;
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.release_correction(p_actor uuid, p_issue uuid, p_revision bigint, p_cycle uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE;q public.daftra_invoice_issue_requests%ROWTYPE;o jsonb;old_sub text;old_claims text;n integer;floor bigint;
BEGIN
 IF petatoe_p0913.correction_actor_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0932F_CORRECTION_DENIED' USING ERRCODE='42501';END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE id=p_cycle AND original_issue=p_issue FOR UPDATE;
 IF c.state='released' THEN RETURN jsonb_build_object('released',true,'replay',true,'cycleId',c.id,'requestId',c.request_id,'unlockAllowed',true,'dispatchAllowed',false);END IF;
 IF c.state<>'financial_verified' OR c.remote_refund IS NULL OR c.refund_journal IS NULL OR (SELECT count(*) FROM petatoe_p0913.correction_receipts WHERE cycle_id=c.id AND reverse_payment IS NOT NULL AND reverse_journal IS NOT NULL)<>c.receipt_count OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.controlled_mode_active(p_revision) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929C_RELEASE_HOLD';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND request_id=c.request_id AND status='complete';
 IF date_trunc('month',(q.snapshot->>'executionDate')::date::timestamp) IS DISTINCT FROM date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh') THEN RAISE EXCEPTION 'P0929C_RELEASE_DATE_HOLD';END IF;
 o:=petatoe_p0913.correction_origin(p_actor,p_issue,p_revision);
 IF o->>'originSha256' IS DISTINCT FROM c.origin_sha256 OR o#>'{origin,stockPending}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,stockEvidence}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,warehouseActions}' IS DISTINCT FROM '[]'::jsonb OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.installation_request_id=c.request_id AND NOT(v.id=ANY(c.visit_ids))) OR (SELECT count(*) FROM public.installation_request_collection WHERE installation_request_id=c.request_id)<>1 THEN RAISE EXCEPTION 'P0929C_RELEASE_SCOPE';END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,p_actor,'release');
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 UPDATE public.sales_invoices SET status='ملغاة' WHERE id=c.original_invoice AND status='صادرة';GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'P0929C_ORIGINAL_INVOICE_HOLD';END IF;
 PERFORM public.cancel_installation_execution_visit_confirmation_group(c.request_id,c.visit_ids,'PETATOE-RET-'||c.id::text||' | '||c.reason);
 IF (SELECT count(*) FROM public.installation_execution_visits v WHERE v.installation_request_id=c.request_id AND v.id=ANY(c.visit_ids) AND v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.confirmed_at IS NULL)<>cardinality(c.visit_ids) THEN RAISE EXCEPTION 'P0929C_VISIT_REOPEN_HOLD';END IF;
 UPDATE public.installation_request_collection SET amount_collected=0,collection_status='غير محصل',payment_method=NULL,collection_reference=NULL,collection_notes=NULL,collected_at=NULL,collected_by=NULL,invoice_number=NULL,appointment_status='بانتظار التأكيد',updated_at=clock_timestamp() WHERE installation_request_id=c.request_id;
 GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'P0929C_COLLECTION_RESET_HOLD';END IF;
 SELECT coalesce(max(event_id),0) INTO floor FROM public.installation_collection_events WHERE request_id=c.request_id;
 DELETE FROM public.daftra_invoice_issue_request_visits WHERE issue_request_id=c.original_issue AND visit_id=ANY(c.visit_ids);GET DIAGNOSTICS n=ROW_COUNT;IF n<>cardinality(c.visit_ids) THEN RAISE EXCEPTION 'P0929C_QUEUE_MEMBERSHIP_HOLD';END IF;
 DELETE FROM public.daftra_p0906_operation_visits WHERE operation_id=c.original_operation AND visit_id=ANY(c.visit_ids);GET DIAGNOSTICS n=ROW_COUNT;IF n<>cardinality(c.visit_ids) THEN RAISE EXCEPTION 'P0929C_LEDGER_MEMBERSHIP_HOLD';END IF;
 UPDATE petatoe_p0913.correction_cycles SET state='released',release_at=clock_timestamp(),receipt_boundary=floor WHERE id=c.id;
 INSERT INTO petatoe_p0913.shared_financial_action_audit(operation_kind,operation_id,issue_id,stage,actor_id) VALUES('correction',c.id,p_issue,'released',p_actor);
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='release';
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 RETURN jsonb_build_object('released',true,'replay',false,'cycleId',c.id,'requestId',c.request_id,'unlockAllowed',true,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.return_actor_p0932c(p_actor uuid, p_issue uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT petatoe_p0913.completed_invoice_scope_p0932f(p_actor,p_issue) AND petatoe_p0913.actor_screen_p0932c(p_actor,'salesInvoices','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraFullReturn','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraFullReturn','add')
 $function$;
CREATE OR REPLACE FUNCTION public.cancel_installation_execution_visit_confirmation_group(p_request_id uuid, p_visit_ids uuid[], p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.installation_requests%rowtype;
  v_group_visit_ids uuid[];
  v_confirmed_visit_ids uuid[];
  v_min_visit_no integer;
begin
  if public.current_user_role() is distinct from 'super_admin'::public.app_role AND NOT EXISTS(
 SELECT 1 FROM petatoe_p0913.correction_cycles c JOIN petatoe_p0913.correction_tx_permit p ON p.cycle_id=c.id
 WHERE c.request_id=p_request_id AND c.state='financial_verified' AND p.tx=pg_current_xact_id() AND p.actor=auth.uid() AND p.action='release'
 AND petatoe_p0913.correction_actor_p0932c(auth.uid(),c.original_issue) AND (SELECT array_agg(x ORDER BY x) FROM unnest(c.visit_ids) x)=(SELECT array_agg(x ORDER BY x) FROM unnest(p_visit_ids) x)) then
    raise exception 'إلغاء الكمية المنفذة متاح لمدير النظام فقط';
  end if;
  if p_request_id is null or coalesce(array_length(p_visit_ids,1),0)=0 then
    raise exception 'بيانات زيارة التنفيذ غير مكتملة';
  end if;

  select * into r from public.installation_requests where id=p_request_id for update;
  if not found then raise exception 'طلب التركيب غير موجود'; end if;

  -- Expand every supplied visit anchor to its canonical same-day/same-team execution group.
  select coalesce(array_agg(distinct g.id),array[]::uuid[])
    into v_group_visit_ids
  from unnest(p_visit_ids) as p(id)
  cross join lateral unnest(public.get_installation_execution_group_visit_ids(p_request_id,p.id)) as g(id);

  if coalesce(array_length(v_group_visit_ids,1),0)=0 then
    v_group_visit_ids:=p_visit_ids;
  end if;

  -- Cancel every confirmed visit in that logical execution group as one unit.
  select array_agg(v.id order by v.visit_no), min(v.visit_no)
    into v_confirmed_visit_ids, v_min_visit_no
  from public.installation_execution_visits v
  where v.installation_request_id=p_request_id
    and v.id=any(v_group_visit_ids)
    and v.status='مؤكدة';

  if coalesce(array_length(v_confirmed_visit_ids,1),0)=0 then
    raise exception 'لا توجد زيارة بكمية منفذة مؤكدة قابلة للإلغاء';
  end if;

  if exists(
    select 1 from public.sales_invoices si
    where si.status<>'ملغاة'
      and (
        si.installation_execution_visit_id=any(v_confirmed_visit_ids)
        or (si.installation_request_id=p_request_id and si.installation_execution_visit_id is null)
      )
  ) then
    raise exception 'لا يمكن إلغاء الكمية المنفذة بعد إصدار فاتورة لها';
  end if;

  -- Preserve the real multi-visit safety rule, but exclude siblings in the SAME canonical
  -- execution group. Their stage timestamps are intentionally mirrored by the grouped workflow.
  if exists(
    select 1
    from public.installation_execution_visits later
    where later.installation_request_id=p_request_id
      and not (later.id=any(v_group_visit_ids))
      and later.visit_no > v_min_visit_no
      and (
        later.on_route_at is not null or later.map_opened_at is not null or later.arrived_at is not null
        or later.started_at is not null or later.completed_at is not null
        or later.status in ('قيد التنفيذ','مؤكدة')
      )
  ) then
    raise exception 'لا يمكن إلغاء هذه الكمية بعد بدء أو تأكيد زيارة تنفيذ لاحقة مستقلة';
  end if;

  insert into public.installation_execution_quantity_audit(
    installation_request_id,visit_id,request_service_id,scheduled_quantity,confirmed_quantity,remaining_quantity,action,notes,created_by
  )
  select p_request_id,vs.visit_id,vs.request_service_id,coalesce(vs.scheduled_quantity,0),0,
         greatest(coalesce(rs.quantity,0)-coalesce((
           select sum(coalesce(other.executed_quantity,0))
           from public.installation_execution_visit_services other
           join public.installation_execution_visits ov on ov.id=other.visit_id
           where ov.installation_request_id=p_request_id
             and ov.status='مؤكدة'
             and not(other.visit_id=any(v_confirmed_visit_ids))
             and other.request_service_id=vs.request_service_id
         ),0),0),
         'confirmation_cancelled',nullif(trim(coalesce(p_reason,'')),''),auth.uid()
  from public.installation_execution_visit_services vs
  join public.installation_request_services rs on rs.id=vs.request_service_id
  where vs.visit_id=any(v_confirmed_visit_ids);

  update public.installation_execution_visit_services
  set executed_quantity=0,updated_at=now()
  where visit_id=any(v_confirmed_visit_ids);

  update public.installation_execution_visits
  set status='بانتظار التأكيد',
      confirmation_cancelled_at=now(),
      confirmation_cancelled_by=auth.uid(),
      confirmation_cancel_reason=nullif(trim(coalesce(p_reason,'')),''),
      confirmed_at=null,
      confirmed_by=null,
      confirmation_notes=null,
      selected_for_execution_at=null,
      selected_for_execution_by=null,
      updated_at=now()
  where installation_request_id=p_request_id and id=any(v_confirmed_visit_ids);

  update public.installation_requests
  set status='مكتمل',updated_at=now()
  where id=p_request_id;
end;
$function$;
CREATE OR REPLACE FUNCTION public.daftra_p0913_execution_port(p_actor uuid, p_issue uuid, p_action text, p_revision bigint, p_operation uuid DEFAULT NULL::uuid, p_fingerprint text DEFAULT NULL::text, p_ticket uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; a boolean;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT (petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) OR (p_action IN ('status','audit') AND (petatoe_p0913.correction_actor_p0932c(p_actor,p_issue) OR petatoe_p0913.return_actor_p0932c(p_actor,p_issue) OR petatoe_p0913.later_actor_p0932c(p_actor,p_issue)))) THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT a FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor AND NOT (q.status='complete' AND p_action IN ('status','audit') AND (petatoe_p0913.correction_actor_p0932c(p_actor,p_issue) OR petatoe_p0913.return_actor_p0932c(p_actor,p_issue) OR petatoe_p0913.later_actor_p0932c(p_actor,p_issue))) THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action='status' THEN RETURN jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision),'ledger',CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END); END IF;
 IF p_action='audit' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_AUDIT_INPUT'; END IF;
  e:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text OR e#>>'{plan,snapshotSha256}' IS DISTINCT FROM q.snapshot_sha256 OR e->>'ledgerState' NOT IN ('remote_verified','complete') OR e->>'remoteId' IS NULL THEN
   RETURN jsonb_build_object('reason','REMOTE_ID_NOT_VERIFIED','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'dispatchAllowed',false);
  END IF;
  RETURN jsonb_build_object('reason','AUDIT_SCOPE_READY','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'snapshot',e,'dispatchAllowed',false,
   'finalization',(SELECT jsonb_build_object('remoteInvoice',f.remote_invoice,'remotePayment',f.remote_payment,'invoiceJournal',f.invoice_journal,'paymentJournal',f.payment_journal,'electronicStatus',f.electronic_status)||CASE WHEN f.executed_by='p0928_collection_v4' THEN jsonb_build_object('collection',(SELECT jsonb_build_object('gross',c.gross,'collected',c.collected,'outstanding',c.outstanding,'paymentCount',c.payment_count,'payments',(SELECT coalesce(jsonb_agg(p.proof ORDER BY p.event_id),'[]'::jsonb) FROM petatoe_p0913.collection_payment_evidence p WHERE p.issue=f.issue)) FROM petatoe_p0913.collection_finalization c WHERE c.issue=f.issue)) ELSE '{}'::jsonb END
    FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id AND f.operation=(e->>'operationId')::uuid AND f.remote_invoice=(e->>'remoteId')::bigint AND f.approved_actor=q.actor_id));
 END IF;
 IF p_action='preview' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_PREVIEW_INPUT'; END IF;
  RETURN petatoe_p0913.preview_paid_service(q.id,p_actor,p_revision)||jsonb_build_object('controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision));
 END IF;
 IF NOT ((s.requested_mode='live' AND a) OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF p_action='reserve' THEN RETURN petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 ELSIF p_action='claim' THEN RETURN petatoe_p0913.claim_reserved(p_issue,p_actor,p_operation,p_fingerprint,p_revision);
 ELSIF p_action='consume' THEN RETURN petatoe_p0913.consume_ticket(p_issue,p_operation,p_actor,p_ticket,p_fingerprint,p_revision);
 END IF;
 RAISE EXCEPTION 'P0913_ACTION';
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0914_return_rows(p_invoice_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); s public.daftra_integration_settings%ROWTYPE; x record; l jsonb; result jsonb:='[]'; stock_state text;
BEGIN
 IF uid IS NULL OR NOT (petatoe_p0913.actor_screen_p0932c(uid,'daftraCorrection','view') OR petatoe_p0913.actor_screen_p0932c(uid,'daftraFullReturn','view'))
 OR public.has_screen_permission('salesInvoices','edit') IS NOT TRUE
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE
 OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_RETURN_DENIED' USING ERRCODE='42501';END IF;
 IF coalesce(cardinality(p_invoice_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_invoice_ids,NULL::uuid) IS NOT NULL THEN RAISE EXCEPTION 'P0914_RETURN_INPUT' USING ERRCODE='22023';END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 FOR x IN
  SELECT q.id,q.request_id,q.visit_ids,q.snapshot,q.snapshot_sha256,i.id local_id,i.invoice_number,i.request_number local_number,e.operation,e.remote_invoice
  FROM petatoe_p12.finalization_evidence e
  JOIN public.daftra_invoice_issue_requests q ON q.id=e.issue AND q.status='complete'
  JOIN public.sales_invoices i ON i.id=e.local_invoice AND i.installation_request_id=q.request_id
  JOIN public.installation_requests r ON r.id=q.request_id
  WHERE e.local_invoice=ANY(p_invoice_ids) AND e.approved_actor=q.actor_id AND e.electronic_status='Valid' AND (petatoe_p0913.correction_actor_p0932c(uid,q.id) OR petatoe_p0913.return_actor_p0932c(uid,q.id))
  AND i.source_type='installation' AND i.status='صادرة' AND i.is_without_invoice IS FALSE
  AND i.invoice_number IS NOT NULL AND btrim(i.invoice_number)<>''
  AND public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) IS TRUE
  AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released')
  ORDER BY i.id
 LOOP
  IF x.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(x.snapshot::text,'UTF8')),'hex') THEN CONTINUE;END IF;
  l:=public.daftra_p09_internal_invoice_plan(x.visit_ids);
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete'
  OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM x.id::text OR l->>'operationId' IS DISTINCT FROM x.operation::text
  OR l->>'remoteId' IS DISTINCT FROM x.remote_invoice::text THEN CONTINUE;END IF;
  stock_state:=CASE
   WHEN EXISTS(SELECT 1 FROM jsonb_array_elements(l#>'{plan,intent,lines}') z WHERE z->'stock' IS DISTINCT FROM 'false'::jsonb AND NOT(l#>>'{plan,schemaVersion}'='1' AND z->>'productId'='247' AND z->>'quantity'='1' AND NOT(z?'stock')))
   OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_dispatch_pending WHERE issue=x.id)
   OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=x.id)
   OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=x.id)
   THEN 'review_required' ELSE 'nonstock' END;
  result:=result||jsonb_build_array(jsonb_build_object('localInvoiceId',x.local_id,'localRequestNumber',x.local_number,'issueId',x.id,'canExecute',true,'requestNumber',x.snapshot->'requestNumber','customerName',x.snapshot->'customerName','executionDate',x.snapshot->'executionDate','visitCount',x.snapshot->'visitCount','net',x.snapshot->'net','gross',x.snapshot->'gross','lines',x.snapshot->'lines','status','complete','executionState','complete','verifiedNumber',x.invoice_number,'stockReturnState',stock_state));
 END LOOP;
 RETURN jsonb_build_object('code','P0914_RETURN_ROWS','revision',s.revision,'completed',result,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0914_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; item jsonb; q public.daftra_invoice_issue_requests%ROWTYPE; rows_out jsonb:='[]'; completed jsonb:='[]'; l jsonb; n text;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active)
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_DENIED' USING ERRCODE='42501'; END IF;
 b:=public.daftra_p09_workspace_r2();
 IF b->>'code' IS DISTINCT FROM 'P090607_INVOICE_WORKSPACE' OR b->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'P0914_WORKSPACE_HOLD'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(b->'queue') LOOP
  -- Only the original actor may invoke general execution review.
  SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='awaiting_issue' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) AND request_id::text=item->>'requestId' AND anchor_visit_id::text=item->>'visitId' AND snapshot_sha256=encode(sha256(convert_to(snapshot::text,'UTF8')),'hex');
  IF FOUND AND petatoe_p0913.invoice_issue_p0932c(auth.uid(),q.id) THEN item:=item||jsonb_build_object('issueId',q.id,'controlledLive',petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,(b->>'revision')::bigint)); END IF;
  rows_out:=rows_out||jsonb_build_array(item);
 END LOOP;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE status='complete' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND (i.status='صادرة' OR (i.status='ملغاة' AND l->>'historical'='true')) AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'canExecute',(petatoe_p0913.invoice_issue_p0932c(auth.uid(),q.id) OR (petatoe_p0913.correction_actor_p0932c(auth.uid(),q.id) OR petatoe_p0913.return_actor_p0932c(auth.uid(),q.id) OR petatoe_p0913.later_actor_p0932c(auth.uid(),q.id))),'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState',CASE WHEN l->>'historical'='true' THEN 'reversed' ELSE 'complete' END,'verifiedNumber',n,'refundId',l->>'refund'));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0922_progress_read(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; p petatoe_p0913.issue_progress%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL OR NOT (petatoe_p0913.invoice_issue_p0932c(auth.uid(),p_issue) OR (petatoe_p0913.correction_actor_p0932c(auth.uid(),p_issue) OR petatoe_p0913.return_actor_p0932c(auth.uid(),p_issue) OR petatoe_p0913.later_actor_p0932c(auth.uid(),p_issue))) THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT FOUND THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO p FROM petatoe_p0913.issue_progress WHERE issue_id=q.id ORDER BY started_at DESC,run_id DESC LIMIT 1;
 RETURN jsonb_build_object('code','P0922_PROGRESS','issueId',q.id,'queueState',q.status,'stage',CASE WHEN q.status='complete' THEN 7 ELSE coalesce(p.stage,0) END,'state',CASE WHEN q.status='complete' THEN 'complete' ELSE coalesce(p.state,'idle') END,'reason',CASE WHEN q.status='complete' THEN NULL ELSE p.reason END,'action',p.action,'updatedAt',p.updated_at,'fresh',coalesce(p.updated_at>statement_timestamp()-interval '180 seconds',false));
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0929_correction_dispatch_port(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE st jsonb; c petatoe_p0913.correction_cycles%ROWTYPE; body jsonb; sha text; o jsonb;
BEGIN
 -- Existing port supplies the same actor/revision/request-lock policy as C.
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'P0929D_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('status','claim') OR (p_action='status' AND p_payload IS NOT NULL)
 THEN RAISE EXCEPTION 'P0929D_INPUT'; END IF;
 st:=public.daftra_p0929_correction_port(p_actor,p_issue,p_revision,'status',null);
 IF st->>'state'='none' THEN
  IF p_action='claim' THEN RAISE EXCEPTION 'P0929D_NO_CYCLE'; END IF;
  RETURN jsonb_build_object('state','none','claimed',false,'dispatchAllowed',false,'retryAllowed',false,'unlockAllowed',false);
 END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE original_issue=p_issue FOR UPDATE;
 body:=petatoe_p0913.correction_dispatch_body(c);
 sha:=encode(sha256(convert_to(body::text,'UTF8')),'hex');
 IF c.dispatch_claimed_at IS NOT NULL AND
 (c.dispatch_body IS DISTINCT FROM body OR c.dispatch_sha256 IS DISTINCT FROM sha)
 THEN RAISE EXCEPTION 'P0929D_DISPATCH_INTEGRITY'; END IF;
 IF p_action='claim' THEN
  IF c.dispatch_claimed_at IS NOT NULL THEN RAISE EXCEPTION 'P0929D_ALREADY_CLAIMED'; END IF;
  IF c.state<>'reserved' OR c.issue_date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
   OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.controlled_mode_active(p_revision)
   OR NOT petatoe_p0913.controlled_coverage_fresh()
   OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue')
   OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp())
  THEN RAISE EXCEPTION 'P0929D_CLAIM_HOLD'; END IF;
  IF p_payload IS DISTINCT FROM jsonb_build_object('cycleId',c.id,'originSha256',c.origin_sha256,'body',body)
  THEN RAISE EXCEPTION 'P0929D_BODY_MISMATCH'; END IF;
  o:=petatoe_p0913.correction_origin(p_actor,p_issue,p_revision);
  IF o->>'originSha256' IS DISTINCT FROM c.origin_sha256 THEN RAISE EXCEPTION 'P0929D_ORIGIN_CHANGED'; END IF;
  UPDATE petatoe_p0913.correction_cycles SET dispatch_body=body,dispatch_sha256=sha,dispatch_claimed_at=clock_timestamp()
  WHERE id=c.id AND dispatch_claimed_at IS NULL RETURNING * INTO STRICT c;
  INSERT INTO petatoe_p0913.shared_financial_action_audit(operation_kind,operation_id,issue_id,stage,actor_id) VALUES('correction',c.id,p_issue,'dispatch_claim',p_actor);
 END IF;
 RETURN jsonb_build_object('state',CASE WHEN c.state='reserved' AND c.dispatch_claimed_at IS NOT NULL THEN 'sent_unknown' ELSE c.state END,
 'claimed',p_action='claim','claimRecorded',c.dispatch_claimed_at IS NOT NULL,'cycleId',c.id,
 'originSha256',c.origin_sha256,'reference','PETATOE-RET-'||c.id::text,'date',c.issue_date,
 'body',body,'bodySha256',sha,'reversalPlan',c.reversal_plan,
 'originalPlan',c.origin#>'{ledger,plan}','claimedAt',c.dispatch_claimed_at,
 'refund',c.remote_refund::text,'refundJournal',c.refund_journal::text,'replacementIssue',c.replacement_issue,
 'dispatchAllowed',false,'retryAllowed',false,'unlockAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0929_correction_port(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; o jsonb; x jsonb; m jsonb; plan jsonb; rr bigint; rj bigint; pay bigint; pj bigint; rc petatoe_p0913.correction_receipts%ROWTYPE;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.correction_actor_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0929C_DENIED' USING ERRCODE='42501';END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0929C_REVISION';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0929C_BUSY';END IF;
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE original_issue=q.id FOR UPDATE;
 IF p_action='status' AND p_payload IS NULL THEN
  IF c.id IS NULL THEN RETURN jsonb_build_object('state','none','origin',petatoe_p0913.correction_origin(p_actor,q.id,p_revision),'dispatchAllowed',false,'unlockAllowed',false);END IF;
  IF c.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(c.origin::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0929C_ARCHIVE_INTEGRITY';END IF;
  RETURN jsonb_build_object('state',c.state,'cycleId',c.id,'generation',c.generation,'reference','PETATOE-RET-'||c.id::text,'originSha256',c.origin_sha256,'gross',to_char(c.gross,'FM999999999999990.00'),'collected',to_char(c.collected,'FM999999999999990.00'),'receiptCount',c.receipt_count,'refund',c.remote_refund::text,'refundJournal',c.refund_journal::text,'replacementIssue',c.replacement_issue,'dispatchAllowed',false,'unlockAllowed',false);
 END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'P0929C_INPUT';END IF;
 IF p_action='reserve' THEN
  IF c.id IS NOT NULL OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.controlled_mode_active(p_revision) OR NOT petatoe_p0913.controlled_coverage_fresh() OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929C_RESERVE_HOLD';END IF;
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['date','originSha256','plan','reason'] OR p_payload->>'date' IS DISTINCT FROM ((clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date)::text OR length(btrim(coalesce(p_payload->>'reason',''))) NOT BETWEEN 3 AND 300 THEN RAISE EXCEPTION 'P0929C_INPUT';END IF;
  o:=petatoe_p0913.correction_origin(p_actor,q.id,p_revision);m:=o->'receipts';plan:=p_payload->'plan';
  IF date_trunc('month',(q.snapshot->>'executionDate')::date::timestamp) IS DISTINCT FROM date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh') OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.installation_request_id=q.request_id AND NOT(v.id=ANY(q.visit_ids))) THEN RAISE EXCEPTION 'P0929C_CORRECTION_SCOPE_NOT_READY';END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(o#>'{origin,ledger,plan,intent,lines}') line_row WHERE line_row->'stock' IS DISTINCT FROM 'false'::jsonb AND NOT (o#>>'{origin,ledger,plan,schemaVersion}'='1' AND line_row->>'productId'='247' AND line_row->>'quantity'='1' AND NOT(line_row ? 'stock'))) OR o#>'{origin,stockPending}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,stockEvidence}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,warehouseActions}' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'P0929C_STOCK_REVERSAL_NOT_READY';END IF;
  IF p_payload->>'originSha256' IS DISTINCT FROM o->>'originSha256' OR plan->>'contract' IS DISTINCT FROM 'FULL_RECEIPT_REVERSAL_V1' OR plan->>'remoteInvoice' IS DISTINCT FROM o#>>'{origin,finalization,remote_invoice}' OR plan->>'originalInvoiceJournal' IS DISTINCT FROM o#>>'{origin,finalization,invoice_journal}' OR plan->>'clientId' IS DISTINCT FROM o#>>'{origin,ledger,plan,intent,clientId}' OR plan->>'gross' IS DISTINCT FROM o->>'gross' OR plan->>'reversedTotal' IS DISTINCT FROM o->>'collected' OR (plan->>'uncollected')::numeric IS DISTINCT FROM (o->>'gross')::numeric-(o->>'collected')::numeric OR jsonb_typeof(plan->'payments') IS DISTINCT FROM 'array' OR jsonb_array_length(plan->'payments')<>jsonb_array_length(m) OR EXISTS(SELECT 1 FROM jsonb_array_elements(m) z WHERE (SELECT count(*) FROM jsonb_array_elements(plan->'payments') y WHERE (y-ARRAY['clientAccount','treasuryAccount'])=z AND coalesce(y->>'clientAccount','') ~ '^[1-9][0-9]{0,14}$' AND coalesce(y->>'treasuryAccount','') ~ '^[1-9][0-9]{0,14}$' AND y->>'clientAccount'<>y->>'treasuryAccount')<>1) THEN RAISE EXCEPTION 'P0929C_PLAN_MISMATCH';END IF;
  INSERT INTO petatoe_p0913.correction_cycles(original_issue,request_id,original_operation,original_invoice,original_remote,original_journal,original_fingerprint,previous_cycle,generation,visit_ids,origin,origin_sha256,gross,collected,receipt_count,reversal_plan,reason,actor,issue_date)
  VALUES(q.id,q.request_id,(o#>>'{origin,ledger,id}')::uuid,(o#>>'{origin,finalization,local_invoice}')::uuid,(o#>>'{origin,finalization,remote_invoice}')::bigint,(o#>>'{origin,finalization,invoice_journal}')::bigint,o#>>'{origin,ledger,fingerprint}',(o->>'previousCycle')::uuid,(o->>'generation')::int,q.visit_ids,o->'origin',o->>'originSha256',(o->>'gross')::numeric,(o->>'collected')::numeric,jsonb_array_length(m),plan,btrim(p_payload->>'reason'),p_actor,(p_payload->>'date')::date) RETURNING * INTO c;
  INSERT INTO petatoe_p0913.correction_receipts(cycle_id,original_payment,original_journal,amount,method,treasury_id,original_date,original_reference)
  SELECT c.id,(z->>'remotePayment')::bigint,(z->>'paymentJournal')::bigint,(z->>'amount')::numeric,z->>'method',(z->>'treasuryId')::bigint,(z->>'date')::date,z->>'reference' FROM jsonb_array_elements(m) z;
  RETURN jsonb_build_object('reserved',true,'cycleId',c.id,'reference','PETATOE-RET-'||c.id::text,'originSha256',c.origin_sha256,'dispatchAllowed',false,'unlockAllowed',false);
 ELSIF p_action='verify_financial' THEN
  IF c.id IS NULL OR c.state NOT IN ('reserved','financial_verified') OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['cycleId','payments','reference','refund','refundJournal','reversedTotal'] OR p_payload->>'cycleId' IS DISTINCT FROM c.id::text OR p_payload->>'reference' IS DISTINCT FROM 'PETATOE-RET-'||c.id::text OR p_payload->>'reversedTotal' IS DISTINCT FROM to_char(c.collected,'FM999999999999990.00') OR coalesce(p_payload->>'refund','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_payload->>'refundJournal','') !~ '^[1-9][0-9]{0,14}$' OR jsonb_typeof(p_payload->'payments') IS DISTINCT FROM 'array' OR jsonb_array_length(p_payload->'payments')<>c.receipt_count THEN RAISE EXCEPTION 'P0929C_PROOF_HOLD';END IF;
  rr:=(p_payload->>'refund')::bigint;rj:=(p_payload->>'refundJournal')::bigint;
  IF c.state='reserved' THEN
   o:=petatoe_p0913.correction_origin(p_actor,q.id,p_revision);
   IF o->>'originSha256' IS DISTINCT FROM c.origin_sha256 THEN RAISE EXCEPTION 'P0929C_ORIGIN_CHANGED';END IF;
  ELSIF c.remote_refund IS DISTINCT FROM rr OR c.refund_journal IS DISTINCT FROM rj THEN RAISE EXCEPTION 'P0929C_PROOF_CONFLICT';END IF;
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_invoice=rr OR invoice_journal=rj OR payment_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE payment_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE payment_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations WHERE remote_refund=rr OR refund_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_receipts WHERE original_journal=rj OR reverse_journal=rj) THEN RAISE EXCEPTION 'P0929C_PROOF_CONFLICT';END IF;
  FOR x IN SELECT value FROM jsonb_array_elements(p_payload->'payments') LOOP
   IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(x) k) IS DISTINCT FROM ARRAY['amount','date','method','originalJournal','originalPayment','reference','reverseJournal','reversePayment','treasuryId'] OR coalesce(x->>'originalPayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(x->>'reversePayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(x->>'reverseJournal','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0929C_PAYMENT_PROOF';END IF;
   SELECT * INTO STRICT rc FROM petatoe_p0913.correction_receipts WHERE cycle_id=c.id AND original_payment=(x->>'originalPayment')::bigint FOR UPDATE;
   pay:=(x->>'reversePayment')::bigint;pj:=(x->>'reverseJournal')::bigint;
   IF x->>'originalJournal' IS DISTINCT FROM rc.original_journal::text OR x->>'amount' IS DISTINCT FROM to_char(rc.amount,'FM999999999999990.00') OR x->>'method' IS DISTINCT FROM rc.method OR x->>'treasuryId' IS DISTINCT FROM rc.treasury_id::text OR x->>'date' IS DISTINCT FROM c.issue_date::text OR x->>'reference' IS DISTINCT FROM 'PETATOE-REV-'||c.id::text||'-'||rc.original_payment::text OR pj=rj OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_payment=pay OR invoice_journal=pj OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE remote_payment=pay OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE remote_payment=pay OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations WHERE refund_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE original_journal=pj OR refund_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_receipts WHERE original_payment=pay OR original_journal=pj) THEN RAISE EXCEPTION 'P0929C_PAYMENT_PROOF';END IF;
   IF rc.reverse_payment IS NOT NULL THEN
    IF rc.reverse_payment IS DISTINCT FROM pay OR rc.reverse_journal IS DISTINCT FROM pj OR rc.reverse_reference IS DISTINCT FROM x->>'reference' THEN RAISE EXCEPTION 'P0929C_PAYMENT_CONFLICT';END IF;
   ELSE
    UPDATE petatoe_p0913.correction_receipts SET reverse_payment=pay,reverse_journal=pj,reverse_reference=x->>'reference',reversed_at=clock_timestamp() WHERE original_payment=rc.original_payment;
   END IF;
  END LOOP;
  IF (SELECT count(DISTINCT z->>'originalPayment') FROM jsonb_array_elements(p_payload->'payments') z)<>c.receipt_count OR (SELECT count(*) FROM petatoe_p0913.correction_receipts WHERE cycle_id=c.id AND reverse_payment IS NOT NULL)<>c.receipt_count THEN RAISE EXCEPTION 'P0929C_PAYMENT_INCOMPLETE';END IF;
  UPDATE petatoe_p0913.correction_cycles SET state='financial_verified',remote_refund=rr,refund_journal=rj,financial_verified_at=coalesce(financial_verified_at,clock_timestamp()) WHERE id=c.id;
  IF c.state='reserved' THEN INSERT INTO petatoe_p0913.shared_financial_action_audit(operation_kind,operation_id,issue_id,stage,actor_id) VALUES('correction',c.id,q.id,'verified',p_actor);END IF;
  RETURN jsonb_build_object('financialVerified',true,'replay',c.state='financial_verified','cycleId',c.id,'dispatchAllowed',false,'unlockAllowed',false);
 ELSIF p_action='release' THEN
  IF c.id IS NULL OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['cycleId'] OR p_payload->>'cycleId' IS DISTINCT FROM c.id::text THEN RAISE EXCEPTION 'P0929C_RELEASE_INPUT';END IF;
  RETURN petatoe_p0913.release_correction(p_actor,q.id,p_revision,c.id);
 END IF;
 RAISE EXCEPTION 'P0929C_ACTION';
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0929_refund_port(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE;q public.daftra_invoice_issue_requests%ROWTYPE;f petatoe_p12.finalization_evidence%ROWTYPE;r petatoe_p0913.refund_operations%ROWTYPE;sc jsonb; i jsonb; gross numeric; paid numeric; active boolean; exists_row boolean; rid bigint; jid bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT (petatoe_p0913.return_actor_p0932c(p_actor,p_issue) OR (p_action='status' AND p_payload IS NULL AND petatoe_p0913.correction_actor_p0932c(p_actor,p_issue))) THEN RAISE EXCEPTION 'P0929_DENIED' USING ERRCODE='42501';END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0929_REVISION';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0929_BUSY';END IF;
 SELECT * INTO STRICT f FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND approved_actor=q.actor_id;
 sc:=public.daftra_p0913_execution_port(p_actor,p_issue,'audit',p_revision);
 IF sc->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR sc#>>'{snapshot,ledgerState}' IS DISTINCT FROM 'complete' OR sc#>>'{snapshot,remoteId}' IS DISTINCT FROM f.remote_invoice::text OR sc#>>'{finalization,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text OR NOT EXISTS(SELECT 1 FROM public.sales_invoices v WHERE v.id=f.local_invoice AND v.installation_request_id=q.request_id AND v.status='صادرة' AND NOT v.is_without_invoice) THEN RAISE EXCEPTION 'P0929_SCOPE_HOLD';END IF;
 i:=sc#>'{snapshot,plan,intent}';gross:=(i->>'gross')::numeric;
 SELECT coalesce(sum((x->>'amount')::numeric),0) INTO paid FROM jsonb_array_elements(sc#>'{snapshot,plan,paymentEvents}') x;
 active:=petatoe_p0913.expanded_dispatch_active(p_revision) AND petatoe_p0913.controlled_mode_active(p_revision);
 SELECT * INTO r FROM petatoe_p0913.refund_operations WHERE issue=q.id FOR UPDATE;exists_row:=FOUND;
 IF p_action='status' AND p_payload IS NULL THEN
 IF active AND NOT exists_row AND NOT petatoe_p0913.controlled_coverage_fresh() THEN PERFORM petatoe_p0913.evidence_tick(true);END IF;
 RETURN jsonb_build_object('scope',sc,'active',active,'coverageFresh',petatoe_p0913.controlled_coverage_fresh(),'operation',CASE WHEN exists_row THEN jsonb_build_object('id',r.id,'state',r.state,'reference','PETATOE-RET-'||r.id::text,'date',r.issue_date,'gross',to_char(r.gross,'FM999999999999990.00'),'retained',to_char(r.retained_amount,'FM999999999999990.00'),'reason',r.reason,'plan',r.plan,'remoteRefund',r.remote_refund::text,'refundJournal',r.refund_journal::text) ELSE NULL END);
 END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'P0929_INPUT';END IF;
 IF p_action='claim' THEN
 IF NOT active OR exists_row OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE issue=q.id) OR NOT petatoe_p0913.controlled_coverage_fresh() OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929_CLAIM_HOLD';END IF;
 IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['date','gross','plan','reason','retained'] OR p_payload->>'gross' IS DISTINCT FROM to_char(gross,'FM999999999999990.00') OR p_payload->>'retained' IS DISTINCT FROM to_char(paid,'FM999999999999990.00') OR p_payload->>'date' IS DISTINCT FROM ((clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date)::text OR length(btrim(coalesce(p_payload->>'reason',''))) NOT BETWEEN 3 AND 300 OR jsonb_typeof(p_payload->'plan') IS DISTINCT FROM 'object' OR octet_length((p_payload->'plan')::text)>40000 THEN RAISE EXCEPTION 'P0929_CLAIM_INPUT';END IF;
 IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload->'plan') k) IS DISTINCT FROM ARRAY['client','discount','gross','invoiceDate','journal','lines','net','paid','remoteInvoice','source','store','vat'] OR p_payload#>>'{plan,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text OR p_payload#>>'{plan,client}' IS DISTINCT FROM i->>'clientId' OR p_payload#>>'{plan,gross}' IS DISTINCT FROM p_payload->>'gross' OR p_payload#>>'{plan,store}' IS DISTINCT FROM i->>'storeId' OR p_payload#>>'{plan,source}' IS DISTINCT FROM i->>'sourceId' OR p_payload#>>'{plan,invoiceDate}' IS DISTINCT FROM coalesce(i->>'invoiceDate',i->>'executionDate') OR (p_payload#>>'{plan,net}')::numeric IS DISTINCT FROM (i->>'net')::numeric OR (p_payload#>>'{plan,vat}')::numeric IS DISTINCT FROM (i->>'vat')::numeric OR p_payload#>>'{plan,journal,id}' IS DISTINCT FROM f.invoice_journal::text OR jsonb_typeof(p_payload#>'{plan,lines}') IS DISTINCT FROM 'array' OR jsonb_array_length(p_payload#>'{plan,lines}')<>jsonb_array_length(i->'lines') OR jsonb_typeof(p_payload#>'{plan,paid}') IS DISTINCT FROM 'array' OR jsonb_array_length(p_payload#>'{plan,paid}')<>jsonb_array_length(sc#>'{snapshot,plan,paymentEvents}') THEN RAISE EXCEPTION 'P0929_FROZEN_PLAN_HOLD';END IF;
 IF gross<=0 OR paid<0 OR paid>gross OR EXISTS(SELECT 1 FROM jsonb_array_elements(i->'lines') x WHERE (x->'stock' IS DISTINCT FROM 'false'::jsonb AND NOT (sc#>>'{snapshot,plan,schemaVersion}'='1' AND x->>'productId'='247' AND x->>'quantity'='1' AND NOT (x ? 'stock')))) THEN RAISE EXCEPTION 'P0929_SERVICE_ONLY_HOLD';END IF;
 INSERT INTO petatoe_p0913.refund_operations(issue,local_invoice,actor,remote_invoice,fingerprint,issue_date,gross,retained_amount,reason,plan)
 VALUES(q.id,f.local_invoice,p_actor,f.remote_invoice,sc#>>'{snapshot,fingerprint}',(p_payload->>'date')::date,gross,paid,btrim(p_payload->>'reason'),p_payload->'plan') RETURNING * INTO r;
 RETURN jsonb_build_object('claimed',true,'id',r.id,'state',r.state,'reference','PETATOE-RET-'||r.id::text,'date',r.issue_date,'gross',to_char(gross,'FM999999999999990.00'),'retained',to_char(paid,'FM999999999999990.00'),'reason',r.reason,'plan',r.plan,'remoteRefund',null,'refundJournal',null);
 ELSIF p_action='finalize' THEN
 IF NOT exists_row OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['id','reference','refundJournal','remoteRefund'] OR p_payload->>'id' IS DISTINCT FROM r.id::text OR p_payload->>'reference' IS DISTINCT FROM 'PETATOE-RET-'||r.id::text OR coalesce(p_payload->>'remoteRefund','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_payload->>'refundJournal','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0929_PROOF_HOLD';END IF;
 rid:=(p_payload->>'remoteRefund')::bigint;jid:=(p_payload->>'refundJournal')::bigint;
 IF r.fingerprint IS DISTINCT FROM sc#>>'{snapshot,fingerprint}' OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_invoice=rid OR invoice_journal=jid OR payment_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE payment_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE payment_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=jid) THEN RAISE EXCEPTION 'P0929_PROOF_CONFLICT';END IF;
 IF r.state='verified' THEN IF r.remote_refund IS DISTINCT FROM rid OR r.refund_journal IS DISTINCT FROM jid THEN RAISE EXCEPTION 'P0929_PROOF_CONFLICT';END IF;RETURN jsonb_build_object('verified',true,'replay',true);END IF;
 UPDATE petatoe_p0913.refund_operations SET state='verified',remote_refund=rid,refund_journal=jid,verified_at=clock_timestamp() WHERE issue=q.id AND state='sent_unknown';
 INSERT INTO petatoe_p0913.shared_financial_action_audit(operation_kind,operation_id,issue_id,stage,actor_id) VALUES('legacy_return',r.id,q.id,'verified',p_actor);
 RETURN jsonb_build_object('verified',true,'replay',false);
 END IF;
 RAISE EXCEPTION 'P0929_ACTION';
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0931_confirmation_receipts(p_request uuid, p_visit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE mode jsonb; ids uuid[]; co public.installation_request_collection%ROWTYPE;
 rows jsonb; observed bigint; receipts bigint; bad bigint; total numeric; last_amount numeric; last_method text; genesis bigint; reset_id bigint; replacement petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
  IF petatoe_p0913.confirmation_scope_p0932(p_request,p_visit) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 mode:=public.daftra_p0931_confirmation_mode(p_request);
 IF mode->>'selected_mode' IS DISTINCT FROM 'controlled'
 OR NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=p_visit AND v.installation_request_id=p_request AND v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.confirmed_at IS NULL)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_SCOPE_HOLD' USING ERRCODE='42501'; END IF;
 ids:=public.get_installation_execution_group_visit_ids(p_request,p_visit);
 IF coalesce(cardinality(ids),0)<>1 OR NOT coalesce(p_visit=ANY(ids),false)
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 SELECT * INTO co FROM public.installation_request_collection WHERE installation_request_id=p_request;
 SELECT * INTO replacement FROM petatoe_p0913.correction_cycles c WHERE c.request_id=p_request AND c.state='released' AND c.replacement_issue IS NULL AND c.replacement_local_invoice IS NULL;
 IF FOUND THEN
  IF petatoe_p0913.replacement_scope_p0932f(auth.uid(),p_request,p_visit,replacement.id) IS NOT TRUE
  OR public.has_screen_permission('installationExecution','edit') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE
  OR replacement.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR replacement.dispatch_claimed_at IS NULL OR replacement.release_at IS NULL OR replacement.receipt_boundary IS NULL
  OR replacement.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(replacement.origin::text,'UTF8')),'hex')
  OR replacement.remote_refund IS NULL OR replacement.refund_journal IS NULL OR replacement.financial_verified_at IS NULL
  OR (SELECT count(*) FROM petatoe_p0913.correction_receipts c WHERE c.cycle_id=replacement.id AND c.reverse_payment IS NOT NULL AND c.reverse_journal IS NOT NULL)<>replacement.receipt_count
  OR NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=replacement.original_invoice AND i.status='ملغاة' AND i.installation_request_id=p_request)
  OR petatoe_p0913.correction_active_finance(p_request)
  OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request AND e.event_id>replacement.receipt_boundary)
  OR EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.request_id=p_request)
  OR co.amount_collected IS NULL OR co.amount_collected>999999999999.99 OR co.amount_collected<0 OR co.amount_collected<>round(co.amount_collected,2) OR nullif(btrim(co.invoice_number),'') IS NOT NULL
  OR (co.amount_collected>0 AND coalesce(co.payment_method,'') NOT IN ('نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة'))
  THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false);END IF;
  RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','replacement_draft','rows','[]'::jsonb,'total',to_char(co.amount_collected,'FM999999999999990.00'),'method',co.payment_method,'cycleId',replacement.id,'dispatchAllowed',false);
 END IF;
 -- Only the earliest pristine zero INSERT is initialization, not a receipt.
 SELECT e.event_id INTO genesis FROM public.installation_collection_events e
 WHERE e.request_id=p_request AND e.event_id=(SELECT min(z.event_id) FROM public.installation_collection_events z WHERE z.request_id=p_request)
 AND e.change_kind='INSERT' AND e.old_amount IS NULL AND e.new_amount=0
 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id);
 reset_id:=petatoe_p0913.preissue_receipt_floor(p_request);
 IF reset_id>0 THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.preissue_collection_revisions a JOIN public.installation_collection_events e ON e.event_id=a.reset_event
    WHERE a.reset_event=reset_id AND a.request_id=p_request AND a.visit_id=p_visit AND e.request_id=p_request AND e.change_kind='UPDATE' AND e.actor_id=a.actor_id AND e.old_amount=a.old_total AND e.new_amount=0 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
    AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) THEN
    RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
  genesis:=reset_id;
 END IF;
 SELECT count(*) INTO observed FROM (SELECT 1 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0) AND NOT (petatoe_p0913.card_label_only(e) AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) LIMIT 1001) x;
 SELECT count(*) INTO receipts FROM (SELECT 1 FROM public.installation_collection_receipt_evidence WHERE request_id=p_request AND event_id>coalesce(genesis,0) LIMIT 21) x;
 IF observed=0 AND receipts=0 AND coalesce(co.amount_collected,0)=0 AND co.payment_method IS NULL AND co.collection_reference IS NULL AND co.collected_at IS NULL AND co.collected_by IS NULL THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','uncollected','rows','[]'::jsonb,'total','0.00','dispatchAllowed',false); END IF;
 IF observed<>receipts OR receipts NOT BETWEEN 1 AND 20 THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 WITH chain AS (
 SELECT e.*,lag(e.new_amount,1,0::numeric) OVER(ORDER BY e.event_id) prior,
 lag(e.new_method) OVER(ORDER BY e.event_id) prior_method,
 lag(e.new_reference) OVER(ORDER BY e.event_id) prior_reference,
 lag(e.new_collected_at) OVER(ORDER BY e.event_id) prior_stamp,
 lag(e.new_collected_by) OVER(ORDER BY e.event_id) prior_actor,
 petatoe_p0913.card_label_only(e) label_only
 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0)
 )
 SELECT count(*) INTO bad FROM chain e LEFT JOIN public.installation_collection_receipt_evidence r ON r.event_id=e.event_id
 WHERE CASE WHEN e.label_only AND r.event_id IS NULL THEN
 NOT (e.old_amount IS NOT DISTINCT FROM e.prior AND e.old_method IS NOT DISTINCT FROM e.prior_method
 AND e.old_reference IS NOT DISTINCT FROM e.prior_reference AND e.old_collected_at IS NOT DISTINCT FROM e.prior_stamp
 AND e.old_collected_by IS NOT DISTINCT FROM e.prior_actor)
 ELSE r.event_id IS NULL OR e.change_kind NOT IN ('INSERT','UPDATE') OR (e.change_kind='UPDATE' AND e.old_amount IS NULL)
 OR coalesce(e.old_amount,0) IS DISTINCT FROM e.prior OR e.new_amount IS NULL
 OR e.new_amount-coalesce(e.old_amount,0) IS DISTINCT FROM r.amount OR r.amount<=0 OR r.amount<>round(r.amount,2)
 OR r.request_id IS DISTINCT FROM p_request OR r.anchor_visit_id IS DISTINCT FROM p_visit
 OR r.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR e.actor_id IS DISTINCT FROM r.actor_id
 OR e.new_collected_by IS DISTINCT FROM r.actor_id OR e.new_collected_at IS DISTINCT FROM r.collected_at
 OR e.new_method IS DISTINCT FROM r.payment_method
 OR r.payment_method NOT IN ('نقدي','تحويل','تحويل بنكي','بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة')
 OR NOT EXISTS(SELECT 1 FROM public.installation_financial_operations o
 WHERE o.user_id=r.actor_id AND o.operation_key=r.operation_key AND o.operation_type='collection'
 AND o.payload_hash=r.payload_hash AND o.installation_request_id=p_request AND o.installation_execution_visit_id=p_visit
 AND o.result->'amountCollected'=to_jsonb(e.new_amount) AND o.result->>'paymentMethod'=r.payment_method) END;
 SELECT sum(r.amount),jsonb_agg(jsonb_build_object('eventId',r.event_id::text,'amount',to_char(r.amount,'FM999999999999990.00'),
 'method',r.payment_method,'reference',e.new_reference,'collectedAt',r.collected_at) ORDER BY r.event_id)
 INTO total,rows FROM public.installation_collection_receipt_evidence r JOIN public.installation_collection_events e ON e.event_id=r.event_id
 WHERE r.request_id=p_request AND r.event_id>coalesce(genesis,0);
 SELECT new_amount,new_method INTO last_amount,last_method FROM public.installation_collection_events
 WHERE request_id=p_request ORDER BY event_id DESC LIMIT 1;
 IF bad<>0 OR jsonb_array_length(rows) IS DISTINCT FROM receipts OR total IS DISTINCT FROM co.amount_collected OR total IS DISTINCT FROM last_amount OR co.payment_method IS DISTINCT FROM last_method THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','verified','rows',rows,
 'total',to_char(total,'FM999999999999990.00'),'dispatchAllowed',false);
END;
$function$;
CREATE OR REPLACE FUNCTION public.p10_p0928_later_collection_internal(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; c petatoe_p0913.collection_finalization%ROWTYPE; l petatoe_p0913.later_collection_receipts%ROWTYPE; sc jsonb; rows jsonb; due numeric; n integer; can_send boolean; a numeric; meth text; ref text; dt date; tr bigint; rp bigint; pj bigint; result jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT (petatoe_p0913.later_actor_p0932c(p_actor,p_issue) OR (p_action='status' AND p_payload IS NULL AND petatoe_p0913.correction_actor_p0932c(p_actor,p_issue))) THEN RAISE EXCEPTION 'P0928_LATER_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0928_LATER_REVISION'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0928_LATER_BUSY';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND status='complete' FOR UPDATE;
 SELECT * INTO STRICT f FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND approved_actor=q.actor_id AND executed_by='p0928_collection_v4';
 SELECT * INTO STRICT c FROM petatoe_p0913.collection_finalization WHERE issue=q.id;
 IF NOT EXISTS(SELECT 1 FROM public.sales_invoices i JOIN public.installation_request_collection co ON co.installation_request_id=i.installation_request_id AND co.invoice_number=i.invoice_number WHERE i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice AND co.amount_collected=c.collected) THEN RAISE EXCEPTION 'P0928_LATER_LOCAL_HOLD';END IF;
 sc:=public.daftra_p0913_execution_port(p_actor,q.id,'audit',p_revision);
 IF sc->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR sc#>>'{snapshot,ledgerState}' IS DISTINCT FROM 'complete' OR sc#>>'{snapshot,plan,intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR sc#>>'{snapshot,remoteId}' IS DISTINCT FROM f.remote_invoice::text OR sc#>>'{finalization,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text THEN RAISE EXCEPTION 'P0928_LATER_SCOPE'; END IF;
 SELECT c.outstanding-coalesce(sum(amount) FILTER(WHERE state='complete'),0),count(*)::int,coalesce(jsonb_agg(jsonb_build_object('id',id,'state',state,'amount',to_char(amount,'FM999999999999990.00'),'date',paid_date,'method',method,'treasuryId',treasury_id::text,'reference','PETATOE-PAY-'||id::text,'remotePayment',remote_payment::text,'paymentJournal',payment_journal::text) ORDER BY created_at,id),'[]'::jsonb) INTO due,n,rows FROM petatoe_p0913.later_collection_receipts WHERE issue=q.id;
 IF due<0 OR n>20 THEN RAISE EXCEPTION 'P0928_LATER_TOTAL';END IF;
 can_send:=petatoe_p0913.expanded_dispatch_active(p_revision) AND ((s.requested_mode='manual' AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode WHERE singleton AND enabled AND settings_revision=p_revision)) OR (s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled)));
 result:=jsonb_build_object('scope',sc,'receipts',rows,'outstanding',to_char(due,'FM999999999999990.00'),'canSend',can_send,'count',n);
 IF p_action='status' AND p_payload IS NULL THEN RETURN result;END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'P0928_LATER_INPUT';END IF;
 IF p_action='claim' THEN
  IF NOT can_send OR n>=20 OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE issue=q.id AND state='sent_unknown') THEN RAISE EXCEPTION 'P0928_LATER_DISPATCH_HOLD';END IF;
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['amount','date','expectedCount','expectedOutstanding','method','receiptReference'] OR coalesce(p_payload->>'amount','') !~ '^[0-9]{1,8}[.][0-9]{2}$' OR coalesce(p_payload->>'receiptReference','') !~ '^[a-z0-9/_-]{3,96}$' OR p_payload->>'expectedCount' IS DISTINCT FROM n::text OR p_payload->>'expectedOutstanding' IS DISTINCT FROM to_char(due,'FM999999999999990.00') THEN RAISE EXCEPTION 'P0928_LATER_INPUT';END IF;
  a:=(p_payload->>'amount')::numeric;dt:=(p_payload->>'date')::date;meth:=p_payload->>'method';ref:=p_payload->>'receiptReference';tr:=CASE WHEN meth='cash' THEN 1 WHEN meth IN ('bank','manual_payment_20') THEN 2 ELSE NULL END;
  IF a<=0 OR a>due OR a>10000000 OR dt IS NULL OR dt IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR dt<(sc#>>'{snapshot,plan,intent,invoiceDate}')::date OR tr IS NULL OR (meth IN ('cash','bank') AND EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review WHERE (local_method=CASE WHEN meth='cash' THEN 'نقدي' ELSE 'تحويل بنكي' END AND (remote_method IS DISTINCT FROM meth OR treasury_id IS DISTINCT FROM tr)) OR (remote_method=meth AND treasury_id IS DISTINCT FROM tr))) OR (meth='manual_payment_20' AND (NOT EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review WHERE local_method='بطاقة' AND remote_method=meth AND treasury_id=tr) OR EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review WHERE local_method IN ('بطاقة','بطاقة / شبكة') AND (remote_method IS DISTINCT FROM meth OR treasury_id IS DISTINCT FROM tr)))) THEN RAISE EXCEPTION 'P0928_LATER_PAYMENT_HOLD';END IF;
  IF EXISTS(SELECT 1 FROM public.installation_collection_events WHERE request_id=q.request_id AND (lower(btrim(new_reference))=ref OR lower(btrim(old_reference))=ref)) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND lower(btrim(collection_reference))=ref) THEN RAISE EXCEPTION 'P0928_LATER_REFERENCE_REUSED';END IF;
  INSERT INTO petatoe_p0913.later_collection_receipts(issue,local_invoice,actor,receipt_reference,amount,paid_date,method,treasury_id) VALUES(q.id,f.local_invoice,p_actor,ref,a,dt,meth,tr) RETURNING * INTO l;
  RETURN jsonb_build_object('claimed',true,'id',l.id,'state',l.state,'remoteInvoice',f.remote_invoice::text,'amount',to_char(a,'FM999999999999990.00'),'date',dt,'method',meth,'treasuryId',tr::text,'reference','PETATOE-PAY-'||l.id::text);
 ELSIF p_action='finalize' THEN
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['amount','date','id','method','paymentJournal','reference','remoteInvoice','remotePayment','treasuryId'] OR coalesce(p_payload->>'remotePayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_payload->>'paymentJournal','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0928_LATER_PROOF';END IF;
  SELECT * INTO STRICT l FROM petatoe_p0913.later_collection_receipts WHERE id=(p_payload->>'id')::uuid AND issue=q.id FOR UPDATE;
  rp:=(p_payload->>'remotePayment')::bigint;pj:=(p_payload->>'paymentJournal')::bigint;
  IF p_payload->>'remoteInvoice' IS DISTINCT FROM f.remote_invoice::text OR p_payload->>'reference' IS DISTINCT FROM 'PETATOE-PAY-'||l.id::text OR p_payload->>'amount' IS DISTINCT FROM to_char(l.amount,'FM999999999999990.00') OR p_payload->>'date' IS DISTINCT FROM l.paid_date::text OR p_payload->>'method' IS DISTINCT FROM l.method OR p_payload->>'treasuryId' IS DISTINCT FROM l.treasury_id::text THEN RAISE EXCEPTION 'P0928_LATER_PROOF';END IF;
  IF l.state='complete' THEN IF l.remote_payment IS DISTINCT FROM rp OR l.payment_journal IS DISTINCT FROM pj THEN RAISE EXCEPTION 'P0928_LATER_CONFLICT';END IF; RETURN jsonb_build_object('complete',true,'replay',true,'outstanding',to_char(due,'FM999999999999990.00'));END IF;
  IF l.amount>due OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_payment=rp OR invoice_journal=pj OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE remote_payment=rp OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=pj) THEN RAISE EXCEPTION 'P0928_LATER_CONFLICT';END IF;
  UPDATE petatoe_p0913.later_collection_receipts SET state='complete',remote_payment=rp,payment_journal=pj,verified_at=clock_timestamp() WHERE id=l.id AND state='sent_unknown';
  INSERT INTO petatoe_p0913.shared_financial_action_audit(operation_kind,operation_id,issue_id,stage,actor_id) VALUES('later_collection',l.id,q.id,'verified',p_actor);
  RETURN jsonb_build_object('complete',true,'replay',false,'outstanding',to_char(due-l.amount,'FM999999999999990.00'));
 END IF;
 RAISE EXCEPTION 'P0928_LATER_ACTION';
END $function$;
DO $test$ BEGIN
 IF petatoe_p0913.completed_invoice_scope_p0932f(NULL,gen_random_uuid()) IS NOT FALSE OR petatoe_p0913.completed_invoice_scope_p0932f(gen_random_uuid(),gen_random_uuid()) IS NOT FALSE THEN RAISE EXCEPTION 'P0932F_SCOPE';END IF;
 IF has_function_privilege('authenticated','petatoe_p0913.completed_invoice_scope_p0932f(uuid,uuid)','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.replacement_scope_p0932f(uuid,uuid,uuid,uuid)','EXECUTE') OR has_table_privilege('authenticated','petatoe_p0913.shared_financial_action_audit','INSERT') OR has_table_privilege('service_role','petatoe_p0913.shared_financial_action_audit','UPDATE') THEN RAISE EXCEPTION 'P0932F_ACL';END IF;
END $test$;
