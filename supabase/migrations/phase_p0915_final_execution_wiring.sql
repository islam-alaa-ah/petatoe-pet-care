-- Final Go Live wiring: protected handoff and time-bounded, per-operation evidence.
-- Does not activate Live or change the existing manual/simulation mode constraint.
BEGIN;
-- Controlled first production invoice; no global Live switch or authorization from browser.
CREATE TABLE petatoe_p0913.controlled_live_scope(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 request_id uuid NOT NULL REFERENCES public.installation_requests(id),
 anchor_visit_id uuid NOT NULL REFERENCES public.installation_execution_visits(id),
 actor_id uuid NOT NULL REFERENCES public.user_profiles(id),
 settings_revision bigint NOT NULL,
 scope_sha256 text NOT NULL CHECK(scope_sha256 ~ '^[a-f0-9]{64}$'),
 execution_date date NOT NULL,
 authorized_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL CHECK(expires_at>authorized_at AND expires_at<=authorized_at+interval '15 minutes')
);
ALTER TABLE petatoe_p0913.controlled_live_scope ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.controlled_live_scope FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.controlled_scope_allowed(p_actor uuid,p_request uuid,p_visit uuid,p_revision bigint,p_scope text)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision
 WHERE c.singleton AND c.actor_id=p_actor AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.settings_revision=p_revision AND c.scope_sha256=p_scope
 AND c.execution_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND c.expires_at>clock_timestamp()
 AND EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=p_actor AND p.is_active AND p.role='super_admin'))
$$;
CREATE FUNCTION petatoe_p0913.controlled_issue_allowed(p_actor uuid,p_issue uuid,p_revision bigint)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.id=p_issue AND q.status='awaiting_issue' AND q.actor_id=p_actor
 AND petatoe_p0913.controlled_scope_allowed(p_actor,q.request_id,q.anchor_visit_id,p_revision,q.snapshot->>'scopeSha256'))
