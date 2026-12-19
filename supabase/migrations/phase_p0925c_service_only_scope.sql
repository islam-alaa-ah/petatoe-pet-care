-- P09.25C restricted single non-stock service v2; retain independent linked and stock evidence.
ALTER TABLE petatoe_p0913.controlled_live_scope ADD COLUMN service_only boolean NOT NULL DEFAULT false;
ALTER TABLE petatoe_p0913.controlled_live_scope ADD CONSTRAINT p0925_service_only_v2 CHECK(NOT service_only OR plan_schema_version=2);
CREATE FUNCTION petatoe_p0913.service_only_scope_safe(p_request uuid,p_visit uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.installation_requests r
 JOIN public.installation_execution_visits v ON v.installation_request_id=r.id AND v.id=p_visit
 JOIN public.installation_request_collection co ON co.installation_request_id=r.id
 JOIN public.installation_request_services rs ON rs.installation_request_id=r.id
 JOIN public.installation_execution_visit_services vs ON vs.visit_id=v.id AND vs.request_service_id=rs.id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.daftra_p0906_catalog_candidates d ON d.kind='item' AND d.crm_id=rs.service_type_id AND d.branch_id=1 AND d.crm_active
 JOIN petatoe_p0913.unit_catalog_observation u ON u.product_id=d.daftra_id
 WHERE r.id=p_request AND v.completed_at IS NOT NULL AND v.status IN ('بانتظار التأكيد','مؤكدة')
 AND (v.completed_at AT TIME ZONE 'Asia/Riyadh')::date=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
 AND (SELECT count(*) FROM public.installation_execution_visits x WHERE x.installation_request_id=r.id)=1
 AND (SELECT count(*) FROM public.installation_request_services x WHERE x.installation_request_id=r.id)=1
 AND (SELECT count(*) FROM public.installation_execution_visit_services x WHERE x.visit_id=v.id)=1
 AND r.tax_rate=15 AND r.discount_amount=0 AND rs.quantity BETWEEN 1 AND 999999 AND rs.quantity=trunc(rs.quantity)
 AND vs.scheduled_quantity=rs.quantity AND (vs.executed_quantity IS NULL OR vs.executed_quantity=rs.quantity)
 AND rs.unit_price>0 AND rs.unit_price=round(rs.unit_price,2)
 AND r.total_services_amount=rs.unit_price*rs.quantity AND r.final_amount=round(rs.unit_price*1.15,2)*rs.quantity
 AND round(r.final_amount/1.15,2)=r.total_services_amount AND r.tax_amount=round(r.total_services_amount*.15,2)
 AND r.final_amount=r.total_services_amount+r.tax_amount
 AND d.observation->'production_review' @> '{"track_stock":false,"type":2,"catalog_verified":true,"tax1":1,"vat_rate":15,"tax_included":true,"price_authority":"crm_executed_appointment","tracking_type":"quantity_only"}'::jsonb
 AND u.observation='no_factor_returned' AND petatoe_p0913.approved_base_unit(d.daftra_id) IS NULL
 AND co.collection_status='محصل بالكامل' AND co.amount_collected=r.final_amount AND nullif(btrim(co.invoice_number),'') IS NULL
 AND (co.collected_at AT TIME ZONE 'Asia/Riyadh')::date=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date
 AND ((co.payment_method='تحويل بنكي' AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review pr WHERE pr.local_method=co.payment_method AND (pr.remote_method<>'bank' OR pr.treasury_id<>2)))
 OR EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review pr WHERE pr.local_method=co.payment_method AND pr.remote_method='manual_payment_20' AND pr.treasury_id=2))
 AND (SELECT count(*) FROM public.installation_collection_receipt_evidence e WHERE e.request_id=r.id)=1
 AND EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=r.id AND e.anchor_visit_id=v.id AND e.visit_ids=ARRAY[v.id] AND e.amount=co.amount_collected AND e.payment_method=co.payment_method AND e.collected_at=co.collected_at))
