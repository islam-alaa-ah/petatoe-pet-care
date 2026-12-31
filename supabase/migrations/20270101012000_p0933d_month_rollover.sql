DO $guard$ BEGIN
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'ROLLOVER_ACTIVE_OPERATION_HOLD';END IF;
 IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='petatoe_p0913' AND p.proname='authorize_controlled_live') IS DISTINCT FROM '2384d03e6f2f4bb0e276e9489f144781' THEN RAISE EXCEPTION 'ROLLOVER_BASELINE_CHANGED: authorize_controlled_live';END IF;
 IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='petatoe_p0913' AND p.proname='controlled_candidate') IS DISTINCT FROM '8c55f9cdefd1fd164be7b462b52d2302' THEN RAISE EXCEPTION 'ROLLOVER_BASELINE_CHANGED: controlled_candidate';END IF;
 IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='petatoe_p0913' AND p.proname='controlled_scope_allowed') IS DISTINCT FROM 'bc2d8e253ce55176411bfebf0d446280' THEN RAISE EXCEPTION 'ROLLOVER_BASELINE_CHANGED: controlled_scope_allowed';END IF;
 IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='petatoe_p0913' AND p.proname='controlled_shared_scope_p0932f') IS DISTINCT FROM '2efab91fd48500f250d1bf5d997711d1' THEN RAISE EXCEPTION 'ROLLOVER_BASELINE_CHANGED: controlled_shared_scope_p0932f';END IF;
 IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='daftra_p0915_review_handoff') IS DISTINCT FROM '0f8df4232dc7efe8b758cb8c0ad47a43' THEN RAISE EXCEPTION 'ROLLOVER_BASELINE_CHANGED: daftra_p0915_review_handoff';END IF;
 IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='petatoe_p0913' AND p.proname='p10_collection_plan_original') IS DISTINCT FROM 'bb66431ee9fd78fd58faf049defff6f1' THEN RAISE EXCEPTION 'ROLLOVER_BASELINE_CHANGED: p10_collection_plan_original';END IF;
 IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='petatoe_p0913' AND p.proname='prepare_general_issue_request') IS DISTINCT FROM 'f72c0d546349f99d86305a25082a21de' THEN RAISE EXCEPTION 'ROLLOVER_BASELINE_CHANGED: prepare_general_issue_request';END IF;
 IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='petatoe_p0913' AND p.proname='renew_unsent_invoice_day') IS DISTINCT FROM '6755c50b21bb4cf7141ab3c815917eb9' THEN RAISE EXCEPTION 'ROLLOVER_BASELINE_CHANGED: renew_unsent_invoice_day';END IF;
 IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='petatoe_p0913' AND p.proname='renew_unsent_invoice_scope') IS DISTINCT FROM '149a0ec3c7fd2896cc39c69bbba5299d' THEN RAISE EXCEPTION 'ROLLOVER_BASELINE_CHANGED: renew_unsent_invoice_scope';END IF;
END $guard$;
-- Same-month window unchanged. Only ordinary previous-day issuance crosses a month.
CREATE FUNCTION petatoe_p0913.ordinary_invoice_day_allowed(p_request uuid,p_execution date,p_issue date)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $rollover$
 SELECT coalesce(p_execution<=p_issue AND (
 date_trunc('month',p_execution::timestamp)=date_trunc('month',p_issue::timestamp)
 OR (p_execution=p_issue-1 AND p_request IS NOT NULL
 AND petatoe_p0913.correction_open_cycle(p_request) IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.request_id=p_request))),false);