$$;
REVOKE ALL ON FUNCTION petatoe_p0913.controlled_scope_allowed(uuid,uuid,uuid,bigint,text),petatoe_p0913.controlled_issue_allowed(uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.authorize_controlled_live(p_actor uuid,p_request uuid,p_visit uuid,p_revision bigint,p_visit_ids uuid[],p_lines jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
DECLARE s public.daftra_integration_settings%ROWTYPE; v public.installation_execution_visits%ROWTYPE; b jsonb; prior_sub text; prior_claims text; day date; exp timestamptz; line jsonb; authorized_now timestamptz;
BEGIN
 -- The settings row is share-locked by the existing write guard; serialize with those writes.
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 IF s.requested_mode<>'manual' OR s.revision IS DISTINCT FROM p_revision OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'CONTROLLED_MODE_HOLD'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'CONTROLLED_ACTOR_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_SCOPE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'CONTROLLED_BUSY'; END IF;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'CONTROLLED_DATE_OR_STATUS_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_INVOICE_HOLD'; END IF;
 SELECT max(least(t.expires_at,t.observed_at+interval '15 minutes')) INTO exp FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.expires_at>clock_timestamp() AND t.observed_at>clock_timestamp()-interval '15 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb;
 IF exp IS NULL OR exp<=clock_timestamp()+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 prior_sub:=current_setting('request.jwt.claim.sub',true);prior_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_visit_ids,p_lines);
 PERFORM set_config('request.jwt.claim.sub',coalesce(prior_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(prior_claims,''),true);
 IF b->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR b->>'scopeSha256' IS NULL OR b->>'revision' IS DISTINCT FROM p_revision::text THEN RAISE EXCEPTION 'CONTROLLED_SCOPE_HOLD'; END IF;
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
 authorized_now:=clock_timestamp();
 exp:=least(exp,authorized_now+interval '15 minutes');
 IF exp<=authorized_now+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at)
 VALUES(true,p_request,p_visit,p_actor,p_revision,b->>'scopeSha256',day,authorized_now,exp)
 ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at;
 RETURN jsonb_build_object('scopeAuthorized',true,'mode','manual','requestId',p_request,'visitId',p_visit,'expiresAt',exp,'dispatchAllowed',false);
END $$;
REVOKE ALL ON FUNCTION petatoe_p0913.authorize_controlled_live(uuid,uuid,uuid,bigint,uuid[],jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_general_issue_request(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); ready jsonb; plan jsonb; s public.daftra_integration_settings%ROWTYPE; r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; prior public.daftra_invoice_issue_requests%ROWTYPE;
 ids uuid[]; after_ids uuid[]; review jsonb; intent_data jsonb; frozen jsonb; line_data jsonb; receipts jsonb; f record; req_id uuid; day date; cname text; collected numeric; op_key text:=nullif(btrim(p_operation_key),'');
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
 IF day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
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
 frozen:=jsonb_build_object('requestNumber',r.request_number,'customerId',r.customer_id,'customerName',coalesce(cname,''),'executionDate',day,'teamId',v.installation_team_id,'visitCount',cardinality(ids),'lines',line_data,'net',f.invoice_amount,'gross',f.final_amount_including_tax,'taxRate',r.tax_rate,'requestDiscount',r.discount_amount,'priceBasis','stored_petatoe_unit_price_requires_remote_mapping','cumulativeCollectionInformational',collected,'receiptEventIds',(SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY (x->>'eventId')::bigint),'[]'::jsonb) FROM jsonb_array_elements(receipts) x),'receipts',receipts,'financialApproved',false,'scopeSha256',p_expected_scope_sha256,'modeRevision',s.revision);
 INSERT INTO public.daftra_invoice_issue_requests(request_id,anchor_visit_id,visit_ids,actor_id,operation_key,intent,snapshot,snapshot_sha256) VALUES(p_request,p_visit,ids,uid,op_key,intent_data,frozen,encode(sha256(convert_to(frozen::text,'UTF8')),'hex')) RETURNING id INTO req_id;
 INSERT INTO public.daftra_invoice_issue_request_visits(visit_id,issue_request_id) SELECT x,req_id FROM unnest(ids) x;
 ready:=petatoe_p0913.read_issue(req_id);
 IF (ready @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR coalesce((ready->>'lineCount')::int,0)<1 OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 -- Any failed financial contract rolls back confirmation, receipt reconciliation and queue insertion together.
 plan:=petatoe_p0913.build_paid_service_plan(req_id);
 IF plan->>'issueRequestId' IS DISTINCT FROM req_id::text OR plan->>'requestId' IS DISTINCT FROM p_request::text OR plan->>'snapshotSha256' IS DISTINCT FROM encode(sha256(convert_to(frozen::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_PLAN_INTEGRITY'; END IF;
 RETURN jsonb_build_object('id',req_id,'replay',false,'dispatchAllowed',false,'planPrepared',true);
END $function$
;
CREATE OR REPLACE FUNCTION petatoe_p0913.claim_reserved(p_issue uuid, p_actor uuid, p_operation uuid, p_fingerprint text, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; r jsonb; a petatoe_p0913.dispatch_claim%ROWTYPE; enabled_now boolean; expected_plan jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_ISOLATION'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR NOT ((enabled_now AND s.requested_mode='live') OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 r:=petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 IF r->>'operationId' IS DISTINCT FROM p_operation::text OR r->>'fingerprint' IS DISTINCT FROM p_fingerprint OR r->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'P0913_RESERVATION_CONFLICT'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 expected_plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF l.kind<>'invoice' OR l.state<>'reserved' OR l.revision<>0 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR l.plan IS DISTINCT FROM expected_plan THEN RAISE EXCEPTION 'P0913_LEDGER'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim WHERE operation_id=l.id OR issue_id=q.id) THEN RAISE EXCEPTION 'P0913_NO_REPLAY'; END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,0,l.fingerprint,p_actor,'claim');
 INSERT INTO petatoe_p0913.dispatch_claim(operation_id,issue_id,actor_id,fingerprint,settings_revision) VALUES(l.id,q.id,p_actor,l.fingerprint,p_revision) RETURNING * INTO a;
 RETURN jsonb_build_object('operationId',a.operation_id,'ticket',a.ticket,'fingerprint',a.fingerprint,'state','sent_unknown','dispatchAllowed',false,'consumeRequired',true);
END $function$
;
CREATE OR REPLACE FUNCTION petatoe_p0913.consume_ticket(p_issue uuid, p_operation uuid, p_actor uuid, p_ticket uuid, p_fingerprint text, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; c petatoe_p0913.dispatch_claim%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; verified jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR NOT ((s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled FOR SHARE)) OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 SELECT * INTO STRICT c FROM petatoe_p0913.dispatch_claim WHERE operation_id=p_operation FOR UPDATE;
 IF c.issue_id IS DISTINCT FROM p_issue OR c.actor_id IS DISTINCT FROM p_actor OR c.ticket IS DISTINCT FROM p_ticket OR c.fingerprint IS DISTINCT FROM p_fingerprint OR c.settings_revision IS DISTINCT FROM p_revision OR c.consumed_at IS NOT NULL OR c.claimed_at<=clock_timestamp()-interval '20 seconds' THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 IF l.kind<>'invoice' OR l.state<>'sent_unknown' OR l.revision<>1 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR (l.plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_SCOPE_CHANGED'; END IF;
 verified:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF verified->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR verified->>'operationId' IS DISTINCT FROM l.id::text OR verified->>'fingerprint' IS DISTINCT FROM l.fingerprint THEN RAISE EXCEPTION 'P0913_PLAN_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 UPDATE petatoe_p0913.dispatch_claim SET consumed_at=clock_timestamp() WHERE operation_id=p_operation AND consumed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 RETURN jsonb_build_object('consumed',true,'operationId',l.id,'fingerprint',l.fingerprint,'plan',l.plan);
END $function$
;
CREATE OR REPLACE FUNCTION public.daftra_p0913_execution_port(p_actor uuid, p_issue uuid, p_action text, p_revision bigint, p_operation uuid DEFAULT NULL::uuid, p_fingerprint text DEFAULT NULL::text, p_ticket uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; a boolean;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT a FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action='status' THEN RETURN jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision),'ledger',public.daftra_p09_internal_invoice_plan(q.visit_ids)); END IF;
 IF p_action='audit' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_AUDIT_INPUT'; END IF;
  e:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
  IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text OR e#>>'{plan,snapshotSha256}' IS DISTINCT FROM q.snapshot_sha256 OR e->>'ledgerState' NOT IN ('remote_verified','complete') OR e->>'remoteId' IS NULL THEN
   RETURN jsonb_build_object('reason','REMOTE_ID_NOT_VERIFIED','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'dispatchAllowed',false);
  END IF;
  RETURN jsonb_build_object('reason','AUDIT_SCOPE_READY','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'snapshot',e,'dispatchAllowed',false,
   'finalization',(SELECT jsonb_build_object('remoteInvoice',f.remote_invoice,'remotePayment',f.remote_payment,'invoiceJournal',f.invoice_journal,'paymentJournal',f.payment_journal,'electronicStatus',f.electronic_status)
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
;
CREATE OR REPLACE FUNCTION public.p090607b_protect_queued_request()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE old_row jsonb; new_row jsonb; row_data jsonb; rids uuid[]:=ARRAY[]::uuid[]; rid uuid; selected_mode text; row_visit uuid; row_service uuid; row_report uuid;
BEGIN
 IF TG_TABLE_SCHEMA<>'public' OR TG_TABLE_NAME NOT IN ('installation_requests','installation_request_services','installation_request_collection','installation_execution_visits','installation_execution_visit_services','installation_completion_reports','sales_invoices') THEN RAISE EXCEPTION 'P090607B_GUARD_WRONG_TABLE'; END IF;
 IF TG_OP<>'INSERT' THEN old_row:=to_jsonb(OLD); END IF;
 IF TG_OP<>'DELETE' THEN new_row:=to_jsonb(NEW); END IF;
 FOREACH row_data IN ARRAY ARRAY[old_row,new_row] LOOP
  IF row_data IS NULL THEN CONTINUE; END IF;
  IF TG_TABLE_NAME='installation_requests' THEN rids:=array_append(rids,(row_data->>'id')::uuid);
  ELSIF TG_TABLE_NAME='installation_execution_visit_services' THEN
   row_visit:=(row_data->>'visit_id')::uuid; row_service:=(row_data->>'request_service_id')::uuid;
   SELECT v.installation_request_id INTO rid FROM public.installation_execution_visits v WHERE v.id=row_visit; rids:=array_append(rids,rid);
   SELECT v.installation_request_id INTO rid FROM public.installation_request_services v WHERE v.id=row_service; rids:=array_append(rids,rid);
  ELSE
   rids:=array_append(rids,(row_data->>'installation_request_id')::uuid);
   IF TG_TABLE_NAME='sales_invoices' THEN
    row_visit:=(row_data->>'installation_execution_visit_id')::uuid; row_report:=(row_data->>'completion_report_id')::uuid;
    SELECT v.installation_request_id INTO rid FROM public.installation_execution_visits v WHERE v.id=row_visit; rids:=array_append(rids,rid);
    SELECT v.installation_request_id INTO rid FROM public.installation_completion_reports v WHERE v.id=row_report; rids:=array_append(rids,rid);
   END IF;
  END IF;
 END LOOP;
 SELECT coalesce(array_agg(DISTINCT x ORDER BY x),ARRAY[]::uuid[]) INTO rids FROM unnest(rids) x WHERE x IS NOT NULL;
 IF cardinality(rids)>0 THEN
  SELECT requested_mode INTO STRICT selected_mode FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
  -- Share-lock the stable control row even on ordinary manual writes. Older snapshots fail closed on arm/disarm.
  PERFORM 1 FROM public.p090607c_internal_pilot WHERE singleton FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'P090607C_CONTROL_MISSING' USING ERRCODE='55000'; END IF;
  -- Only the owner-only finalizer can insert a transaction-bound permit.
  -- All other tables, operations and requests keep the original guard.
  IF cardinality(rids)=1 AND EXISTS(
    SELECT 1 FROM petatoe_p0913.local_finalize_permit f
    JOIN public.daftra_invoice_issue_requests q ON q.id=f.issue
    JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation
    WHERE f.tx=pg_current_xact_id() AND f.request_id=rids[1] AND q.request_id=f.request_id
      AND q.status='awaiting_issue' AND l.state='remote_verified'
      AND l.plan->>'issueRequestId'=q.id::text AND l.remote_id=f.remote_invoice
      AND f.actor=auth.uid()
      AND ((TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT'
        AND new_row->>'installation_request_id'=f.request_id::text
        AND new_row->>'installation_execution_visit_id'=f.canonical_visit::text
        AND new_row->>'invoice_number'=f.invoice_number
        AND (new_row->>'invoice_amount')::numeric=f.net
        AND (new_row->>'invoice_date')::date=f.invoice_date
        AND new_row->>'customer_id'=f.customer_id::text
        AND new_row->>'source_type'='installation' AND new_row->>'status'='صادرة'
        AND new_row->>'is_without_invoice'='false')
      OR (TG_TABLE_NAME='installation_request_collection' AND TG_OP='UPDATE'
        AND old_row->>'installation_request_id'=f.request_id::text
        AND nullif(btrim(old_row->>'invoice_number'),'') IS NULL
        AND new_row->>'invoice_number'=f.invoice_number
        AND (old_row-ARRAY['invoice_number','updated_at'])=(new_row-ARRAY['invoice_number','updated_at'])))
  ) THEN
    RETURN NEW;
  END IF;
  -- No direct creation of an issued Daftra-linked installation invoice in live mode.
  -- The eventual verified local completion path requires its own reviewed atomic release;
  -- no arbitrary session flag or client-supplied exception is allowed here.
  IF selected_mode='live' AND TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT' AND (new_row->>'is_without_invoice') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'P090607B_LIVE_DIRECT_INVOICE_LOCKED' USING ERRCODE='55000'; END IF;
  -- Re-read after acquiring the same request lock used by the atomic handoff.
  FOREACH rid IN ARRAY rids LOOP
   IF selected_mode='live' OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.request_id=rid AND c.expires_at>clock_timestamp()) OR EXISTS(SELECT 1 FROM public.p090607c_internal_pilot p WHERE p.singleton AND p.request_id=rid) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=rid AND q.status IN ('awaiting_issue','complete')) THEN
    IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P090607B_ISOLATION_HOLD' USING ERRCODE='55000'; END IF;
    IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||rid::text,0)) THEN RAISE EXCEPTION 'P090607B_REQUEST_BUSY' USING ERRCODE='55P03'; END IF;
    IF TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT' AND (new_row->>'is_without_invoice') IS DISTINCT FROM 'true' AND EXISTS(SELECT 1 FROM public.p090607c_internal_pilot p WHERE p.singleton AND p.request_id=rid AND p.enabled AND p.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P090607C_PILOT_MANUAL_INVOICE_LOCKED' USING ERRCODE='55000'; END IF;
    IF TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT' AND (new_row->>'is_without_invoice') IS DISTINCT FROM 'true' AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision WHERE c.request_id=rid AND c.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0915_CONTROLLED_MANUAL_INVOICE_LOCKED' USING ERRCODE='55000'; END IF;
    IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=rid AND q.status IN ('awaiting_issue','complete')) THEN RAISE EXCEPTION 'P090607B_ISSUE_REQUEST_LOCKED' USING ERRCODE='55000'; END IF;
   END IF;
  END LOOP;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $function$
;
CREATE OR REPLACE FUNCTION public.daftra_p0914_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; item jsonb; q public.daftra_invoice_issue_requests%ROWTYPE; rows_out jsonb:='[]'; completed jsonb:='[]'; l jsonb; n text;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_DENIED' USING ERRCODE='42501'; END IF;
 b:=public.daftra_p09_workspace_r2();
 IF b->>'code' IS DISTINCT FROM 'P090607_INVOICE_WORKSPACE' OR b->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'P0914_WORKSPACE_HOLD'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(b->'queue') LOOP
  -- Only the original actor may invoke general execution review.
  SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='awaiting_issue' AND request_id::text=item->>'requestId' AND anchor_visit_id::text=item->>'visitId' AND snapshot_sha256=encode(sha256(convert_to(snapshot::text,'UTF8')),'hex');
  IF FOUND THEN item:=item||jsonb_build_object('issueId',q.id,'controlledLive',petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,(b->>'revision')::bigint)); END IF;
  rows_out:=rows_out||jsonb_build_array(item);
 END LOOP;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='complete' ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState','complete','verifiedNumber',n));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $function$
;
CREATE FUNCTION public.daftra_p0915_general_handoff(p_request uuid,p_visit uuid,p_expected_visit_ids uuid[],p_expected_revision bigint,p_expected_scope_sha256 text,p_lines jsonb,p_remaining_action text,p_schedule jsonb,p_notes text,p_operation_key text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 RETURN petatoe_p0913.prepare_general_issue_request(p_request,p_visit,p_expected_visit_ids,p_expected_revision,p_expected_scope_sha256,p_lines,p_remaining_action,p_schedule,p_notes,p_operation_key);
END $$;
REVOKE ALL ON FUNCTION public.daftra_p0915_general_handoff(uuid,uuid,uuid[],bigint,text,jsonb,text,jsonb,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0915_general_handoff(uuid,uuid,uuid[],bigint,text,jsonb,text,jsonb,text,text) TO authenticated;
CREATE FUNCTION public.daftra_p0915_dispatch_coverage(p_actor uuid,p_issue uuid,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE s jsonb; b petatoe_p0913.linked_audit_baseline%ROWTYPE;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 s:=public.daftra_p0913_execution_port(p_actor,p_issue,'status',p_revision);
 IF s->>'queueState' NOT IN ('awaiting_issue','complete') THEN RETURN NULL; END IF;
 -- An independent administrator observation is not a perpetual approval.
 -- Require a recent observation, matching original verified branch evidence.
 SELECT t.* INTO b FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.expires_at>clock_timestamp() AND t.observed_at>clock_timestamp()-interval '15 minutes'
 AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb
 ORDER BY t.observed_at DESC,t.issue_id LIMIT 1;
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('branchId',b.branch_id,'staffId',b.staff_id,'roleId',b.role_id,'permissions',b.permissions,
 'usernameSha256',b.username_sha256,'refunds',b.refunds,'credits',b.credits,'observedAt',b.observed_at,
 'expiresAt',least(b.expires_at,b.observed_at+interval '15 minutes'),'adminVerified',true);
END $$;
REVOKE ALL ON FUNCTION public.daftra_p0915_dispatch_coverage(uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0915_dispatch_coverage(uuid,uuid,bigint) TO service_role;
CREATE FUNCTION public.daftra_p0915_review_handoff(p_request uuid,p_visit uuid,p_expected_visit_ids uuid[],p_lines jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE b jsonb; enabled_now boolean;
BEGIN
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton;
 RETURN b||jsonb_build_object('generalEligible',((b->>'mode'='live' AND enabled_now) OR petatoe_p0913.controlled_scope_allowed(auth.uid(),p_request,p_visit,(b->>'revision')::bigint,b->>'scopeSha256')) AND b->'scopeReady'='true'::jsonb AND EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline t WHERE t.branch_id=1 AND t.expires_at>statement_timestamp() AND t.observed_at>statement_timestamp()-interval '15 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION public.daftra_p0915_review_handoff(uuid,uuid,uuid[],jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0915_review_handoff(uuid,uuid,uuid[],jsonb) TO authenticated;
COMMIT;