$f$;
CREATE FUNCTION petatoe_p0913.service_only_candidate(p_request uuid,p_visit uuid,p_lines jsonb,p_day date)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path TO '' AS $f$
DECLARE p jsonb;
BEGIN
 IF NOT petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines)<>1 THEN RETURN false; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.installation_request_services rs WHERE rs.installation_request_id=p_request AND rs.id=(p_lines->0->>'requestServiceId')::uuid AND rs.quantity=(p_lines->0->>'executedQuantity')::numeric AND rs.quantity=(p_lines->0->>'scheduledQuantity')::numeric) THEN RETURN false; END IF;
 IF NOT petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,p_day) THEN RETURN false; END IF;
 p:=petatoe_p0913.preview_expanded_appointment(p_request,p_visit,p_lines,p_day);
 RETURN coalesce(p @> '{"status":"PREVIEW_ONLY","serviceLines":1,"stockLines":0,"writeAttempts":0,"dispatchAllowed":false,"financialApproved":false}'::jsonb AND (p->'itemBasis'->0->>'expectedType')='2' AND p->'itemBasis'->0->'stock'='false'::jsonb AND EXISTS(SELECT 1 FROM public.installation_requests r WHERE r.id=p_request AND r.final_amount=(p->>'gross')::numeric AND r.total_services_amount=(p->>'net')::numeric AND r.tax_amount=(p->>'vat')::numeric),false);
EXCEPTION WHEN OTHERS THEN RETURN false;
END $f$;
CREATE FUNCTION petatoe_p0913.service_only_stock_expiry(p_revision bigint)
RETURNS timestamptz LANGUAGE sql STABLE SET search_path TO '' AS $f$
 SELECT max(b.expires_at) FROM petatoe_p0913.expanded_stock_admin_baseline b
 WHERE b.settings_revision=p_revision AND b.observed_at<=statement_timestamp() AND b.expires_at>statement_timestamp()+interval '2 minutes' AND b.expires_at<=b.observed_at+interval '15 minutes'
 AND b.evidence_sha256=encode(sha256(convert_to(jsonb_build_object('revision',b.settings_revision,'identity',b.username_sha256,'stores',b.stores,'observedAt',b.observed_at)::text,'UTF8')),'hex')
 AND EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline t WHERE t.branch_id=1 AND t.staff_id=3 AND t.role_id=4 AND t.settings_revision=p_revision AND t.username_sha256=b.username_sha256)
$f$;
REVOKE ALL ON FUNCTION petatoe_p0913.service_only_scope_safe(uuid,uuid),petatoe_p0913.service_only_candidate(uuid,uuid,jsonb,date),petatoe_p0913.service_only_stock_expiry(bigint) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_candidate(p_request uuid, p_visit uuid, p_lines jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE v public.installation_execution_visits%ROWTYPE; day date; line jsonb;
BEGIN
 SELECT * INTO v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request;
 IF NOT FOUND OR v.status IS DISTINCT FROM 'بانتظار التأكيد' THEN RETURN false; END IF;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF day IS DISTINCT FROM (statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request) THEN RETURN false; END IF;
 IF petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF petatoe_p0913.expanded_dispatch_active((SELECT revision FROM public.daftra_integration_settings WHERE singleton)) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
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

 RETURN true;
EXCEPTION WHEN OTHERS THEN RETURN false;
END $function$;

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
 WHERE t.branch_id=1 AND t.settings_revision=s.revision AND t.expires_at>clock_timestamp() AND t.observed_at>clock_timestamp()-interval '15 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb;
 IF exp IS NULL OR exp<=clock_timestamp()+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 prior_sub:=current_setting('request.jwt.claim.sub',true);prior_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_visit_ids,p_lines);
 PERFORM set_config('request.jwt.claim.sub',coalesce(prior_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(prior_claims,''),true);
 IF b->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR b->>'scopeSha256' IS NULL OR b->>'revision' IS DISTINCT FROM p_revision::text THEN RAISE EXCEPTION 'CONTROLLED_SCOPE_HOLD'; END IF;
 IF petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=3;
 ELSIF petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,day) THEN
  stock_exp:=petatoe_p0913.service_only_stock_expiry(p_revision);
  IF stock_exp IS NULL THEN RAISE EXCEPTION 'P0925_SERVICE_STOCK_COVERAGE_HOLD'; END IF;
  exp:=least(exp,stock_exp);
  plan_version:=2;only_service:=true;
 ELSIF petatoe_p0913.expanded_dispatch_active(p_revision) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=2;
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
 authorized_now:=clock_timestamp();
 exp:=least(exp,authorized_now+interval '15 minutes');
 IF exp<=authorized_now+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
 VALUES(true,p_request,p_visit,p_actor,p_revision,b->>'scopeSha256',day,authorized_now,exp,plan_version,only_service)
 ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,plan_schema_version=excluded.plan_schema_version,service_only=excluded.service_only;
 RETURN jsonb_build_object('scopeAuthorized',true,'mode','manual','requestId',p_request,'visitId',p_visit,'expiresAt',exp,'dispatchAllowed',false);