$rollover$;
REVOKE ALL ON FUNCTION petatoe_p0913.ordinary_invoice_day_allowed(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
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
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR (day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND NOT ((petatoe_p0913.expanded_dispatch_active(p_revision) AND day IS NOT NULL AND day<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.ordinary_invoice_day_allowed(p_request,day,(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day)) OR petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor))) THEN RAISE EXCEPTION 'CONTROLLED_DATE_OR_STATUS_HOLD'; END IF;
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
 ELSIF petatoe_p0913.expanded_dispatch_active(p_revision) AND day IS NOT NULL AND day<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.ordinary_invoice_day_allowed(p_request,day,(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN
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
 IF petatoe_p0913.correction_active_finance(p_request) THEN RETURN false; END IF;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN RETURN petatoe_p0913.expanded_dispatch_active((SELECT revision FROM public.daftra_integration_settings WHERE singleton)) AND day IS NOT NULL AND day<=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',statement_timestamp() AT TIME ZONE 'Asia/Riyadh') AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day);END IF;
 IF petatoe_p0913.preissue_receipt_floor(p_request)>0 THEN RETURN petatoe_p0913.expanded_dispatch_active((SELECT revision FROM public.daftra_integration_settings WHERE singleton)) AND day IS NOT NULL AND day<=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.ordinary_invoice_day_allowed(p_request,day,(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day);END IF;
 IF petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF petatoe_p0913.expanded_dispatch_active((SELECT revision FROM public.daftra_integration_settings WHERE singleton)) AND day IS NOT NULL AND day<=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.ordinary_invoice_day_allowed(p_request,day,(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF day IS DISTINCT FROM (statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RETURN false; END IF;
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

CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_scope_allowed(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_scope text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision
 WHERE c.singleton AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) AND c.actor_id=p_actor AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.settings_revision=p_revision AND c.scope_sha256=p_scope
 AND (c.plan_schema_version IN (1,3) OR (c.plan_schema_version=2 AND ((c.service_only AND (petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR (petatoe_p0913.multi_service_scope_safe(p_request,p_visit) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor AND a.execution_date=c.execution_date)))) OR (NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision)))))
 AND (c.execution_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR (c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision) AND c.execution_date<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.ordinary_invoice_day_allowed(p_request,c.execution_date,(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) AND (c.authorized_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) OR (c.service_only AND c.plan_schema_version=2 AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor AND a.execution_date=c.execution_date AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date))) AND c.expires_at>clock_timestamp()
 AND petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit))
$function$;

CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_shared_scope_p0932f(p_actor uuid, p_authorizer uuid, p_request uuid, p_visit uuid, p_revision bigint, p_scope text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision
 WHERE c.singleton AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) AND c.actor_id=p_authorizer AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.settings_revision=p_revision AND c.scope_sha256=p_scope
 AND (c.plan_schema_version IN (1,3) OR (c.plan_schema_version=2 AND ((c.service_only AND (petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR (petatoe_p0913.multi_service_scope_safe(p_request,p_visit) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_authorizer AND a.execution_date=c.execution_date)))) OR (NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision)))))
 AND (c.execution_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR (c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision) AND c.execution_date<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.ordinary_invoice_day_allowed(p_request,c.execution_date,(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) AND (c.authorized_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) OR (c.service_only AND c.plan_schema_version=2 AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_authorizer AND a.execution_date=c.execution_date AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date))) AND c.expires_at>clock_timestamp()
 AND petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit))
$function$;

CREATE OR REPLACE FUNCTION public.daftra_p0915_review_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; active boolean; candidate boolean; expanded_financial boolean; fresh boolean; eligible boolean; job petatoe_p0913.evidence_job%rowtype; refresh_state text:='idle';
BEGIN
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 active:=petatoe_p0913.controlled_mode_active((b->>'revision')::bigint);
 candidate:=active AND b->'scopeReady'='true'::jsonb AND petatoe_p0913.controlled_candidate(p_request,p_visit,p_lines);
 expanded_financial:=candidate AND petatoe_p0913.expanded_dispatch_active((b->>'revision')::bigint) AND (b->>'executionDate')::date<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.ordinary_invoice_day_allowed(p_request,(b->>'executionDate')::date,(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date) AND NOT petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date);
 fresh:=petatoe_p0913.controlled_coverage_fresh();
 IF candidate AND NOT coalesce(expanded_financial,false) AND (petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date) OR petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date)) THEN fresh:=fresh AND petatoe_p0913.service_only_stock_expiry((b->>'revision')::bigint) IS NOT NULL; END IF;
 eligible:=candidate AND fresh AND NOT petatoe_p0913.invoice_queue_blocks(p_request,(b->>'revision')::bigint,expanded_financial) AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp());
 -- The read-only background job never confirms or issues a document.
 IF active AND b->'scopeReady'='true'::jsonb AND NOT eligible AND
   (NOT fresh OR (NOT coalesce(expanded_financial,false) AND jsonb_array_length(p_lines)>1 AND petatoe_p0913.service_only_stock_expiry((b->>'revision')::bigint) IS NULL))
   AND NOT EXISTS(SELECT FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN
  BEGIN
   SELECT * INTO STRICT job FROM petatoe_p0913.evidence_job WHERE singleton FOR UPDATE NOWAIT;
   IF job.enabled THEN
    PERFORM petatoe_p0913.evidence_tick();
    SELECT * INTO STRICT job FROM petatoe_p0913.evidence_job WHERE singleton;
    IF job.result IN ('queued','reading') AND job.sent_at>clock_timestamp()-interval '110 seconds' THEN
     refresh_state:='pending';
    ELSE
     refresh_state:='hold';
    END IF;
   ELSE refresh_state:='hold'; END IF;
  EXCEPTION WHEN lock_not_available THEN refresh_state:='pending';
   WHEN OTHERS THEN refresh_state:='hold';
  END;
 END IF;
 RETURN b||jsonb_build_object('evidenceRefresh',refresh_state,'generalEligible',eligible,'controlledEnabled',active,'controlledCandidate',candidate,'coverageFresh',fresh,'expandedPreview',CASE WHEN b->'scopeReady'='true'::jsonb THEN CASE WHEN NOT coalesce(expanded_financial,false) AND petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date) THEN petatoe_p0913.preview_multi_service_appointment(p_request,p_visit,p_lines,(b->>'executionDate')::date) ELSE petatoe_p0913.preview_expanded_appointment(p_request,p_visit,p_lines,(b->>'executionDate')::date) END ELSE jsonb_build_object('status','HOLD','reason','P0919_SCOPE_HOLD','dispatchAllowed',false,'financialApproved',false,'writeAttempts',0) END);