END $function$;

CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_scope_allowed(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_scope text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision
 WHERE c.singleton AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) AND c.actor_id=p_actor AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.settings_revision=p_revision AND c.scope_sha256=p_scope
 AND (c.plan_schema_version IN (1,3) OR (c.plan_schema_version=2 AND ((c.service_only AND petatoe_p0913.service_only_scope_safe(p_request,p_visit)) OR (NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision)))))
 AND c.execution_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND c.expires_at>clock_timestamp()
 AND EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=p_actor AND p.is_active AND p.role='super_admin'))
$function$;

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
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2) THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.service_only AND petatoe_p0913.service_only_scope_safe(p_request,p_visit)) AND NOT petatoe_p0913.expanded_dispatch_active(s.revision) THEN RAISE EXCEPTION 'P0919F_EXPANDED_DISABLED'; END IF;
  frozen:=frozen||jsonb_build_object('planSchemaVersion',2);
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
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.actor_id=uid AND c.scope_sha256=p_expected_scope_sha256 AND c.service_only) AND (plan->>'schemaVersion' IS DISTINCT FROM '2' OR jsonb_array_length(plan->'intent'->'lines')<>1 OR plan->'intent'->'lines'->0->'stock' IS DISTINCT FROM 'false'::jsonb OR plan->'intent'->'lines'->0->>'expectedType' IS DISTINCT FROM '2') THEN RAISE EXCEPTION 'P0925_SERVICE_PLAN_HOLD'; END IF;
 IF plan->>'issueRequestId' IS DISTINCT FROM req_id::text OR plan->>'requestId' IS DISTINCT FROM p_request::text OR plan->>'snapshotSha256' IS DISTINCT FROM encode(sha256(convert_to(frozen::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_PLAN_INTEGRITY'; END IF;
 RETURN jsonb_build_object('id',req_id,'replay',false,'dispatchAllowed',false,'planPrepared',true);
END $function$;

CREATE OR REPLACE FUNCTION public.daftra_p0915_review_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; active boolean; candidate boolean; fresh boolean; eligible boolean;
BEGIN
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 active:=petatoe_p0913.controlled_mode_active((b->>'revision')::bigint);
 candidate:=active AND b->'scopeReady'='true'::jsonb AND petatoe_p0913.controlled_candidate(p_request,p_visit,p_lines);
 fresh:=petatoe_p0913.controlled_coverage_fresh();
 IF candidate AND petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date) THEN fresh:=fresh AND petatoe_p0913.service_only_stock_expiry((b->>'revision')::bigint) IS NOT NULL; END IF;
 eligible:=candidate AND fresh AND NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp());
 RETURN b||jsonb_build_object('generalEligible',eligible,'controlledEnabled',active,'controlledCandidate',candidate,'coverageFresh',fresh,'expandedPreview',CASE WHEN b->'scopeReady'='true'::jsonb THEN petatoe_p0913.preview_expanded_appointment(p_request,p_visit,p_lines,(b->>'executionDate')::date) ELSE jsonb_build_object('status','HOLD','reason','P0919_SCOPE_HOLD','dispatchAllowed',false,'financialApproved',false,'writeAttempts',0) END);
END $function$;