END $function$;

CREATE OR REPLACE FUNCTION petatoe_p0913.p10_collection_plan_original(p_issue uuid, p_request uuid, p_visit uuid, p_visits uuid[], s jsonb, p_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE x jsonb; c record; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; src bigint; dst bigint; route_name text; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid; unit_basis jsonb; stock boolean; issue_day date; amounts jsonb; discount numeric; gross numeric; net numeric; paid numeric:=0; pay_date date; payments jsonb:='[]'; receipt_ids jsonb; seen bigint[]:='{}';
BEGIN
 IF p_hash IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR s->>'planSchemaVersion' IS DISTINCT FROM '2' OR s->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 20 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')>20 THEN RAISE EXCEPTION 'P0928_COLLECTION_PLAN_HOLD';END IF;
 day:=(s->>'executionDate')::date;issue_day:=(s->>'issueDate')::date;
 IF day IS NULL OR issue_day IS NULL OR issue_day<day OR (date_trunc('month',issue_day::timestamp)<>date_trunc('month',day::timestamp) AND (issue_day<>day+1 OR EXISTS(SELECT 1 FROM public.p10_contract_sessions cs WHERE cs.request_id=p_request))) THEN RAISE EXCEPTION 'P0928_COLLECTION_DATE_HOLD';END IF;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ids FROM unnest(p_visits) v;
 IF coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR cardinality(ids) IS DISTINCT FROM cardinality(p_visits) OR NOT p_visit=ANY(ids) THEN RAISE EXCEPTION 'P0919F_VISITS'; END IF;
 SELECT d.daftra_id INTO STRICT customer FROM public.daftra_customer_links d WHERE d.crm_id=(s->>'customerId')::uuid AND d.branch_id=1;
 SELECT d.daftra_id,a.name INTO STRICT src,route_name FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 AND d.crm_active WHERE h.installation_team_id=(s->>'teamId')::uuid AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day);
 dst:=petatoe_p0913.expanded_route_store(src,route_name);
 IF dst IS NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src AND r.store_id<>dst) THEN RAISE EXCEPTION 'P0919F_ROUTE'; END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(s->'lines') LOOP
 SELECT d.daftra_id,d.observation->'production_review' review INTO STRICT c FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(x->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active;
 IF NOT coalesce(c.review @> '{"tax1":1,"vat_rate":15,"tax_included":true,"price_authority":"crm_executed_appointment","catalog_verified":true,"tracking_type":"quantity_only"}'::jsonb,false) OR jsonb_typeof(c.review->'track_stock') IS DISTINCT FROM 'boolean' OR coalesce(c.review->>'type','') NOT IN ('1','2') THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 stock:=(c.review->>'track_stock')::boolean;
 IF stock AND c.review->>'type'<>'1' THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 unit_basis:=petatoe_p0913.approved_base_unit(c.daftra_id);
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.unit_catalog_observation u WHERE u.product_id=c.daftra_id AND (u.observation='no_factor_returned' OR (u.crm_unit_approved AND unit_basis IS NOT NULL))) THEN RAISE EXCEPTION 'P0919F_UNIT'; END IF;
 qty:=(x->>'quantity')::numeric; net_unit:=(x->>'unitPrice')::numeric;
 IF qty IS NULL OR qty NOT BETWEEN 1 AND 999999 OR qty<>trunc(qty) OR net_unit IS NULL OR net_unit NOT BETWEEN .01 AND 10000000 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0919F_LINE_AMOUNT'; END IF;
 gross_unit:=round(net_unit*1.15,2);
 
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00'),'netUnit',to_char(net_unit,'FM999999999999990.00'),'stock',stock,'expectedType',c.review->>'type','approvedUnitBasis',unit_basis));
 END LOOP;
 amounts:=petatoe_p0913.expanded_paid_amounts(lines);lines:=amounts->'lines';gross_total:=(amounts->>'gross')::numeric;
 IF net_total IS DISTINCT FROM (amounts->>'net')::numeric THEN RAISE EXCEPTION 'P0928_COLLECTION_BASE_HOLD';END IF;
 discount:=(s->>'requestDiscount')::numeric;gross:=gross_total-discount;net:=round(gross/1.15,2);
 IF discount IS NULL OR discount<0 OR discount<>round(discount,2) OR gross<=0 OR net<=0 OR gross-net<=0 OR gross-net<>round(gross*15/115,2) OR gross IS DISTINCT FROM (s->>'gross')::numeric OR net IS DISTINCT FROM (s->>'net')::numeric THEN RAISE EXCEPTION 'P0928_COLLECTION_TOTAL_HOLD';END IF;
 FOR receipt IN SELECT value FROM jsonb_array_elements(s->'receipts') ORDER BY (value->>'eventId')::bigint LOOP
  IF coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]{0,14}$' OR (receipt->>'eventId')::bigint=ANY(seen) OR jsonb_typeof(receipt->'visitIds') IS DISTINCT FROM 'array' OR jsonb_array_length(receipt->'visitIds')=0 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(receipt->'visitIds') AS a(vid) WHERE NOT(a.vid::uuid=ANY(ids))) THEN RAISE EXCEPTION 'P0928_COLLECTION_EVENT_HOLD';END IF;
  seen:=array_append(seen,(receipt->>'eventId')::bigint);qty:=(receipt->>'amount')::numeric;pay_date:=((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date;
  IF qty IS NULL OR qty<=0 OR qty<>round(qty,2) OR pay_date IS NULL OR pay_date<day OR pay_date>issue_day THEN RAISE EXCEPTION 'P0928_COLLECTION_EVENT_AMOUNT_DATE_HOLD';END IF;
  IF receipt->>'paymentMethod'='تحويل بنكي' THEN
   IF EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='تحويل بنكي' AND (r.remote_method IS DISTINCT FROM 'bank' OR r.treasury_id IS DISTINCT FROM 2::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_CONFLICT';END IF;
   pr.remote_method:='bank';pr.treasury_id:=2;
  ELSIF receipt->>'paymentMethod'='نقدي' THEN
   IF EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='نقدي' AND (r.remote_method IS DISTINCT FROM 'cash' OR r.treasury_id IS DISTINCT FROM 1::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_CONFLICT';END IF;
   pr.remote_method:='cash';pr.treasury_id:=1;
  ELSE
   IF receipt->>'paymentMethod'='بطاقة / شبكة' AND EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='بطاقة / شبكة' AND (r.remote_method IS DISTINCT FROM 'manual_payment_20' OR r.treasury_id IS DISTINCT FROM 2::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_CONFLICT';END IF;
   SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=CASE WHEN receipt->>'paymentMethod'='بطاقة / شبكة' THEN 'بطاقة' ELSE receipt->>'paymentMethod' END;
   IF pr.remote_method IS DISTINCT FROM 'manual_payment_20' OR pr.treasury_id IS DISTINCT FROM 2::bigint THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_HOLD';END IF;
  END IF;
  paid:=paid+qty;pay:=md5('p090607e:payment:'||p_issue::text||':'||(receipt->>'eventId'))::uuid;
  payments:=payments||jsonb_build_array(jsonb_build_object('eventId',receipt->>'eventId','paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',pay_date::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(qty,'FM999999999999990.00')));
 END LOOP;
 SELECT coalesce(jsonb_agg((a.value->>'eventId')::bigint ORDER BY (a.value->>'eventId')::bigint),'[]'::jsonb) INTO receipt_ids FROM jsonb_array_elements(s->'receipts') AS a(value);
 IF receipt_ids IS DISTINCT FROM s->'receiptEventIds' OR paid>gross OR paid IS DISTINCT FROM (s->>'cumulativeCollectionInformational')::numeric THEN RAISE EXCEPTION 'P0928_COLLECTION_EVIDENCE_TOTAL_HOLD';END IF;
 ref:=substr(petatoe_p0913.correction_invoice_scope(ids,p_issue::text),8);
 RETURN jsonb_build_object('schemaVersion',2,'environment','production','requestId',p_request,'anchorVisitId',p_visit,'issueRequestId',p_issue,'snapshotSha256',p_hash,'intent',jsonb_build_object('roundingContract','EXPANDED_COLLECTION_V4','reference','PETATOE-'||ref,'executionDate',day::text,'issueDate',issue_day::text,'invoiceDate',issue_day::text,'branchId','1','clientId',customer::text,'storeId',dst::text,'sourceId',src::text,'routeName',btrim(route_name),'gross',to_char(gross,'FM999999999999990.00'),'net',to_char(net,'FM999999999999990.00'),'vat',to_char(gross-net,'FM999999999999990.00'),'grossBeforeDiscount',to_char(gross_total,'FM999999999999990.00'),'netBeforeDiscount',to_char(net_total,'FM999999999999990.00'),'vatBeforeDiscount',to_char(gross_total-net_total,'FM999999999999990.00'),'discountKind','fixed_gross_amount','headerDiscount',to_char(discount,'FM999999999999990.00'),'collected',to_char(paid,'FM999999999999990.00'),'outstanding',to_char(gross-paid,'FM999999999999990.00'),'lines',lines),'paymentEvents',payments);
END $function$;

CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_general_issue_request(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); ready jsonb; plan jsonb; s public.daftra_integration_settings%ROWTYPE; r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; prior public.daftra_invoice_issue_requests%ROWTYPE;
 ids uuid[]; after_ids uuid[]; review jsonb; intent_data jsonb; frozen jsonb; line_data jsonb; receipts jsonb; f record; req_id uuid; day date; cname text; collected numeric; multi_issue_date date; expanded_issue_date date; corrected_proof jsonb; op_key text:=nullif(btrim(p_operation_key),'');
BEGIN
 IF uid IS NULL OR petatoe_p0913.invoice_visit_p0932c(uid,p_request,p_visit) IS NOT TRUE OR NOT coalesce(public.has_screen_permission('installationCompletion','edit'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','view'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','add'),false) THEN RAISE EXCEPTION 'P090607B_DENIED' USING ERRCODE='42501'; END IF;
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
 SELECT a.issue_date INTO multi_issue_date FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=uid AND a.settings_revision=s.revision AND a.execution_date=day AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.multi_service_scope_safe(p_request,p_visit);
 SELECT (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date INTO expanded_issue_date FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(s.revision) AND day<= (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.ordinary_invoice_day_allowed(p_request,day,(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date);
 IF day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND multi_issue_date IS NULL AND expanded_issue_date IS NULL THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 IF petatoe_p0913.preissue_receipt_floor(p_request)>0 AND petatoe_p0913.correction_open_cycle(p_request) IS NULL THEN
  IF expanded_issue_date IS NULL THEN RAISE EXCEPTION 'P09_PREISSUE_V4_REQUIRED';END IF;
  corrected_proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
  IF coalesce(corrected_proof->>'state','') NOT IN ('verified','uncollected') OR NOT EXISTS(SELECT 1 FROM public.installation_request_collection c WHERE c.installation_request_id=p_request AND c.amount_collected=(corrected_proof->>'total')::numeric) THEN RAISE EXCEPTION 'P09_PREISSUE_FINAL_HISTORY_HOLD';END IF;
 END IF;
 IF petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'P0913_EXISTING_FINANCIAL_SCOPE'; END IF;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN
  IF expanded_issue_date IS NULL THEN RAISE EXCEPTION 'P0929C_V4_REQUIRED';END IF;
  PERFORM petatoe_p0913.correction_record_new_collection(p_request,p_visit,ids,uid);
 END IF;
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('eventId',e.event_id,'amount',e.amount,'paymentMethod',e.payment_method,'collectedAt',e.collected_at,'visitIds',e.visit_ids) ORDER BY e.event_id),'[]'::jsonb) INTO receipts FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request AND e.event_id>petatoe_p0913.correction_receipt_floor(p_request) AND cardinality(e.visit_ids)>0 AND e.visit_ids<@ids;
 IF multi_issue_date IS NOT NULL AND expanded_issue_date IS NULL THEN
  IF petatoe_p0913.reviewed_multi_receipt(p_request,p_visit) IS NULL THEN RAISE EXCEPTION 'P0925H_RECEIPT_HOLD'; END IF;
  receipts:=jsonb_build_array(petatoe_p0913.reviewed_multi_receipt(p_request,p_visit));
 END IF;
 frozen:=jsonb_build_object('requestNumber',r.request_number,'customerId',r.customer_id,'customerName',coalesce(cname,''),'executionDate',day,'teamId',v.installation_team_id,'visitCount',cardinality(ids),'lines',line_data,'net',f.invoice_amount,'gross',f.final_amount_including_tax,'taxRate',r.tax_rate,'requestDiscount',r.discount_amount,'priceBasis','stored_petatoe_unit_price_requires_remote_mapping','cumulativeCollectionInformational',collected,'receiptEventIds',(SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY (x->>'eventId')::bigint),'[]'::jsonb) FROM jsonb_array_elements(receipts) x),'receipts',receipts,'financialApproved',false,'scopeSha256',p_expected_scope_sha256,'modeRevision',s.revision);
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2) THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.service_only AND (petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR (multi_issue_date IS NOT NULL AND petatoe_p0913.multi_service_scope_safe(p_request,p_visit)))) AND NOT petatoe_p0913.expanded_dispatch_active(s.revision) THEN RAISE EXCEPTION 'P0919F_EXPANDED_DISABLED'; END IF;
  frozen:=frozen||jsonb_build_object('planSchemaVersion',2);
  IF expanded_issue_date IS NOT NULL THEN frozen:=frozen||jsonb_build_object('roundingContract','EXPANDED_COLLECTION_V4','issueDate',expanded_issue_date); END IF;
  IF multi_issue_date IS NOT NULL AND expanded_issue_date IS NULL THEN IF NOT petatoe_p0913.multi_service_scope_safe(p_request,p_visit) THEN RAISE EXCEPTION 'P0925F_MULTI_SCOPE_HOLD';END IF; frozen:=frozen||jsonb_build_object('roundingContract','MULTI_SERVICE_EXACT_4DP','issueDate',multi_issue_date); END IF;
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

CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_day(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 eligibility_actor uuid;
 o public.daftra_p0906_operation_ledger%ROWTYPE;
 pending_id uuid;
 reserved_op uuid;
 state jsonb;
 new_snapshot jsonb;
 ready jsonb;
 new_plan jsonb;
 old_day date;
 execution_day date;
 target_day date:=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
 new_sha text;
 deleted integer;
BEGIN
 -- Serialize with authorization, reserve and claim before considering a stale issue.
 PERFORM 1 FROM public.daftra_integration_settings s WHERE s.singleton AND s.revision=p_revision FOR UPDATE;
 IF NOT FOUND OR NOT petatoe_p0913.controlled_mode_active(p_revision)
    OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
    OR NOT petatoe_p0913.controlled_coverage_fresh()
    OR p_observed_at IS NULL OR p_observed_at>clock_timestamp()
    OR p_observed_at<=clock_timestamp()-interval '2 minutes'
    OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline b
       WHERE b.settings_revision=p_revision AND b.observed_at=p_observed_at)
    OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.expires_at>clock_timestamp())
 THEN RETURN NULL; END IF;
 FOR pending_id IN
  SELECT r.id FROM public.daftra_invoice_issue_requests r
  WHERE r.status='awaiting_issue' AND r.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4'
    AND r.snapshot->>'modeRevision'=p_revision::text
    AND (left(r.snapshot->>'executionDate',7)=left(target_day::text,7) OR r.snapshot->>'executionDate'=(target_day-1)::text)
    AND r.snapshot->>'issueDate'<target_day::text
    AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
  ORDER BY r.created_at,r.id
 LOOP
  BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests r WHERE r.id=pending_id FOR UPDATE;
   eligibility_actor:=petatoe_p0913.renewal_eligibility_actor_p0932h(q.request_id,q.visit_ids,q.actor_id);
   old_day:=(q.snapshot->>'issueDate')::date; execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day>old_day OR old_day>=target_day
     OR NOT petatoe_p0913.ordinary_invoice_day_allowed(q.request_id,execution_day,target_day)
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR eligibility_actor IS NULL
     OR petatoe_p0913.invoice_issue_p0932c(eligibility_actor,q.id) IS NOT TRUE
     OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0))
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
     OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id)
   THEN CONTINUE; END IF;

   state:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
   reserved_op:=NULL;
   IF state->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
    IF (state->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND state->>'ledgerState'='reserved'
     AND state->>'ledgerRevision'='0' AND state#>>'{plan,issueRequestId}'=q.id::text
     AND state#>>'{plan,snapshotSha256}'=q.snapshot_sha256) IS NOT TRUE THEN CONTINUE; END IF;
    reserved_op:=(state->>'operationId')::uuid;
    SELECT * INTO STRICT o FROM public.daftra_p0906_operation_ledger WHERE id=reserved_op FOR UPDATE;
    IF o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
    THEN CONTINUE; END IF;
    UPDATE public.daftra_p0906_operation_ledger SET state='cancelled',revision=1,updated_at=clock_timestamp() WHERE id=o.id;
    INSERT INTO public.daftra_p0906_operation_audit(operation_id,revision,event,actor_id,fingerprint)
    VALUES(o.id,1,'cancelled',o.actor_id,o.fingerprint);
    DELETE FROM public.daftra_p0906_operation_visits WHERE operation_id=o.id AND visit_id=ANY(q.visit_ids);
    GET DIAGNOSTICS deleted=ROW_COUNT;
    IF deleted<>cardinality(q.visit_ids) THEN RAISE EXCEPTION 'P0930_RENEW_MEMBERSHIP'; END IF;
   END IF;

   new_snapshot:=jsonb_set(q.snapshot,'{issueDate}',to_jsonb(target_day));
   new_sha:=encode(sha256(convert_to(new_snapshot::text,'UTF8')),'hex');
   UPDATE public.daftra_invoice_issue_requests SET snapshot=new_snapshot,snapshot_sha256=new_sha WHERE id=q.id;
   ready:=petatoe_p0913.read_issue(q.id);
   IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
      OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount'
   THEN RAISE EXCEPTION 'P0930_RENEW_SOURCE_CHANGED'; END IF;
   new_plan:=petatoe_p0913.build_paid_service_plan(q.id);
   IF new_plan#>>'{intent,issueDate}' IS DISTINCT FROM target_day::text
     OR new_plan#>>'{intent,invoiceDate}' IS DISTINCT FROM target_day::text
     OR new_plan->>'snapshotSha256' IS DISTINCT FROM new_sha
     OR new_plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
   THEN RAISE EXCEPTION 'P0930_RENEW_PLAN'; END IF;
   INSERT INTO petatoe_p0913.issue_date_renewals(issue_id,old_issue_date,new_issue_date,old_snapshot_sha256,new_snapshot_sha256,cancelled_operation)
   VALUES(q.id,old_day,target_day,q.snapshot_sha256,new_sha,reserved_op);

   INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
   VALUES(true,q.request_id,q.anchor_visit_id,q.actor_id,p_revision,new_snapshot->>'scopeSha256',execution_day,p_observed_at,p_observed_at+interval '15 minutes',2,false)
   ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,
     actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,
     execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,
     plan_schema_version=2,service_only=false;
   IF petatoe_p0913.controlled_issue_allowed(eligibility_actor,q.id,p_revision) IS NOT TRUE THEN RAISE EXCEPTION 'P0932H_RENEW_DAY_SCOPE_HOLD'; END IF;
   -- Keep q.actor_id as the immutable creator binding; the evidence job is the renewer.
   INSERT INTO petatoe_p0913.issue_scope_renewal_audit_p0932h(issue_id,creator_actor_id,eligibility_actor_id,settings_revision,observed_at,renewal_kind,snapshot_sha256)
   VALUES(q.id,q.actor_id,eligibility_actor,p_revision,p_observed_at,'new_day',new_sha);
   RETURN q.id;
  EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception THEN
   -- Leave this issue unchanged and let other independently valid issues proceed.
   CONTINUE;
  END;
 END LOOP;
 RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_scope(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 eligibility_actor uuid;
 o public.daftra_p0906_operation_ledger%ROWTYPE;
 candidate uuid; state jsonb; ready jsonb; plan jsonb; reserved_id uuid;
 today date:=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
 execution_day date;
BEGIN
 -- Same serialization used by the existing day renewal and dispatch.
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton AND revision=p_revision FOR UPDATE;
 IF NOT FOUND OR NOT petatoe_p0913.controlled_mode_active(p_revision)
 OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled)
 OR NOT petatoe_p0913.controlled_coverage_fresh()
 OR p_observed_at IS NULL OR p_observed_at>clock_timestamp() OR p_observed_at<=clock_timestamp()-interval '2 minutes'
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline b WHERE b.settings_revision=p_revision AND b.observed_at=p_observed_at)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RETURN NULL; END IF;
 FOR candidate IN
   SELECT r.id FROM public.daftra_invoice_issue_requests r
   WHERE r.status='awaiting_issue' AND r.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4'
     AND r.snapshot->>'modeRevision'=p_revision::text AND r.snapshot->>'planSchemaVersion'='2'
     AND r.snapshot->>'issueDate'=today::text AND (left(r.snapshot->>'executionDate',7)=left(today::text,7) OR r.snapshot->>'executionDate'=(today-1)::text)
     AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
   ORDER BY r.created_at,r.id
 LOOP
 BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=candidate FOR UPDATE;
   eligibility_actor:=petatoe_p0913.renewal_eligibility_actor_p0932h(q.request_id,q.visit_ids,q.actor_id);
   execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day IS NULL OR execution_day>today
     OR NOT petatoe_p0913.ordinary_invoice_day_allowed(q.request_id,execution_day,today)
     OR q.snapshot->>'issueDate' IS DISTINCT FROM today::text
     OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2'
     OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
     OR coalesce(q.snapshot->>'scopeSha256','') !~ '^[a-f0-9]{64}$'
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR eligibility_actor IS NULL
     OR petatoe_p0913.invoice_issue_p0932c(eligibility_actor,q.id) IS NOT TRUE
     OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0))
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
     OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id)
   THEN CONTINUE; END IF;
   state:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
   reserved_id:=NULL;
   IF state->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
     IF (state->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND state->>'ledgerState'='reserved'
       AND state->>'ledgerRevision'='0' AND state#>>'{plan,issueRequestId}'=q.id::text
       AND state#>>'{plan,snapshotSha256}'=q.snapshot_sha256) IS NOT TRUE THEN CONTINUE; END IF;
     reserved_id:=(state->>'operationId')::uuid;
     SELECT * INTO STRICT o FROM public.daftra_p0906_operation_ledger WHERE id=reserved_id FOR UPDATE;
     IF o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
       OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
     THEN CONTINUE; END IF;
   END IF;
   ready:=petatoe_p0913.read_issue(q.id);
   IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
     OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount' THEN CONTINUE; END IF;
   plan:=petatoe_p0913.build_paid_service_plan(q.id);
   IF plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256
     OR plan#>>'{intent,issueDate}' IS DISTINCT FROM today::text OR plan#>>'{intent,invoiceDate}' IS DISTINCT FROM today::text
     OR plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR (reserved_id IS NOT NULL AND plan IS DISTINCT FROM o.plan)
   THEN CONTINUE; END IF;
   INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
   VALUES(true,q.request_id,q.anchor_visit_id,q.actor_id,p_revision,q.snapshot->>'scopeSha256',execution_day,p_observed_at,p_observed_at+interval '15 minutes',2,false)
   ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,plan_schema_version=2,service_only=false;
   IF petatoe_p0913.controlled_issue_allowed(eligibility_actor,q.id,p_revision) IS NOT TRUE THEN RAISE EXCEPTION 'P09_RENEW_SCOPE_VERIFY_HOLD'; END IF;
   -- Keep q.actor_id as the immutable creator binding; the evidence job is the renewer.
   INSERT INTO petatoe_p0913.issue_scope_renewal_audit_p0932h(issue_id,creator_actor_id,eligibility_actor_id,settings_revision,observed_at,renewal_kind,snapshot_sha256)
   VALUES(q.id,q.actor_id,eligibility_actor,p_revision,p_observed_at,'same_day',q.snapshot_sha256);
   RETURN q.id;
 EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception OR no_data_found OR too_many_rows THEN CONTINUE;
 END;
 END LOOP;
 RETURN NULL;
END
$function$;
