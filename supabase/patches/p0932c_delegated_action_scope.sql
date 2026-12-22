-- P09.32C scoped delegation, same operation owner; no financial test writes.
DO $check$ BEGIN
IF replace(pg_get_functiondef('petatoe_p0913.authorize_controlled_live(uuid,uuid,uuid,bigint,uuid[],jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base0$CREATE OR REPLACE FUNCTION petatoe_p0913.authorize_controlled_live(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_visit_ids uuid[], p_lines jsonb)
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
$base0$ THEN RAISE EXCEPTION 'P0932C_BASELINE_0'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.claim_reserved(uuid,uuid,uuid,text,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base1$CREATE OR REPLACE FUNCTION petatoe_p0913.claim_reserved(p_issue uuid, p_actor uuid, p_operation uuid, p_fingerprint text, p_revision bigint)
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
 IF (expected_plan->>'schemaVersion'='3' OR expected_plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4')) AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
 IF l.kind<>'invoice' OR l.state<>'reserved' OR l.revision<>0 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR l.plan IS DISTINCT FROM expected_plan THEN RAISE EXCEPTION 'P0913_LEDGER'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim WHERE operation_id=l.id OR issue_id=q.id) THEN RAISE EXCEPTION 'P0913_NO_REPLAY'; END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,0,l.fingerprint,p_actor,'claim');
 INSERT INTO petatoe_p0913.dispatch_claim(operation_id,issue_id,actor_id,fingerprint,settings_revision) VALUES(l.id,q.id,p_actor,l.fingerprint,p_revision) RETURNING * INTO a;
 RETURN jsonb_build_object('operationId',a.operation_id,'ticket',a.ticket,'fingerprint',a.fingerprint,'state','sent_unknown','dispatchAllowed',false,'consumeRequired',true);
END $function$
$base1$ THEN RAISE EXCEPTION 'P0932C_BASELINE_1'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.consume_ticket(uuid,uuid,uuid,uuid,text,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base2$CREATE OR REPLACE FUNCTION petatoe_p0913.consume_ticket(p_issue uuid, p_operation uuid, p_actor uuid, p_ticket uuid, p_fingerprint text, p_revision bigint)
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
 IF l.kind<>'invoice' OR l.state<>'sent_unknown' OR l.revision<>1 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR coalesce(l.plan#>>'{intent,issueDate}',l.plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_SCOPE_CHANGED'; END IF;
 IF (l.plan->>'schemaVersion'='3' OR l.plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4')) AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
 verified:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF verified->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR verified->>'operationId' IS DISTINCT FROM l.id::text OR verified->>'fingerprint' IS DISTINCT FROM l.fingerprint THEN RAISE EXCEPTION 'P0913_PLAN_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 UPDATE petatoe_p0913.dispatch_claim SET consumed_at=clock_timestamp() WHERE operation_id=p_operation AND consumed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 RETURN jsonb_build_object('consumed',true,'operationId',l.id,'fingerprint',l.fingerprint,'plan',l.plan);
END $function$
$base2$ THEN RAISE EXCEPTION 'P0932C_BASELINE_2'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.controlled_scope_allowed(uuid,uuid,uuid,bigint,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $base3$CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_scope_allowed(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_scope text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision
 WHERE c.singleton AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) AND c.actor_id=p_actor AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.settings_revision=p_revision AND c.scope_sha256=p_scope
 AND (c.plan_schema_version IN (1,3) OR (c.plan_schema_version=2 AND ((c.service_only AND (petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR (petatoe_p0913.multi_service_scope_safe(p_request,p_visit) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor AND a.execution_date=c.execution_date)))) OR (NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision)))))
 AND (c.execution_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR (c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision) AND c.execution_date<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',c.execution_date::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND (c.authorized_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) OR (c.service_only AND c.plan_schema_version=2 AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor AND a.execution_date=c.execution_date AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date))) AND c.expires_at>clock_timestamp()
 AND EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=p_actor AND p.is_active AND p.role='super_admin'))
$function$
$base3$ THEN RAISE EXCEPTION 'P0932C_BASELINE_3'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.customer_operation_step_direct(uuid,text,text,bigint,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base4$CREATE OR REPLACE FUNCTION petatoe_p0913.customer_operation_step_direct(p_approval uuid, p_action text, p_fresh_coverage text DEFAULT NULL::text, p_remote_id bigint DEFAULT NULL::bigint, p_remote jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE a petatoe_p0913.customer_operation_approval%ROWTYPE; o petatoe_p0913.customer_operation_ledger%ROWTYPE;
 s public.daftra_integration_settings%ROWTYPE; ident jsonb; identity_hash text; remote_hash text; phone_hash text; rn text; rp text; rs text; existing bigint;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('reserve','claim','verify','link') THEN RAISE EXCEPTION 'CUSTOMER_ACTION_HOLD'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT * INTO STRICT a FROM petatoe_p0913.customer_operation_approval WHERE approval_id=p_approval FOR UPDATE;
 -- Only the server-side direct-read wrappers call this private helper.
 IF s.requested_mode<>'manual' OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'CUSTOMER_LIVE_HOLD'; END IF;
 IF a.settings_revision<>s.revision OR a.observed_at>clock_timestamp() OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=a.actor_id AND is_active AND role='super_admin' FOR SHARE) THEN RAISE EXCEPTION 'CUSTOMER_APPROVAL_HOLD'; END IF;
 IF p_action IN ('reserve','claim','verify') AND coalesce(p_fresh_coverage,'') !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'CUSTOMER_COVERAGE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||a.crm_id::text,0)) THEN RAISE EXCEPTION 'CUSTOMER_BUSY'; END IF;
 PERFORM 1 FROM public.installation_requests WHERE id=a.request_id AND customer_id=a.crm_id FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_REQUEST_HOLD'; END IF;
 PERFORM 1 FROM public.installation_execution_visits WHERE id=a.visit_id AND installation_request_id=a.request_id AND status='بانتظار التأكيد' AND completed_at IS NOT NULL AND confirmed_at IS NULL AND (completed_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date FOR SHARE;
 IF NOT FOUND OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=a.request_id) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=a.request_id) THEN RAISE EXCEPTION 'CUSTOMER_VISIT_HOLD'; END IF;
 PERFORM 1 FROM public.customers WHERE id=a.crm_id FOR SHARE;
 ident:=petatoe_p0913.customer_operation_identity(a.crm_id);
 identity_hash:=encode(sha256(convert_to(ident::text,'UTF8')),'hex');
 IF identity_hash IS DISTINCT FROM a.identity_sha256 THEN RAISE EXCEPTION 'CUSTOMER_IDENTITY_CHANGED'; END IF;
 LOCK TABLE public.daftra_customer_links IN SHARE ROW EXCLUSIVE MODE;
 SELECT daftra_id INTO existing FROM public.daftra_customer_links WHERE crm_id=a.crm_id;
 SELECT * INTO o FROM petatoe_p0913.customer_operation_ledger WHERE crm_id=a.crm_id FOR UPDATE;
 IF FOUND AND ROW(o.request_id,o.visit_id,o.actor_id,o.settings_revision,o.identity_sha256,o.independent_coverage_sha256,o.observed_at,o.expires_at,o.action_kind) IS DISTINCT FROM ROW(a.request_id,a.visit_id,a.actor_id,a.settings_revision,a.identity_sha256,a.coverage_sha256,a.observed_at,a.expires_at,a.action_kind) THEN RAISE EXCEPTION 'CUSTOMER_LEDGER_SCOPE_HOLD'; END IF;
 IF o.state='linked' AND existing=o.remote_id AND p_action='link' THEN RETURN jsonb_build_object('state','linked','replay',true,'operationId',o.operation_id,'dispatchAllowed',false); END IF;
 IF existing IS NOT NULL THEN RAISE EXCEPTION 'CUSTOMER_LINK_EXISTS'; END IF;
 IF p_action='reserve' THEN
  IF p_fresh_coverage IS DISTINCT FROM a.coverage_sha256 OR p_remote_id IS NOT NULL OR p_remote IS NOT NULL OR o.operation_id IS NOT NULL THEN RAISE EXCEPTION 'CUSTOMER_RESERVE_HOLD'; END IF;
  INSERT INTO petatoe_p0913.customer_operation_ledger(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,independent_coverage_sha256,observed_at,expires_at,action_kind)
   VALUES(a.crm_id,a.request_id,a.visit_id,a.actor_id,a.settings_revision,a.identity_sha256,a.coverage_sha256,a.observed_at,a.expires_at,a.action_kind) RETURNING * INTO o;
  FOR phone_hash IN SELECT DISTINCT encode(sha256(convert_to(v,'UTF8')),'hex') FROM unnest(ARRAY[ident->>'primary',ident->>'secondary']) v WHERE v IS NOT NULL ORDER BY 1 LOOP
   INSERT INTO petatoe_p0913.customer_operation_phone_claims(phone_sha256,operation_id) VALUES(phone_hash,o.operation_id);
  END LOOP;
 ELSIF p_action='claim' THEN
  IF o.state IS DISTINCT FROM 'reserved' OR a.action_kind<>'create' OR p_fresh_coverage IS DISTINCT FROM a.coverage_sha256 OR p_remote_id IS NOT NULL OR p_remote IS NOT NULL THEN RAISE EXCEPTION 'CUSTOMER_CLAIM_HOLD'; END IF;
  UPDATE petatoe_p0913.customer_operation_ledger SET state='create_unknown',claimed_at=clock_timestamp() WHERE operation_id=o.operation_id RETURNING * INTO o;
 ELSIF p_action='verify' THEN
  IF NOT coalesce((o.state='create_unknown' AND a.action_kind='create') OR (o.state='reserved' AND a.action_kind='match' AND p_remote_id=a.expected_remote_id AND p_fresh_coverage=a.coverage_sha256),false)
   OR p_remote_id IS NULL OR p_remote_id<1 OR p_remote_id>9007199254740991 OR jsonb_typeof(p_remote) IS DISTINCT FROM 'object'
   OR p_remote->>'id' IS DISTINCT FROM p_remote_id::text OR p_remote->>'branch_id' IS DISTINCT FROM '1' OR p_remote->>'suspend' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'CUSTOMER_VERIFY_HOLD'; END IF;
  rn:=lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g'));
  rp:=petatoe_p0913.customer_operation_phone(p_remote->>'phone1');rs:=petatoe_p0913.customer_operation_phone(p_remote->>'phone2');
  IF rn IS DISTINCT FROM ident->>'name' OR NOT coalesce((ident->>'primary') IN (rp,rs),false)
   OR ((ident->>'secondary') IS NOT NULL AND NOT coalesce((ident->>'secondary') IN (rp,rs),false))
   OR EXISTS(SELECT 1 FROM public.daftra_customer_links WHERE daftra_id=p_remote_id) THEN RAISE EXCEPTION 'CUSTOMER_REMOTE_IDENTITY_HOLD'; END IF;
  remote_hash:=encode(sha256(convert_to(p_remote::text,'UTF8')),'hex');
  UPDATE petatoe_p0913.customer_operation_ledger SET state='verified',remote_id=p_remote_id,remote_evidence_sha256=remote_hash,verified_at=clock_timestamp() WHERE operation_id=o.operation_id RETURNING * INTO o;
 ELSE
  IF o.state IS DISTINCT FROM 'verified' OR p_remote_id IS DISTINCT FROM o.remote_id OR p_remote IS NULL OR encode(sha256(convert_to(p_remote::text,'UTF8')),'hex') IS DISTINCT FROM o.remote_evidence_sha256 OR EXISTS(SELECT 1 FROM public.daftra_customer_links WHERE daftra_id=o.remote_id) THEN RAISE EXCEPTION 'CUSTOMER_LINK_HOLD'; END IF;
  INSERT INTO public.daftra_customer_links(crm_id,daftra_id,branch_id,linked_by,review_fingerprint) VALUES(a.crm_id,o.remote_id,1,a.actor_id,o.remote_evidence_sha256);
  UPDATE petatoe_p0913.customer_operation_ledger SET state='linked',linked_at=clock_timestamp() WHERE operation_id=o.operation_id RETURNING * INTO o;
 END IF;
 RETURN jsonb_build_object('state',o.state,'operationId',o.operation_id,'replay',false,'dispatchAllowed',false);
END $function$
$base4$ THEN RAISE EXCEPTION 'P0932C_BASELINE_4'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.finalize_verified_collection(uuid,uuid,uuid,bigint,text,bigint,text,bigint,bigint,bigint,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base5$CREATE OR REPLACE FUNCTION petatoe_p0913.finalize_verified_collection(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE;
 e petatoe_p12.finalization_evidence%ROWTYPE; snap jsonb; ready jsonb; intent jsonb; pay jsonb;
 canon uuid; customer uuid; created jsonb; local_id uuid; old_sub text; old_claims text;
 settings_mode text; a public.sales_invoices%ROWTYPE;
BEGIN
 IF p_issue IS NULL OR p_actor IS NULL OR p_operation IS NULL OR current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_FINALIZE_INPUT'; END IF;
 SELECT requested_mode INTO STRICT settings_mode FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 snap:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF l.kind<>'invoice' OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint
 OR snap->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR snap->>'operationId' IS DISTINCT FROM l.id::text
 OR snap->>'fingerprint' IS DISTINCT FROM l.fingerprint OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text
 OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 OR l.plan->>'requestId' IS DISTINCT FROM q.request_id::text OR l.plan->>'anchorVisitId' IS DISTINCT FROM q.anchor_visit_id::text
 THEN RAISE EXCEPTION 'P0913_FINALIZE_SCOPE'; END IF;
 IF q.status='complete' THEN RAISE EXCEPTION 'P0928_COLLECTION_REPLAY_USE_STATUS';END IF;
 IF q.status<>'awaiting_issue' OR l.state<>'remote_verified' OR l.revision IS DISTINCT FROM p_revision OR l.remote_id IS DISTINCT FROM p_remote_invoice
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LEDGER_HOLD'; END IF;
 -- The only caller is an owner-only future trusted adapter. This proof contract is NOT remote proof by itself.
 IF p_remote_invoice IS NULL OR p_remote_invoice<=0 OR p_remote_payment IS NOT NULL OR p_payment_journal IS NOT NULL OR p_invoice_journal IS NULL OR p_invoice_journal<=0 OR p_invoice_number IS NULL OR p_invoice_number !~ '^[A-Za-z0-9/_-]{1,64}$' OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,'remoteInvoice',p_remote_invoice,'invoiceNumber',p_invoice_number,'invoiceJournal',p_invoice_journal,'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true,'accountMappingVerified',true,'taxDetailMatch',true,'issueDateVerified',true)) IS NOT TRUE THEN RAISE EXCEPTION 'P0928_COLLECTION_PROOF_HOLD';END IF;
 intent:=l.plan->'intent';
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) OR NOT petatoe_p0913.collection_proof_matches(l.plan,p_proof) OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan THEN RAISE EXCEPTION 'P0928_COLLECTION_CONTRACT_HOLD';END IF;

 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR (petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE invoice_number=p_invoice_number))
 OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL)
 OR (SELECT count(*) FROM public.installation_request_collection WHERE installation_request_id=q.request_id)<>1
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LOCAL_HOLD'; END IF;
 SELECT v.id INTO STRICT canon FROM public.installation_execution_visits v WHERE v.id=ANY(q.visit_ids) ORDER BY v.visit_no,v.id::text LIMIT 1;
 SELECT customer_id INTO STRICT customer FROM public.installation_requests WHERE id=q.request_id;
 IF customer IS DISTINCT FROM (q.snapshot->>'customerId')::uuid THEN RAISE EXCEPTION 'P0913_CUSTOMER_SCOPE'; END IF;
 INSERT INTO petatoe_p0913.local_finalize_permit VALUES(pg_current_xact_id(),q.id,l.id,q.request_id,canon,p_actor,customer,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,(intent->>'net')::numeric,p_remote_invoice);
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 created:=public.create_sales_invoice_from_installation_visit_safe_v1(q.request_id,q.anchor_visit_id,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,false,'daftra-finalize:'||l.id::text);
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 local_id:=(created->>'id')::uuid;
 SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=local_id AND installation_request_id=q.request_id AND installation_execution_visit_id=canon AND invoice_number=p_invoice_number AND invoice_amount=(intent->>'net')::numeric AND invoice_date=coalesce(intent->>'invoiceDate',intent->>'executionDate')::date AND status='صادرة' AND NOT is_without_invoice;
 IF NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=p_invoice_number) THEN RAISE EXCEPTION 'P0913_FINALIZE_COLLECTION_HOLD'; END IF;
 INSERT INTO petatoe_p12.finalization_evidence(issue,operation,local_invoice,remote_invoice,remote_payment,invoice_journal,payment_journal,electronic_status,approved_actor,executed_by)
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',p_actor,'p0928_collection_v4');
 INSERT INTO petatoe_p0913.collection_finalization(issue,gross,collected,outstanding,payment_count) VALUES(q.id,(intent->>'gross')::numeric,(intent->>'collected')::numeric,(intent->>'outstanding')::numeric,jsonb_array_length(p_proof->'payments'));
 INSERT INTO petatoe_p0913.collection_payment_evidence(issue,event_id,payment_intent,remote_payment,payment_journal,proof) SELECT q.id,(x->>'eventId')::bigint,(x->>'paymentIntentId')::uuid,(x->>'remotePayment')::bigint,(x->>'paymentJournal')::bigint,x FROM jsonb_array_elements(p_proof->'payments') x;
 IF p_proof->'inventoryDispatchPending'='true'::jsonb THEN
  INSERT INTO petatoe_p0913.inventory_dispatch_pending(issue,operation,remote_invoice,store_id,observed_delivery_status)
  VALUES(q.id,l.id,p_remote_invoice,(intent->>'storeId')::bigint,p_proof->>'remoteDeliveryStatus');
 ELSIF p_proof->'stockNotRequired'='false'::jsonb THEN
  PERFORM petatoe_p0913.record_inventory_finalization(q.id,l.id,l.plan,p_proof);
 END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'complete');
 UPDATE public.daftra_invoice_issue_requests SET status='complete' WHERE id=q.id AND status='awaiting_issue';
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_FINALIZE_QUEUE_HOLD'; END IF;
 DELETE FROM petatoe_p0913.local_finalize_permit WHERE tx=pg_current_xact_id();
 RETURN jsonb_build_object('state','complete','localInvoiceId',local_id,'remoteId',p_remote_invoice,'replay',false,'dispatchAllowed',false);
END $function$
$base5$ THEN RAISE EXCEPTION 'P0932C_BASELINE_5'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.finalize_verified_paid_service(uuid,uuid,uuid,bigint,text,bigint,text,bigint,bigint,bigint,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base6$CREATE OR REPLACE FUNCTION petatoe_p0913.finalize_verified_paid_service(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE;
 e petatoe_p12.finalization_evidence%ROWTYPE; snap jsonb; ready jsonb; intent jsonb; pay jsonb;
 canon uuid; customer uuid; created jsonb; local_id uuid; old_sub text; old_claims text;
 settings_mode text; a public.sales_invoices%ROWTYPE;
BEGIN
 IF p_issue IS NULL OR p_actor IS NULL OR p_operation IS NULL OR current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_FINALIZE_INPUT'; END IF;
 SELECT requested_mode INTO STRICT settings_mode FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 snap:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF l.kind<>'invoice' OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint
 OR snap->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR snap->>'operationId' IS DISTINCT FROM l.id::text
 OR snap->>'fingerprint' IS DISTINCT FROM l.fingerprint OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text
 OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 OR l.plan->>'requestId' IS DISTINCT FROM q.request_id::text OR l.plan->>'anchorVisitId' IS DISTINCT FROM q.anchor_visit_id::text
 THEN RAISE EXCEPTION 'P0913_FINALIZE_SCOPE'; END IF;
 IF q.status='complete' THEN
  SELECT * INTO STRICT e FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND operation=l.id AND remote_invoice=l.remote_id;
  SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=e.local_invoice AND installation_request_id=q.request_id;
  IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM p_remote_invoice OR a.invoice_number IS DISTINCT FROM p_invoice_number
    OR e.remote_payment IS DISTINCT FROM p_remote_payment OR e.invoice_journal IS DISTINCT FROM p_invoice_journal OR e.payment_journal IS DISTINCT FROM p_payment_journal
    OR NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=a.invoice_number)
  THEN RAISE EXCEPTION 'P0913_COMPLETE_CONFLICT'; END IF;
  RETURN jsonb_build_object('state','complete','localInvoiceId',e.local_invoice,'remoteId',e.remote_invoice,'replay',true,'dispatchAllowed',false);
 END IF;
 IF q.status<>'awaiting_issue' OR l.state<>'remote_verified' OR l.revision IS DISTINCT FROM p_revision OR l.remote_id IS DISTINCT FROM p_remote_invoice
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LEDGER_HOLD'; END IF;
 -- The only caller is an owner-only future trusted adapter. This proof contract is NOT remote proof by itself.
 IF p_remote_invoice IS NULL OR p_remote_invoice<=0 OR p_remote_payment IS NULL OR p_remote_payment<=0
 OR p_invoice_journal IS NULL OR p_invoice_journal<=0 OR p_payment_journal IS NULL OR p_payment_journal<=0 OR p_invoice_journal=p_payment_journal
 OR p_invoice_number IS NULL OR p_invoice_number !~ '^[A-Za-z0-9/_-]{1,64}$'
 OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,
 'remoteInvoice',p_remote_invoice,'invoiceNumber',p_invoice_number,'remotePayment',p_remote_payment,'invoiceJournal',p_invoice_journal,'paymentJournal',p_payment_journal,
 'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true)) IS NOT TRUE
 THEN RAISE EXCEPTION 'P0913_FINALIZE_PROOF_HOLD'; END IF;
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) THEN RAISE EXCEPTION 'P0919D_INVENTORY_PROOF_HOLD'; END IF;
 intent:=l.plan->'intent'; pay:=l.plan->'paymentEvents'->0;
 IF intent->>'roundingContract' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP') AND (p_proof->'issueDateVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate') THEN RAISE EXCEPTION 'P0925F_ISSUE_DATE_PROOF_HOLD';END IF;
 IF l.plan->>'environment' IS DISTINCT FROM 'production' OR coalesce(l.plan->>'schemaVersion','') NOT IN ('1','2','3')
 OR intent->>'branchId' IS DISTINCT FROM '1' OR jsonb_typeof(intent->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(intent->'lines') NOT BETWEEN 1 AND 100
 OR jsonb_typeof(l.plan->'paymentEvents') IS DISTINCT FROM 'array' OR jsonb_array_length(l.plan->'paymentEvents')<>1
 OR ((l.plan->>'schemaVersion') IN ('1','2') AND intent->>'headerDiscount' IS NOT NULL)
 OR (l.plan->>'schemaVersion'='3' AND (p_proof->'fixedDiscountVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'discountKind' IS DISTINCT FROM 'fixed_gross_amount' OR (intent->>'headerDiscount')::numeric IS DISTINCT FROM (q.snapshot->>'requestDiscount')::numeric)) OR NOT coalesce(pay->>'method'='manual_payment_20' OR (l.plan->>'schemaVersion'='2' AND pay->>'method'='bank' AND q.snapshot->'receipts'->0->>'paymentMethod'='تحويل بنكي' AND (intent->>'roundingContract'='EXPANDED_PAID_EXACT_4DP' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(intent->'lines') j WHERE j->'stock' IS DISTINCT FROM 'false'::jsonb OR j->>'expectedType' IS DISTINCT FROM '2'))),false) OR pay->>'treasuryId' IS DISTINCT FROM '2'
 OR (pay->>'amount')::numeric IS DISTINCT FROM (intent->>'gross')::numeric OR (intent->>'net')::numeric IS DISTINCT FROM (q.snapshot->>'net')::numeric
 OR (intent->>'gross')::numeric IS DISTINCT FROM (q.snapshot->>'gross')::numeric OR (intent->>'executionDate')::date IS DISTINCT FROM (q.snapshot->>'executionDate')::date
 OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan
 THEN RAISE EXCEPTION 'P0913_FINALIZE_CONTRACT_HOLD'; END IF;
 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR (petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE invoice_number=p_invoice_number))
 OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL)
 OR (SELECT count(*) FROM public.installation_request_collection WHERE installation_request_id=q.request_id)<>1
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LOCAL_HOLD'; END IF;
 SELECT v.id INTO STRICT canon FROM public.installation_execution_visits v WHERE v.id=ANY(q.visit_ids) ORDER BY v.visit_no,v.id::text LIMIT 1;
 SELECT customer_id INTO STRICT customer FROM public.installation_requests WHERE id=q.request_id;
 IF customer IS DISTINCT FROM (q.snapshot->>'customerId')::uuid THEN RAISE EXCEPTION 'P0913_CUSTOMER_SCOPE'; END IF;
 INSERT INTO petatoe_p0913.local_finalize_permit VALUES(pg_current_xact_id(),q.id,l.id,q.request_id,canon,p_actor,customer,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,(intent->>'net')::numeric,p_remote_invoice);
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 created:=public.create_sales_invoice_from_installation_visit_safe_v1(q.request_id,q.anchor_visit_id,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,false,'daftra-finalize:'||l.id::text);
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 local_id:=(created->>'id')::uuid;
 SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=local_id AND installation_request_id=q.request_id AND installation_execution_visit_id=canon AND invoice_number=p_invoice_number AND invoice_amount=(intent->>'net')::numeric AND invoice_date=coalesce(intent->>'invoiceDate',intent->>'executionDate')::date AND status='صادرة' AND NOT is_without_invoice;
 IF NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=p_invoice_number) THEN RAISE EXCEPTION 'P0913_FINALIZE_COLLECTION_HOLD'; END IF;
 INSERT INTO petatoe_p12.finalization_evidence(issue,operation,local_invoice,remote_invoice,remote_payment,invoice_journal,payment_journal,electronic_status,approved_actor,executed_by)
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',p_actor,'p0913_owner_verified_paid_service');
 IF p_proof->'inventoryDispatchPending'='true'::jsonb THEN
  INSERT INTO petatoe_p0913.inventory_dispatch_pending(issue,operation,remote_invoice,store_id,observed_delivery_status)
  VALUES(q.id,l.id,p_remote_invoice,(intent->>'storeId')::bigint,p_proof->>'remoteDeliveryStatus');
 ELSIF p_proof->'stockNotRequired'='false'::jsonb THEN
  PERFORM petatoe_p0913.record_inventory_finalization(q.id,l.id,l.plan,p_proof);
 END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'complete');
 UPDATE public.daftra_invoice_issue_requests SET status='complete' WHERE id=q.id AND status='awaiting_issue';
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_FINALIZE_QUEUE_HOLD'; END IF;
 DELETE FROM petatoe_p0913.local_finalize_permit WHERE tx=pg_current_xact_id();
 RETURN jsonb_build_object('state','complete','localInvoiceId',local_id,'remoteId',p_remote_invoice,'replay',false,'dispatchAllowed',false);
END $function$
$base6$ THEN RAISE EXCEPTION 'P0932C_BASELINE_6'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.multi_service_context(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base7$CREATE OR REPLACE FUNCTION petatoe_p0913.multi_service_context(p_req uuid, p_vis uuid)
 RETURNS TABLE(request_id uuid, visit_id uuid, actor_id uuid, settings_revision bigint, execution_date date, issue_date date)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select a.request_id,a.visit_id,a.actor_id,a.settings_revision,a.execution_date,a.issue_date
 from petatoe_p0913.multi_service_approval a where a.request_id=p_req and a.visit_id=p_vis
 union all
 select p_req,p_vis,u.id,m.settings_revision,d.executed,d.today
 from petatoe_p0913.multi_service_release g
 join petatoe_p0913.controlled_mode m on m.singleton and m.enabled and m.generation=g.generation and m.settings_revision=g.settings_revision
 join public.installation_execution_visits v on v.id=p_vis and v.installation_request_id=p_req
 cross join lateral (select (v.completed_at at time zone 'Asia/Riyadh')::date executed,
 (statement_timestamp() at time zone 'Asia/Riyadh')::date today) d
 left join petatoe_p0913.controlled_live_scope c on c.singleton and c.request_id=p_req and c.anchor_visit_id=p_vis
 and c.settings_revision=m.settings_revision and c.authorized_at>=g.released_at and c.expires_at>statement_timestamp()
 join public.user_profiles u on u.id=coalesce(c.actor_id,auth.uid()) and u.is_active and u.role='super_admin'
 where g.singleton and petatoe_p0913.controlled_mode_active(m.settings_revision)
 and not exists(select from petatoe_p0913.activation where enabled)
 and not exists(select from petatoe_p0913.multi_service_approval a where a.request_id=p_req)
 and not exists(select from public.sales_invoices i where i.installation_request_id=p_req)
 and d.executed between date_trunc('month',d.today::timestamp)::date and d.today
 and ((v.status='بانتظار التأكيد' and auth.uid()=u.id and not exists(
 select from public.daftra_invoice_issue_requests q where q.request_id=p_req))
 or (v.status='مؤكدة' and c.actor_id=u.id and c.service_only and c.plan_schema_version=2
 and c.execution_date=d.executed and (auth.uid() is null or auth.uid()=u.id)))
$function$
$base7$ THEN RAISE EXCEPTION 'P0932C_BASELINE_7'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.multi_service_scope_safe(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base8$CREATE OR REPLACE FUNCTION petatoe_p0913.multi_service_scope_safe(p_request uuid, p_visit uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a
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
$function$
$base8$ THEN RAISE EXCEPTION 'P0932C_BASELINE_8'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.prepare_general_issue_request(uuid,uuid,uuid[],bigint,text,jsonb,text,jsonb,text,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $base9$CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_general_issue_request(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); ready jsonb; plan jsonb; s public.daftra_integration_settings%ROWTYPE; r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; prior public.daftra_invoice_issue_requests%ROWTYPE;
 ids uuid[]; after_ids uuid[]; review jsonb; intent_data jsonb; frozen jsonb; line_data jsonb; receipts jsonb; f record; req_id uuid; day date; cname text; collected numeric; multi_issue_date date; expanded_issue_date date; corrected_proof jsonb; op_key text:=nullif(btrim(p_operation_key),'');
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
 SELECT a.issue_date INTO multi_issue_date FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=uid AND a.settings_revision=s.revision AND a.execution_date=day AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.multi_service_scope_safe(p_request,p_visit);
 SELECT (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date INTO expanded_issue_date FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(s.revision) AND day<= (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh'));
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
END $function$
$base9$ THEN RAISE EXCEPTION 'P0932C_BASELINE_9'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.preview_paid_service(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base10$CREATE OR REPLACE FUNCTION petatoe_p0913.preview_paid_service(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE;
 r jsonb; l jsonb; plan jsonb; ids uuid[]; sk text; fp text; enabled_now boolean; b jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR SHARE;
 IF q.actor_id IS DISTINCT FROM p_actor OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 b:=jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',enabled_now,'queueState',q.status,'dispatchAllowed',false,'reservationAllowed',false);
 l:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF q.status='complete' THEN
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text
    OR NOT EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence e WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint)
  THEN RETURN b||jsonb_build_object('reason','COMPLETED_EVIDENCE_HOLD'); END IF;
  RETURN b||jsonb_build_object('reason','ALREADY_COMPLETE','snapshot',l);
 END IF;
 IF q.status<>'awaiting_issue' OR l->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
  RETURN b||jsonb_build_object('reason','EXISTING_OPERATION_REVIEW');
 END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RETURN b||jsonb_build_object('reason','REQUEST_BUSY'); END IF;
 r:=petatoe_p0913.read_issue(q.id);
 IF (r @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR coalesce((r->>'lineCount')::int,0)<1 OR r->>'lineCount' IS DISTINCT FROM r->>'matchedLineCount' THEN RETURN b||jsonb_build_object('reason','LOCAL_READINESS_HOLD'); END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RETURN b||jsonb_build_object('reason','LOCAL_REFERENCE_HOLD'); END IF;
 IF coalesce(q.snapshot->>'issueDate',q.snapshot->>'executionDate')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RETURN b||jsonb_build_object('reason','EXECUTION_DATE_HOLD'); END IF;
 BEGIN
  plan:=petatoe_p0913.build_paid_service_plan(q.id);
 EXCEPTION WHEN OTHERS THEN
  RETURN b||jsonb_build_object('reason',CASE WHEN SQLERRM IN ('P0913_ITEM_REVIEW_REQUIRED','P0913_UNSUPPORTED_PLAN','P0913_LINE_AMOUNT','P0913_LINE_ROUNDING','P0913_FINANCIAL_TOTAL') THEN SQLERRM WHEN SQLSTATE IN ('P0002','P0003') THEN 'MAPPING_MISSING_OR_AMBIGUOUS' ELSE 'PLAN_BUILD_HOLD' END);
 END;
 SELECT array_agg(DISTINCT x ORDER BY x) INTO ids FROM unnest(q.visit_ids) x;
 sk:=petatoe_p0913.correction_invoice_scope(ids,p_issue::text);
 fp:=encode(sha256(convert_to(jsonb_build_object('kind','invoice','scope',sk,'plan',plan)::text,'UTF8')),'hex');
 RETURN b||jsonb_build_object('reason','LOCAL_PLAN_PREVIEW','snapshot',jsonb_build_object('reason','UNRESERVED_PLAN_PREVIEW','scopeKey',sk,'fingerprint',fp,'plan',plan),'remoteEvidenceVerified',false);
END $function$
$base10$ THEN RAISE EXCEPTION 'P0932C_BASELINE_10'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.renew_unsent_invoice_day(bigint,timestamp with time zone)'::regprocedure),chr(13),'') IS DISTINCT FROM $base11$CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_day(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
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
    AND left(r.snapshot->>'executionDate',7)=left(target_day::text,7)
    AND r.snapshot->>'issueDate'<target_day::text
    AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
  ORDER BY r.created_at,r.id
 LOOP
  BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests r WHERE r.id=pending_id FOR UPDATE;
   old_day:=(q.snapshot->>'issueDate')::date; execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day>old_day OR old_day>=target_day
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',target_day::timestamp)
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=q.actor_id AND u.is_active AND u.role='super_admin')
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
    IF o.actor_id<>q.actor_id OR o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
    THEN CONTINUE; END IF;
    UPDATE public.daftra_p0906_operation_ledger SET state='cancelled',revision=1,updated_at=clock_timestamp() WHERE id=o.id;
    INSERT INTO public.daftra_p0906_operation_audit(operation_id,revision,event,actor_id,fingerprint)
    VALUES(o.id,1,'cancelled',q.actor_id,o.fingerprint);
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
   RETURN q.id;
  EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception THEN
   -- Leave this issue unchanged and let other independently valid issues proceed.
   CONTINUE;
  END;
 END LOOP;
 RETURN NULL;
END;
$function$
$base11$ THEN RAISE EXCEPTION 'P0932C_BASELINE_11'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.renew_unsent_invoice_scope(bigint,timestamp with time zone)'::regprocedure),chr(13),'') IS DISTINCT FROM $base12$CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_scope(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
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
     AND r.snapshot->>'issueDate'=today::text AND left(r.snapshot->>'executionDate',7)=left(today::text,7)
     AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
   ORDER BY r.created_at,r.id
 LOOP
 BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=candidate FOR UPDATE;
   execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day IS NULL OR execution_day>today
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',today::timestamp)
     OR q.snapshot->>'issueDate' IS DISTINCT FROM today::text
     OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2'
     OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
     OR coalesce(q.snapshot->>'scopeSha256','') !~ '^[a-f0-9]{64}$'
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=q.actor_id AND u.is_active AND u.role='super_admin')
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
     IF o.actor_id<>q.actor_id OR o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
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
   IF NOT petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,p_revision) THEN RAISE EXCEPTION 'P09_RENEW_SCOPE_VERIFY_HOLD'; END IF;
   RETURN q.id;
 EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception OR no_data_found OR too_many_rows THEN CONTINUE;
 END;
 END LOOP;
 RETURN NULL;
END
$function$
$base12$ THEN RAISE EXCEPTION 'P0932C_BASELINE_12'; END IF;
IF replace(pg_get_functiondef('petatoe_p0913.reserve_issue(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base13$CREATE OR REPLACE FUNCTION petatoe_p0913.reserve_issue(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; readiness jsonb; plan jsonb; reserved jsonb; stored jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR s.requested_mode NOT IN ('manual','simulation','live') THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 readiness:=petatoe_p0913.read_issue(p_issue);
 IF (readiness @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE OR coalesce((readiness->>'lineCount')::int,0)<1 OR readiness->>'lineCount' IS DISTINCT FROM readiness->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 IF petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF coalesce(plan#>>'{intent,issueDate}',plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 IF plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4') AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0925F_CONTROLLED_ONLY';END IF;
 reserved:=public.daftra_p0906_ledger_reserve('invoice',NULL,p_actor,plan,q.visit_ids);
 stored:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF stored->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR stored->'plan' IS DISTINCT FROM plan OR stored->>'operationId' IS DISTINCT FROM reserved->>'id' OR stored->>'fingerprint' IS DISTINCT FROM reserved->>'fingerprint' THEN RAISE EXCEPTION 'P0913_RESERVATION_INTEGRITY'; END IF;
 RETURN jsonb_build_object('operationId',reserved->'id','fingerprint',reserved->'fingerprint','state',reserved->'state','replay',reserved->'replay','dispatchAllowed',false);
END $function$
$base13$ THEN RAISE EXCEPTION 'P0932C_BASELINE_13'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0913_execution_port(uuid,uuid,text,bigint,uuid,text,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base14$CREATE OR REPLACE FUNCTION public.daftra_p0913_execution_port(p_actor uuid, p_issue uuid, p_action text, p_revision bigint, p_operation uuid DEFAULT NULL::uuid, p_fingerprint text DEFAULT NULL::text, p_ticket uuid DEFAULT NULL::uuid)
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
$base14$ THEN RAISE EXCEPTION 'P0932C_BASELINE_14'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0914_return_rows(uuid[])'::regprocedure),chr(13),'') IS DISTINCT FROM $base15$CREATE OR REPLACE FUNCTION public.daftra_p0914_return_rows(p_invoice_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); s public.daftra_integration_settings%ROWTYPE; x record; l jsonb; result jsonb:='[]'; stock_state text;
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=uid AND is_active AND role='super_admin')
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
  WHERE e.local_invoice=ANY(p_invoice_ids) AND e.approved_actor=uid AND e.electronic_status='Valid'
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
$base15$ THEN RAISE EXCEPTION 'P0932C_BASELINE_15'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0914_workspace()'::regprocedure),chr(13),'') IS DISTINCT FROM $base16$CREATE OR REPLACE FUNCTION public.daftra_p0914_workspace()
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
  IF FOUND AND public.current_user_role()='super_admin' THEN item:=item||jsonb_build_object('issueId',q.id,'controlledLive',petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,(b->>'revision')::bigint)); END IF;
  rows_out:=rows_out||jsonb_build_array(item);
 END LOOP;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE (actor_id=auth.uid() OR public.current_user_role()<>'super_admin') AND status='complete' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND (i.status='صادرة' OR (i.status='ملغاة' AND l->>'historical'='true')) AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState',CASE WHEN l->>'historical'='true' THEN 'reversed' ELSE 'complete' END,'verifiedNumber',n,'refundId',l->>'refund'));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $function$
$base16$ THEN RAISE EXCEPTION 'P0932C_BASELINE_16'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0915_commit_verified(uuid,uuid,bigint,uuid,text,bigint,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base17$CREATE OR REPLACE FUNCTION public.daftra_p0915_commit_verified(p_actor uuid, p_issue uuid, p_settings_revision bigint, p_operation uuid, p_fingerprint text, p_ledger_revision bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; out_json jsonb; proof jsonb; inv bigint; pay bigint; ij bigint; pj bigint; num text;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_settings_revision THEN RAISE EXCEPTION 'P0915_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0915_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 e:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e->>'operationId' IS DISTINCT FROM l.id::text OR e->>'fingerprint' IS DISTINCT FROM p_fingerprint OR l.actor_id IS DISTINCT FROM p_actor OR l.revision IS DISTINCT FROM p_ledger_revision OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0915_SCOPE'; END IF;
 -- Completed documents are read-only; no proof flags needed to read an existing verified link.
 IF l.state='complete' AND q.status='complete' THEN
  IF p_proof IS NOT NULL THEN RAISE EXCEPTION 'P0915_REPLAY_INPUT'; END IF;
  SELECT jsonb_build_object('state','complete','operationId',l.id,'revision',l.revision,'remoteId',f.remote_invoice,'localInvoiceId',f.local_invoice,'localLinkVerified',true,'replay',true,'dispatchAllowed',false)
  INTO STRICT out_json FROM petatoe_p12.finalization_evidence f JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice
  WHERE f.issue=q.id AND f.operation=l.id AND f.remote_invoice=l.remote_id AND f.electronic_status='Valid'
   AND EXISTS(SELECT 1 FROM public.installation_request_collection c WHERE c.installation_request_id=q.request_id AND c.invoice_number=i.invoice_number);
  RETURN out_json;
 END IF;
 IF q.status<>'awaiting_issue' OR l.state NOT IN ('sent_unknown','hold','remote_verified') OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL) THEN RAISE EXCEPTION 'P0915_UNCLAIMED'; END IF;
 -- Service-role adapter is the trust boundary; browser cannot submit proof.
 IF jsonb_typeof(p_proof) IS DISTINCT FROM 'object' OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true,'accountMappingVerified',true,'taxDetailMatch',true)) IS NOT TRUE THEN RAISE EXCEPTION 'P0915_PROOF_HOLD'; END IF;
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) THEN RAISE EXCEPTION 'P0919D_INVENTORY_PROOF_HOLD'; END IF;
 IF l.plan#>>'{intent,roundingContract}'='EXPANDED_COLLECTION_V4' THEN
  IF NOT petatoe_p0913.collection_proof_matches(l.plan,p_proof) OR jsonb_typeof(p_proof->'remoteInvoice') IS DISTINCT FROM 'number' OR coalesce(p_proof->>'remoteInvoice','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_proof->>'invoiceNumber','') !~ '^[A-Za-z0-9/_-]{1,64}$' THEN RAISE EXCEPTION 'P0928_COLLECTION_PROOF_IDS';END IF;
  inv:=(p_proof->>'remoteInvoice')::bigint;ij:=(p_proof->>'invoiceJournal')::bigint;num:=p_proof->>'invoiceNumber';
  PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.operation<>l.id AND (f.remote_invoice=inv OR f.invoice_journal=ij OR f.payment_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.remote_payment=(x->>'remotePayment')::bigint OR f.invoice_journal=(x->>'paymentJournal')::bigint OR f.payment_journal=(x->>'paymentJournal')::bigint))) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence f WHERE f.issue<>q.id AND (f.payment_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.event_id=(x->>'eventId')::bigint OR f.payment_intent=(x->>'paymentIntentId')::uuid OR f.remote_payment=(x->>'remotePayment')::bigint OR f.payment_journal=(x->>'paymentJournal')::bigint))) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence f WHERE f.stock_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.stock_journal=(x->>'paymentJournal')::bigint)) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions f WHERE f.stock_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.stock_journal=(x->>'paymentJournal')::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_COLLISION';END IF;
  IF l.state='remote_verified' THEN IF l.remote_id IS DISTINCT FROM inv THEN RAISE EXCEPTION 'P0915_REMOTE_CONFLICT';END IF;
  ELSE PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'verify',inv);SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;END IF;
  proof:=p_proof||jsonb_build_object('ledgerRevision',l.revision);
  out_json:=petatoe_p0913.finalize_verified_collection(q.id,p_actor,l.id,l.revision,l.fingerprint,inv,num,NULL,ij,NULL,proof);
  SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation;
  IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM inv OR out_json->>'state' IS DISTINCT FROM 'complete' THEN RAISE EXCEPTION 'P0915_LOCAL_COMMIT_HOLD';END IF;
  RETURN out_json||jsonb_build_object('operationId',l.id,'revision',l.revision,'localLinkVerified',true);
 END IF;
 IF NOT (SELECT bool_and(jsonb_typeof(p_proof->k)='number' AND (p_proof->>k) ~ '^[1-9][0-9]{0,14}$') FROM unnest(ARRAY['remoteInvoice','remotePayment','invoiceJournal','paymentJournal']) k) THEN RAISE EXCEPTION 'P0915_PROOF_IDS'; END IF;
 inv:=(p_proof->>'remoteInvoice')::bigint;pay:=(p_proof->>'remotePayment')::bigint;ij:=(p_proof->>'invoiceJournal')::bigint;pj:=(p_proof->>'paymentJournal')::bigint;num:=p_proof->>'invoiceNumber';
 IF inv IS NULL OR pay IS NULL OR ij IS NULL OR pj IS NULL OR ij=pj OR num IS NULL OR num !~ '^[A-Za-z0-9/_-]{1,64}$' THEN RAISE EXCEPTION 'P0915_PROOF_IDS'; END IF;
 -- Serializes competing remote document link claims across different requests.
 PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
 IF EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence f WHERE f.issue<>q.id AND (f.remote_payment=pay OR f.payment_journal IN (ij,pj))) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions f WHERE f.stock_journal IN (ij,pj)) THEN RAISE EXCEPTION 'P0928_COLLECTION_COLLISION';END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence f WHERE f.operation<>l.id AND f.stock_journal IN (ij,pj)) THEN RAISE EXCEPTION 'P0919F_STOCK_JOURNAL_COLLISION'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.operation<>l.id AND (f.remote_invoice=inv OR f.remote_payment=pay OR f.invoice_journal IN (ij,pj) OR f.payment_journal IN (ij,pj))) THEN RAISE EXCEPTION 'P0915_REMOTE_DOCUMENT_ALREADY_LINKED'; END IF;
 IF l.state='remote_verified' THEN
  IF l.remote_id IS DISTINCT FROM inv THEN RAISE EXCEPTION 'P0915_REMOTE_CONFLICT'; END IF;
 ELSE
  PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'verify',inv);
  SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 END IF;
 proof:=p_proof||jsonb_build_object('ledgerRevision',l.revision);
 out_json:=petatoe_p0913.finalize_verified_paid_service(q.id,p_actor,l.id,l.revision,l.fingerprint,inv,num,pay,ij,pj,proof);
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation;
 IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM inv OR out_json->>'state' IS DISTINCT FROM 'complete' THEN RAISE EXCEPTION 'P0915_LOCAL_COMMIT_HOLD'; END IF;
 RETURN out_json||jsonb_build_object('operationId',l.id,'revision',l.revision,'localLinkVerified',true);
END $function$
$base17$ THEN RAISE EXCEPTION 'P0932C_BASELINE_17'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0915_general_handoff(uuid,uuid,uuid[],bigint,text,jsonb,text,jsonb,text,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $base18$CREATE OR REPLACE FUNCTION public.daftra_p0915_general_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); b jsonb; previous public.daftra_invoice_issue_requests%ROWTYPE; ordered_visits uuid[]; claim_intent jsonb;
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=uid AND is_active AND role='super_admin') OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 -- Serialize user confirmation with settings transitions. No scope is reserved by merely viewing the form.
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 -- A lost response can be recovered by the same authorized user and exact intent.
 IF p_operation_key='p0913:'||p_expected_scope_sha256 THEN
  SELECT * INTO previous FROM public.daftra_invoice_issue_requests WHERE actor_id=uid AND operation_key=p_operation_key;
  IF FOUND THEN
   SELECT array_agg(v ORDER BY v) INTO ordered_visits FROM unnest(p_expected_visit_ids) v;
   claim_intent:=jsonb_build_object('requestId',p_request,'visitId',p_visit,'visitIds',ordered_visits,'revision',p_expected_revision,
    'scopeSha256',p_expected_scope_sha256,'lines',p_lines,'remainingAction',p_remaining_action,'schedule',p_schedule,'notes',p_notes);
   IF previous.intent IS DISTINCT FROM claim_intent
      OR previous.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(previous.snapshot::text,'UTF8')),'hex')
   THEN RAISE EXCEPTION 'P090607B_REPLAY_CONFLICT'; END IF;
   RETURN jsonb_build_object('id',previous.id,'replay',true,'dispatchAllowed',false);
  END IF;
 END IF;
 b:=public.daftra_p0915_review_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 IF b->'generalEligible' IS DISTINCT FROM 'true'::jsonb OR b->>'revision' IS DISTINCT FROM p_expected_revision::text OR b->>'scopeSha256' IS DISTINCT FROM p_expected_scope_sha256 THEN RAISE EXCEPTION 'P0916_CONTROLLED_HANDOFF_HOLD'; END IF;
 PERFORM petatoe_p0913.authorize_controlled_live(uid,p_request,p_visit,p_expected_revision,p_expected_visit_ids,p_lines);
 RETURN petatoe_p0913.prepare_general_issue_request(p_request,p_visit,p_expected_visit_ids,p_expected_revision,p_expected_scope_sha256,p_lines,p_remaining_action,p_schedule,p_notes,p_operation_key);
END $function$
$base18$ THEN RAISE EXCEPTION 'P0932C_BASELINE_18'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0919f_stock_coverage(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base19$CREATE OR REPLACE FUNCTION public.daftra_p0919f_stock_coverage(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b petatoe_p0913.expanded_stock_admin_baseline%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0919F_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2' OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text OR p_revision IS DISTINCT FROM (SELECT revision FROM public.daftra_integration_settings WHERE singleton) THEN RAISE EXCEPTION 'P0919F_COVERAGE_SCOPE'; END IF;
 SELECT * INTO b FROM petatoe_p0913.expanded_stock_admin_baseline WHERE settings_revision=p_revision AND observed_at<=statement_timestamp() AND expires_at>statement_timestamp() ORDER BY observed_at DESC,id DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('adminVerified',false,'reason','STOCK_ADMIN_EVIDENCE_MISSING'); END IF;
 IF b.evidence_sha256 IS DISTINCT FROM encode(sha256(convert_to(jsonb_build_object('revision',b.settings_revision,'identity',b.username_sha256,'stores',b.stores,'observedAt',b.observed_at)::text,'UTF8')),'hex') THEN RETURN jsonb_build_object('adminVerified',false,'reason','STOCK_ADMIN_EVIDENCE_INTEGRITY_HOLD'); END IF;
 RETURN jsonb_build_object('adminVerified',true,'branchId',1,'staffId',3,'roleId',4,'observedAt',b.observed_at,'expiresAt',b.expires_at,'usernameSha256',b.username_sha256,'evidenceSha256',b.evidence_sha256,'stores',b.stores);
END $function$
$base19$ THEN RAISE EXCEPTION 'P0932C_BASELINE_19'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0920_appointment_read_port(uuid,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $base20$CREATE OR REPLACE FUNCTION public.daftra_p0920_appointment_read_port(p_actor uuid, p_request_number text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE;
 request_data jsonb; visit_data jsonb; lines jsonb; visit_lines jsonb; customer_data jsonb; links jsonb; receipt jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN
  RAISE EXCEPTION 'P0920_READ_DENIED' USING ERRCODE='42501';
 END IF;
 IF p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' THEN RAISE EXCEPTION 'P0920_READ_INPUT' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM public.installation_requests WHERE request_number=p_request_number)<>1 THEN RETURN NULL; END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE request_number=p_request_number;
 IF r.customer_id IS NULL OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=r.id)<>1
 OR petatoe_p0913.correction_active_finance(r.id) THEN RETURN NULL; END IF;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE installation_request_id=r.id;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.confirmed_at IS NOT NULL OR v.completed_at IS NULL THEN RETURN NULL; END IF;
 request_data:=jsonb_build_object('id',r.id,'request_number',r.request_number,'customer_id',r.customer_id,'discount_type',r.discount_type,'discount_value',r.discount_value,'discount_amount',r.discount_amount,'total_services_amount',r.total_services_amount,'tax_rate',r.tax_rate,'tax_amount',r.tax_amount,'final_amount',r.final_amount);
 visit_data:=jsonb_build_object('id',v.id,'status',v.status,'completed_at',v.completed_at,'confirmed_at',v.confirmed_at);
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'quantity',x.quantity,'unit_price',x.unit_price,'line_total',x.line_total) ORDER BY x.id),'[]'::jsonb) INTO lines
 FROM (SELECT id,quantity,unit_price,line_total FROM public.installation_request_services WHERE installation_request_id=r.id ORDER BY id LIMIT 21) x;
 IF jsonb_array_length(lines) NOT BETWEEN 1 AND 20 THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('request_service_id',x.request_service_id,'scheduled_quantity',x.scheduled_quantity,'executed_quantity',x.executed_quantity) ORDER BY x.request_service_id,x.id),'[]'::jsonb) INTO visit_lines
 FROM (SELECT id,request_service_id,scheduled_quantity,executed_quantity FROM public.installation_execution_visit_services WHERE visit_id=v.id ORDER BY request_service_id,id LIMIT 21) x;
 IF jsonb_array_length(visit_lines)<>jsonb_array_length(lines) OR EXISTS(
  SELECT 1 FROM public.installation_execution_visit_services vs LEFT JOIN public.installation_request_services rs ON rs.id=vs.request_service_id AND rs.installation_request_id=r.id WHERE vs.visit_id=v.id AND rs.id IS NULL
 ) OR EXISTS(SELECT 1 FROM public.installation_execution_visit_services WHERE visit_id=v.id GROUP BY request_service_id HAVING count(*)<>1) THEN RETURN NULL; END IF;
 SELECT jsonb_build_object('customer_name',c.customer_name,'phone',c.phone,'normalized_phone',c.normalized_phone,'secondary_phone',c.secondary_phone) INTO customer_data FROM public.customers c WHERE c.id=r.customer_id;
 IF customer_data IS NULL THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(l.daftra_id::text ORDER BY l.daftra_id),'[]'::jsonb) INTO links FROM public.daftra_customer_links l WHERE l.crm_id=r.customer_id AND l.branch_id=1;
 IF jsonb_array_length(links)>1 THEN RETURN NULL; END IF;
 SELECT jsonb_build_object('event_id',e.event_id,'new_amount',e.new_amount,'new_method',e.new_method,'new_collected_at',e.new_collected_at) INTO receipt
 FROM public.installation_collection_events e WHERE e.request_id=r.id ORDER BY e.event_id DESC LIMIT 1;
 RETURN jsonb_build_object('scopeReady',true,'requestNumber',r.request_number,'request',request_data,'visit',visit_data,'lines',lines,'visitLines',visit_lines,'customer',customer_data,'linkedId',links->>0,'collection',receipt);
END $function$
$base20$ THEN RAISE EXCEPTION 'P0932C_BASELINE_20'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0922_progress_read(uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base21$CREATE OR REPLACE FUNCTION public.daftra_p0922_progress_read(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; p petatoe_p0913.issue_progress%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=auth.uid();
 IF NOT FOUND THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO p FROM petatoe_p0913.issue_progress WHERE issue_id=q.id ORDER BY started_at DESC,run_id DESC LIMIT 1;
 RETURN jsonb_build_object('code','P0922_PROGRESS','issueId',q.id,'queueState',q.status,'stage',CASE WHEN q.status='complete' THEN 7 ELSE coalesce(p.stage,0) END,'state',CASE WHEN q.status='complete' THEN 'complete' ELSE coalesce(p.state,'idle') END,'reason',CASE WHEN q.status='complete' THEN NULL ELSE p.reason END,'action',p.action,'updatedAt',p.updated_at,'fresh',coalesce(p.updated_at>statement_timestamp()-interval '180 seconds',false));
END $function$
$base21$ THEN RAISE EXCEPTION 'P0932C_BASELINE_21'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0922_progress_write(uuid,uuid,uuid,text,integer,text,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $base22$CREATE OR REPLACE FUNCTION public.daftra_p0922_progress_write(p_actor uuid, p_issue uuid, p_run uuid, p_action text, p_stage integer, p_state text, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_run IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') OR NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status IN ('awaiting_issue','complete')) THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action NOT IN ('issue','resume') OR p_stage NOT BETWEEN 1 AND 7 OR p_state NOT IN ('running','hold','complete') OR (p_state='hold') IS DISTINCT FROM (p_reason IS NOT NULL) OR (p_reason IS NOT NULL AND p_reason !~ '^[A-Z0-9_]{1,90}$') THEN RAISE EXCEPTION 'PROGRESS_INPUT'; END IF;
 INSERT INTO petatoe_p0913.issue_progress(issue_id,run_id,action,stage,state,reason) VALUES(p_issue,p_run,p_action,p_stage,p_state,p_reason)
 ON CONFLICT(issue_id,run_id) DO UPDATE SET stage=excluded.stage,state=excluded.state,reason=excluded.reason,updated_at=clock_timestamp()
 WHERE issue_progress.state='running' AND issue_progress.action=excluded.action AND excluded.stage>=issue_progress.stage;
 RETURN FOUND;
END $function$
$base22$ THEN RAISE EXCEPTION 'P0932C_BASELINE_22'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0925_customer_create_step(uuid,text,uuid,uuid,uuid,text,integer,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base23$CREATE OR REPLACE FUNCTION public.daftra_p0925_customer_create_step(p_actor uuid, p_request_number text, p_request uuid, p_visit uuid, p_crm uuid, p_coverage_sha256 text, p_count integer, p_action text, p_remote jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; e petatoe_p0913.customer_match_reference%ROWTYPE; a petatoe_p0913.customer_operation_approval%ROWTYPE; o petatoe_p0913.customer_operation_ledger%ROWTYPE; ident jsonb; scope jsonb; fp text; z jsonb; rid bigint; prior bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin' FOR SHARE) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_DENIED' USING ERRCODE='42501'; END IF;
 IF p_request IS NULL OR p_visit IS NULL OR p_crm IS NULL OR p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' OR coalesce(p_coverage_sha256,'') !~ '^[0-9a-f]{64}$' OR p_count IS NULL OR p_count NOT BETWEEN 1 AND 2000 OR p_action IS NULL OR p_action NOT IN ('claim','finish','recover') OR (p_action='claim' AND p_remote IS NOT NULL) OR (p_action<>'claim' AND (jsonb_typeof(p_remote) IS DISTINCT FROM 'object' OR octet_length(p_remote::text)>5000 OR coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$')) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_INPUT' USING ERRCODE='22023'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.requested_mode<>'manual' OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_MODE_HOLD'; END IF;
 -- Compatibility timestamps are audit metadata, not a prerequisite or expiry gate.
 e.settings_revision:=s.revision;e.coverage_sha256:=p_coverage_sha256;e.customer_count:=p_count;e.observed_at:=clock_timestamp();e.expires_at:=e.observed_at+interval '15 minutes';
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||p_crm::text,0)) THEN RAISE EXCEPTION 'CUSTOMER_BUSY'; END IF;
 PERFORM 1 FROM public.installation_requests WHERE id=p_request AND request_number=p_request_number AND customer_id=p_crm FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_REQUEST_HOLD'; END IF;
 PERFORM 1 FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request AND status='بانتظار التأكيد' AND confirmed_at IS NULL AND completed_at IS NOT NULL AND (completed_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date FOR SHARE;
 IF NOT FOUND OR petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'CUSTOMER_VISIT_HOLD'; END IF;
 -- Unknown CRM classification requires the explicit individual confirmation in the UI.
 -- Do not silently convert a classified business to an individual.
 PERFORM 1 FROM public.customers WHERE id=p_crm AND customer_type IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_TYPE_REVIEW_HOLD'; END IF;
 ident:=petatoe_p0913.customer_operation_identity(p_crm);fp:=encode(sha256(convert_to(ident::text,'UTF8')),'hex');
 LOCK TABLE public.daftra_customer_links IN SHARE ROW EXCLUSIVE MODE;
 SELECT daftra_id INTO prior FROM public.daftra_customer_links WHERE crm_id=p_crm;
 IF prior IS NOT NULL THEN RAISE EXCEPTION 'CUSTOMER_LINK_EXISTS'; END IF;
 scope:=public.daftra_p0920_appointment_read_port(p_actor,p_request_number);
 IF scope->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR scope->'request'->>'id' IS DISTINCT FROM p_request::text OR scope->'visit'->>'id' IS DISTINCT FROM p_visit::text OR scope->'request'->>'customer_id' IS DISTINCT FROM p_crm::text THEN RAISE EXCEPTION 'CUSTOMER_SCOPE_CHANGED'; END IF;
 SELECT * INTO o FROM petatoe_p0913.customer_operation_ledger WHERE crm_id=p_crm FOR UPDATE;
 IF p_action='claim' THEN
  -- The authenticated OAuth POST enforces the actual remote creation permission.
  IF o.operation_id IS NOT NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_RECOVERY_ONLY'; END IF;
  INSERT INTO petatoe_p0913.customer_operation_approval(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,coverage_sha256,observed_at,expires_at,action_kind,expected_remote_id) VALUES(p_crm,p_request,p_visit,p_actor,s.revision,fp,e.coverage_sha256,e.observed_at,e.expires_at,'create',NULL) RETURNING * INTO a;
  z:=petatoe_p0913.customer_operation_step_direct(a.approval_id,'reserve',e.coverage_sha256);
  IF z->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'CUSTOMER_RESERVE_HOLD'; END IF;
  z:=petatoe_p0913.customer_operation_step_direct(a.approval_id,'claim',e.coverage_sha256);
  IF z->>'state' IS DISTINCT FROM 'create_unknown' OR z->>'replay' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'CUSTOMER_CLAIM_HOLD'; END IF;
  RETURN z||jsonb_build_object('postAllowed',true,'dispatchAllowed',false);
 END IF;
 SELECT * INTO STRICT a FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm AND request_id=p_request AND visit_id=p_visit AND actor_id=p_actor AND action_kind='create' AND settings_revision=s.revision AND identity_sha256=fp FOR UPDATE;
 IF o.state IS DISTINCT FROM 'create_unknown' OR o.action_kind IS DISTINCT FROM 'create' OR o.claimed_at IS NULL OR o.actor_id IS DISTINCT FROM p_actor OR o.request_id IS DISTINCT FROM p_request OR o.visit_id IS DISTINCT FROM p_visit THEN RAISE EXCEPTION 'CUSTOMER_CREATE_RECOVERY_HOLD'; END IF;
 -- finish/recover use the current complete post-claim scan supplied by the trusted Edge handler.
 IF e.observed_at<o.claimed_at THEN RAISE EXCEPTION 'CUSTOMER_RECOVERY_REFERENCE_BEFORE_CLAIM'; END IF;
 IF p_remote->>'type' IS DISTINCT FROM '2' OR NOT (p_remote ? 'bn1' AND p_remote ? 'bn2') OR coalesce(p_remote->>'bn1','')<>'' OR coalesce(p_remote->>'bn2','')<>'' THEN RAISE EXCEPTION 'CUSTOMER_TYPE_READBACK_HOLD'; END IF;
 rid:=(p_remote->>'id')::bigint;
 z:=petatoe_p0913.customer_operation_step_direct(a.approval_id,'verify',e.coverage_sha256,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'CUSTOMER_VERIFY_HOLD'; END IF;
 z:=petatoe_p0913.customer_operation_step_direct(a.approval_id,'link',e.coverage_sha256,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'linked' THEN RAISE EXCEPTION 'CUSTOMER_LINK_HOLD'; END IF;
 RETURN z||jsonb_build_object('postAllowed',false,'dispatchAllowed',false);
END $function$
$base23$ THEN RAISE EXCEPTION 'P0932C_BASELINE_23'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0925_customer_match_commit(uuid,text,uuid,uuid,uuid,text,integer,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base24$CREATE OR REPLACE FUNCTION public.daftra_p0925_customer_match_commit(p_actor uuid, p_request_number text, p_request uuid, p_visit uuid, p_crm uuid, p_coverage_sha256 text, p_count integer, p_remote jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; e petatoe_p0913.customer_match_reference%ROWTYPE; ident jsonb; scope jsonb; a uuid; rid bigint; prior bigint; z jsonb; fp text;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin' FOR SHARE) THEN RAISE EXCEPTION 'CUSTOMER_MATCH_DENIED' USING ERRCODE='42501'; END IF;
 IF p_request IS NULL OR p_visit IS NULL OR p_crm IS NULL OR p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' OR coalesce(p_coverage_sha256,'') !~ '^[0-9a-f]{64}$' OR p_count NOT BETWEEN 1 AND 2000 OR jsonb_typeof(p_remote) IS DISTINCT FROM 'object' OR octet_length(p_remote::text)>5000 OR coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'CUSTOMER_MATCH_INPUT' USING ERRCODE='22023'; END IF;
 rid:=(p_remote->>'id')::bigint;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.requested_mode<>'manual' OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CUSTOMER_MATCH_MODE_HOLD'; END IF;
 -- Compatibility timestamps are audit metadata, not a prerequisite or expiry gate.
 e.settings_revision:=s.revision;e.coverage_sha256:=p_coverage_sha256;e.customer_count:=p_count;e.observed_at:=clock_timestamp();e.expires_at:=e.observed_at+interval '15 minutes';
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||p_crm::text,0)) THEN RAISE EXCEPTION 'CUSTOMER_BUSY'; END IF;
 PERFORM 1 FROM public.installation_requests WHERE id=p_request AND request_number=p_request_number AND customer_id=p_crm FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_REQUEST_HOLD'; END IF;
 PERFORM 1 FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request AND status='بانتظار التأكيد' AND confirmed_at IS NULL AND (completed_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date FOR SHARE;
 IF NOT FOUND OR petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'CUSTOMER_VISIT_HOLD'; END IF;
 PERFORM 1 FROM public.customers WHERE id=p_crm FOR SHARE;
 ident:=petatoe_p0913.customer_operation_identity(p_crm);
 -- The canonical remote row must agree with the CRM record independently of the Edge matcher.
 IF p_remote->>'branch_id' IS DISTINCT FROM '1' OR p_remote->>'suspend' IS DISTINCT FROM '0' OR lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g')) IS DISTINCT FROM ident->>'name'
 OR NOT coalesce((ident->>'primary') IN (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)
 OR ((ident->>'secondary') IS NOT NULL AND NOT coalesce((ident->>'secondary') IN (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)) THEN RAISE EXCEPTION 'CUSTOMER_REMOTE_IDENTITY_HOLD'; END IF;
 LOCK TABLE public.daftra_customer_links IN SHARE ROW EXCLUSIVE MODE;
 SELECT daftra_id INTO prior FROM public.daftra_customer_links WHERE crm_id=p_crm;
 IF prior=rid THEN RETURN jsonb_build_object('state','linked','replay',true,'remoteWrites',0,'dispatchAllowed',false); END IF;
 IF prior IS NOT NULL OR EXISTS(SELECT 1 FROM public.daftra_customer_links WHERE daftra_id=rid) OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm) OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_ledger WHERE crm_id=p_crm OR remote_id=rid) THEN RAISE EXCEPTION 'CUSTOMER_LINK_CONFLICT'; END IF;
 scope:=public.daftra_p0920_appointment_read_port(p_actor,p_request_number);
 IF scope->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR scope->'request'->>'id' IS DISTINCT FROM p_request::text OR scope->'visit'->>'id' IS DISTINCT FROM p_visit::text OR scope->'request'->>'customer_id' IS DISTINCT FROM p_crm::text THEN RAISE EXCEPTION 'CUSTOMER_SCOPE_CHANGED'; END IF;
 fp:=encode(sha256(convert_to(ident::text,'UTF8')),'hex');
 INSERT INTO petatoe_p0913.customer_operation_approval(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,coverage_sha256,observed_at,expires_at,action_kind,expected_remote_id) VALUES(p_crm,p_request,p_visit,p_actor,s.revision,fp,e.coverage_sha256,e.observed_at,e.expires_at,'match',rid) RETURNING approval_id INTO a;
 z:=petatoe_p0913.customer_operation_step_direct(a,'reserve',e.coverage_sha256);
 z:=petatoe_p0913.customer_operation_step_direct(a,'verify',e.coverage_sha256,rid,p_remote);
 z:=petatoe_p0913.customer_operation_step_direct(a,'link',NULL,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'linked' THEN RAISE EXCEPTION 'CUSTOMER_LINK_HOLD'; END IF;
 RETURN z||jsonb_build_object('remoteWrites',0,'dispatchAllowed',false);
END $function$
$base24$ THEN RAISE EXCEPTION 'P0932C_BASELINE_24'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0927_claim_transfer(uuid,uuid,uuid,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base25$CREATE OR REPLACE FUNCTION public.daftra_p0927_claim_transfer(p_actor uuid, p_issue uuid, p_action uuid, p_plan jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE w petatoe_p0913.warehouse_actions%ROWTYPE; ref text;
BEGIN
 IF p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'WAREHOUSE_AUTH' USING ERRCODE='42501';END IF;
 -- Match the existing workflow row-lock order. Serialize direct transfer
 -- claims to prevent simultaneous overlapping unverified source allocations.
 PERFORM 1 FROM petatoe_p0913.inventory_dispatch_pending WHERE issue=p_issue FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','P0927_TRANSFER_SCOPE_HOLD','consumed',false);END IF;
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.inventory_dispatch_pending p JOIN petatoe_p12.finalization_evidence f ON f.issue=p.issue AND f.operation=p.operation AND f.remote_invoice=p.remote_invoice AND f.electronic_status='Valid' JOIN public.daftra_invoice_issue_requests q ON q.id=p.issue AND q.status='complete' JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice JOIN public.daftra_p0906_operation_ledger l ON l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice AND l.plan->>'issueRequestId'=p.issue::text AND l.plan#>>'{intent,storeId}'=p.store_id::text WHERE p.issue=p_issue) THEN RETURN jsonb_build_object('code','P0927_TRANSFER_SCOPE_HOLD','consumed',false);END IF;
 PERFORM pg_advisory_xact_lock(92702,2);
 SELECT * INTO w FROM petatoe_p0913.warehouse_actions WHERE id=p_action AND issue=p_issue FOR UPDATE;
 IF NOT FOUND OR w.kind<>'transfer' OR w.state<>'approved' OR w.plan IS DISTINCT FROM p_plan OR w.approved_by IS NULL OR w.approved_at IS NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims WHERE action_id=p_action) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c JOIN petatoe_p0913.warehouse_actions a ON a.id=c.action_id WHERE a.state<>'verified' AND c.plan->>'sourceStore'=w.plan->>'sourceStore' AND EXISTS(SELECT 1 FROM jsonb_array_elements(c.plan->'lines') x JOIN jsonb_array_elements(w.plan->'lines') y ON x->>'productId'=y->>'productId')) THEN RETURN jsonb_build_object('code','P0927_TRANSFER_CLAIM_HOLD','consumed',false);END IF;
 ref:='PETATOE-TRANSFER-'||w.id::text;
 INSERT INTO petatoe_p0913.warehouse_transfer_claims(action_id,issue,reference,plan,actor) VALUES(w.id,p_issue,ref,w.plan,p_actor);
 RETURN jsonb_build_object('code','P0927_TRANSFER_CLAIM','consumed',true,'actionId',w.id,'issueId',p_issue,'reference',ref,'plan',w.plan);
END $function$
$base25$ THEN RAISE EXCEPTION 'P0932C_BASELINE_25'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0927_inventory_scope(uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base26$CREATE OR REPLACE FUNCTION public.daftra_p0927_inventory_scope(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE out_json jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
 OR public.has_screen_permission('daftraInventory','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0927_WAREHOUSE_DENIED' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object('code','P0927_INVENTORY_SCOPE','issueId',p.issue,'remoteInvoice',p.remote_invoice::text,'invoiceNumber',i.invoice_number,'invoiceDate',i.invoice_date::text,'storeId',p.store_id::text,
  'intent',jsonb_build_object('branchId',l.plan#>>'{intent,branchId}','storeId',l.plan#>>'{intent,storeId}','sourceId',l.plan#>>'{intent,sourceId}','reference',l.plan#>>'{intent,reference}','lines',l.plan#>'{intent,lines}'),'writeAllowed',false)
 INTO out_json
 FROM petatoe_p0913.inventory_dispatch_pending p
 JOIN petatoe_p12.finalization_evidence f ON f.issue=p.issue AND f.operation=p.operation AND f.remote_invoice=p.remote_invoice AND f.electronic_status='Valid'
 JOIN public.daftra_p0906_operation_ledger l ON l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice
 JOIN public.daftra_invoice_issue_requests q ON q.id=p.issue AND q.status='complete'
 JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice
 WHERE p.issue=p_issue AND l.plan->>'schemaVersion'='2' AND l.plan->>'issueRequestId'=q.id::text AND l.plan->>'snapshotSha256'=q.snapshot_sha256
 AND q.snapshot_sha256=encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 AND l.plan#>>'{intent,branchId}'='1' AND l.plan#>>'{intent,storeId}'=p.store_id::text
 AND (l.plan#>>'{intent,sourceId}',p.store_id::text) IN (('1','2'),('2','3'))
 AND coalesce(l.plan#>>'{intent,invoiceDate}',l.plan#>>'{intent,executionDate}')=i.invoice_date::text
 AND EXISTS(SELECT 1 FROM jsonb_array_elements(l.plan#>'{intent,lines}') x WHERE x->'stock'='true'::jsonb);
 RETURN coalesce(out_json,jsonb_build_object('code','P0927_INVENTORY_SCOPE_HOLD','writeAllowed',false));
END $function$
$base26$ THEN RAISE EXCEPTION 'P0932C_BASELINE_26'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0927_inventory_workspace(integer,integer)'::regprocedure),chr(13),'') IS DISTINCT FROM $base27$CREATE OR REPLACE FUNCTION public.daftra_p0927_inventory_workspace(p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE out_rows jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
 OR public.has_screen_permission('daftraInventory','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0927_WAREHOUSE_DENIED' USING ERRCODE='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 100000 THEN RAISE EXCEPTION 'P0927_PAGE_HOLD' USING ERRCODE='22023'; END IF;
 SELECT coalesce(jsonb_agg(z.item ORDER BY z.recorded_at DESC,z.issue),'[]'::jsonb) INTO out_rows FROM (
 SELECT p.issue,p.recorded_at,jsonb_build_object(
 'issueId',p.issue,'invoiceNumber',i.invoice_number,'remoteInvoice',p.remote_invoice::text,'requestNumber',q.snapshot->'requestNumber',
 'invoiceDate',i.invoice_date,'executionDate',l.plan#>>'{intent,executionDate}','storeId',p.store_id::text,'routeName',l.plan#>>'{intent,routeName}',
 'observedDeliveryStatus',p.observed_delivery_status,'observedAt',p.recorded_at,
 'dispatchState',CASE WHEN ie.issue IS NOT NULL THEN 'posted_verified' WHEN p.observed_delivery_status='3' THEN 'pending' ELSE 'review_required' END,
 'requisitionId',ie.requisition::text,'stockJournalId',ie.stock_journal::text,
 'lines',(SELECT jsonb_agg(jsonb_build_object('productId',a.product_id,'quantity',a.qty,'name',coalesce((SELECT max(c.crm_name) FROM public.daftra_p0906_catalog_candidates c WHERE c.kind='item' AND c.branch_id=1 AND c.daftra_id::text=a.product_id),a.product_id)) ORDER BY a.product_id) FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(l.plan#>'{intent,lines}') x WHERE x->'stock'='true'::jsonb GROUP BY 1) a)) item
 FROM petatoe_p0913.inventory_dispatch_pending p
 JOIN petatoe_p12.finalization_evidence f ON f.issue=p.issue AND f.operation=p.operation AND f.remote_invoice=p.remote_invoice
 JOIN public.daftra_p0906_operation_ledger l ON l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice
 JOIN public.daftra_invoice_issue_requests q ON q.id=p.issue AND q.status='complete'
 JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice
 LEFT JOIN petatoe_p0913.inventory_finalization_evidence ie ON ie.issue=p.issue AND ie.operation=p.operation AND ie.remote_invoice=p.remote_invoice
 ORDER BY p.recorded_at DESC,p.issue LIMIT p_limit OFFSET p_offset
 ) z;
 RETURN jsonb_build_object('code','P0927_INVENTORY_WORKSPACE','rows',out_rows,'writeAllowed',false,'limit',p_limit,'offset',p_offset);
END $function$
$base27$ THEN RAISE EXCEPTION 'P0932C_BASELINE_27'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0927_warehouse_workflow(uuid,uuid,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base28$CREATE OR REPLACE FUNCTION public.daftra_p0927_warehouse_workflow(p_actor uuid, p_issue uuid, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE p petatoe_p0913.inventory_dispatch_pending%ROWTYPE; a petatoe_p0913.warehouse_actions%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; plan jsonb; stock jsonb; ev jsonb; act uuid; kind text; issue_day date; r bigint; j bigint; movement jsonb; output jsonb;
BEGIN
 IF p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') OR p_action NOT IN ('read','request','approve','cancel','verify_dispatch','verify_transfer') OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'WAREHOUSE_AUTH_OR_INPUT' USING ERRCODE='42501'; END IF;
 SELECT * INTO p FROM petatoe_p0913.inventory_dispatch_pending WHERE issue=p_issue FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','P0927_WORKFLOW_SCOPE_HOLD'); END IF;
 SELECT e.* INTO STRICT f FROM petatoe_p12.finalization_evidence e JOIN public.daftra_invoice_issue_requests q ON q.id=e.issue AND q.status='complete' JOIN public.sales_invoices i ON i.id=e.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice WHERE e.issue=p.issue AND e.operation=p.operation AND e.remote_invoice=p.remote_invoice;
 SELECT l.plan,i.invoice_date INTO STRICT plan,issue_day FROM public.daftra_p0906_operation_ledger l JOIN public.sales_invoices i ON i.id=f.local_invoice WHERE l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice AND l.plan->>'issueRequestId'=p.issue::text AND l.plan#>>'{intent,storeId}'=p.store_id::text;
 SELECT jsonb_agg(jsonb_build_object('productId',product_id,'quantity',qty) ORDER BY product_id) INTO stock FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(plan#>'{intent,lines}') x WHERE x->'stock'='true'::jsonb GROUP BY 1) s;
 IF stock IS NULL THEN RAISE EXCEPTION 'WAREHOUSE_STOCK_SCOPE'; END IF;
 IF p_action='request' THEN
  kind:=p_payload->>'kind';ev:=p_payload->'plan';
  IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND state IN ('requested','approved')) OR kind NOT IN ('dispatch','transfer') OR jsonb_typeof(ev) IS DISTINCT FROM 'object' OR ev->>'destinationStore' IS DISTINCT FROM p.store_id::text OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'WAREHOUSE_REQUEST_HOLD'; END IF;
  IF kind='transfer' THEN
   IF coalesce(ev->>'sourceStore','') NOT IN ('1','2','3') OR ev->>'sourceStore'=p.store_id::text OR jsonb_typeof(ev->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(ev->'lines') NOT BETWEEN 1 AND 100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ev->'lines') x WHERE jsonb_typeof(x->'quantity') IS DISTINCT FROM 'number' OR coalesce(x->>'quantity','') !~ '^[1-9][0-9]{0,8}$' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(stock) s WHERE s->>'productId'=x->>'productId' AND (s->>'quantity')::numeric >= (x->>'quantity')::numeric)) OR (SELECT count(DISTINCT x->>'productId') FROM jsonb_array_elements(ev->'lines') x)<>jsonb_array_length(ev->'lines') THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_PLAN_HOLD';END IF;
  ELSIF ev ? 'lines' OR ev ? 'sourceStore' THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_PLAN_HOLD'; END IF;
  INSERT INTO petatoe_p0913.warehouse_actions(issue,kind,plan,requested_by) VALUES(p_issue,kind,ev,p_actor);
 ELSIF p_action IN ('approve','cancel','verify_transfer') THEN
  IF coalesce(p_payload->>'actionId','') !~ '^[a-f0-9-]{36}$' THEN RAISE EXCEPTION 'WAREHOUSE_ACTION_ID'; END IF;
  act:=(p_payload->>'actionId')::uuid;SELECT * INTO STRICT a FROM petatoe_p0913.warehouse_actions WHERE id=act AND issue=p_issue FOR UPDATE;
  IF p_action='approve' THEN
   IF a.state<>'requested' OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN RAISE EXCEPTION 'WAREHOUSE_APPROVE_HOLD';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='approved',approved_by=p_actor,approved_at=clock_timestamp() WHERE id=act;
  ELSIF p_action='cancel' THEN
   IF a.state<>'requested' AND NOT(a.state='approved' AND a.kind='transfer' AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c WHERE c.action_id=a.id)) THEN RAISE EXCEPTION 'WAREHOUSE_CANCEL_HOLD';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='cancelled' WHERE id=act;
  ELSE
   ev:=p_payload->'proof';
   IF a.kind<>'transfer' OR a.state<>'approved' OR ev->>'sourceStore' IS DISTINCT FROM a.plan->>'sourceStore' OR ev->>'destinationStore' IS DISTINCT FROM a.plan->>'destinationStore' OR ev->'stockLines' IS DISTINCT FROM a.plan->'lines' THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_VERIFY_HOLD';END IF;
  END IF;
 ELSIF p_action='verify_dispatch' THEN
  ev:=p_payload->'proof';
  IF ev->>'remoteInvoice' IS DISTINCT FROM p.remote_invoice::text OR ev->>'storeId' IS DISTINCT FROM p.store_id::text OR ev->'stockLines' IS DISTINCT FROM stock THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_VERIFY_HOLD';END IF;
 END IF;
 IF p_action IN ('verify_transfer','verify_dispatch') THEN
  -- Serialize the two proof families across invoices before checking unique remote IDs.
  PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
  PERFORM pg_advisory_xact_lock(92702,1);
  IF jsonb_typeof(ev) IS DISTINCT FROM 'object' OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockJournalId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockCost','') !~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' OR (ev->>'stockCost')::numeric<=0 OR coalesce(ev->>'postingDate','') !~ '^\d{4}-\d{2}-\d{2}$' OR (ev->>'postingDate')::date<issue_day OR (ev->>'postingDate')::date>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR jsonb_typeof(ev->'movementIds') IS DISTINCT FROM 'array' OR jsonb_array_length(ev->'movementIds') NOT BETWEEN 1 AND 200 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ev->'movementIds') x WHERE jsonb_typeof(x) IS DISTINCT FROM 'string' OR (x#>>'{}') !~ '^[1-9][0-9]{0,14}$') OR (SELECT count(DISTINCT x) FROM jsonb_array_elements(ev->'movementIds') x)<>jsonb_array_length(ev->'movementIds') THEN RAISE EXCEPTION 'WAREHOUSE_PROOF_HOLD';END IF;
  r:=(ev->>'requisitionId')::bigint;j:=(ev->>'stockJournalId')::bigint;
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE invoice_journal=j OR payment_journal=j) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE payment_journal=j) THEN RAISE EXCEPTION 'WAREHOUSE_JOURNAL_COLLISION'; END IF;
  IF p_action='verify_transfer' THEN
   IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE requisition=r OR stock_journal=j) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_movements WHERE movement_id IN (SELECT (x#>>'{}')::bigint FROM jsonb_array_elements(ev->'movementIds') x)) OR jsonb_array_length(ev->'movementIds')<2*jsonb_array_length(a.plan->'lines') THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_COLLISION';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='verified',proof=ev,verified_at=clock_timestamp(),remote_requisition=r,stock_journal=j WHERE id=act;
   INSERT INTO petatoe_p0913.warehouse_transfer_movements(movement_id,action_id) SELECT (x#>>'{}')::bigint,act FROM jsonb_array_elements(ev->'movementIds') x;
  ELSE
   IF EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND kind='transfer' AND state IN ('requested','approved')) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE kind='transfer' AND (remote_requisition=r OR stock_journal=j)) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_movements WHERE movement_id IN (SELECT (x#>>'{}')::bigint FROM jsonb_array_elements(ev->'movementIds') x)) OR jsonb_array_length(ev->'movementIds')<jsonb_array_length(stock) THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_COLLISION';END IF;
   IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN
    IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue AND proof=ev AND requisition=r AND stock_journal=j) THEN RAISE EXCEPTION 'WAREHOUSE_PROOF_CHANGED';END IF;
   ELSE
    INSERT INTO petatoe_p0913.inventory_finalization_evidence(issue,operation,remote_invoice,requisition,stock_journal,store_id,stock_cost,proof) VALUES(p.issue,p.operation,p.remote_invoice,r,j,p.store_id,(ev->>'stockCost')::numeric,ev);
    INSERT INTO petatoe_p0913.inventory_finalization_movements(movement_id,issue) SELECT (x#>>'{}')::bigint,p_issue FROM jsonb_array_elements(ev->'movementIds') x;
   END IF;
   IF EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND kind='dispatch' AND state IN ('requested','approved') AND plan->>'requisitionId' IS DISTINCT FROM r::text) THEN RAISE EXCEPTION 'WAREHOUSE_ORIGINAL_REQUISITION_CHANGED';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='verified',proof=ev,verified_at=clock_timestamp(),remote_requisition=r,stock_journal=j WHERE issue=p_issue AND kind='dispatch' AND state IN ('requested','approved') AND plan->>'requisitionId'=r::text;
  END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',w.id,'kind',w.kind,'state',w.state,'plan',w.plan,'reference',CASE WHEN w.kind='transfer' THEN 'PETATOE-TRANSFER-'||w.id::text END,'requestedAt',w.requested_at,'approvedAt',w.approved_at,'verifiedAt',w.verified_at,'remoteRequisition',w.remote_requisition::text,'stockJournal',w.stock_journal::text,'remoteClaim',EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c WHERE c.action_id=w.id)) ORDER BY w.requested_at DESC),'[]'::jsonb) INTO output FROM (SELECT * FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue ORDER BY requested_at DESC LIMIT 100) w;
 RETURN jsonb_build_object('code','P0927_WORKFLOW_LOCAL','state',CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN 'posted_verified' ELSE 'pending' END,'actions',output);
END $function$
$base28$ THEN RAISE EXCEPTION 'P0932C_BASELINE_28'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0928_later_collection_port(uuid,uuid,bigint,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base29$CREATE OR REPLACE FUNCTION public.daftra_p0928_later_collection_port(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare is_contract boolean; result jsonb;
begin
 if not exists(select 1 from public.user_profiles p where p.id=p_actor and p.is_active and p.role='super_admin') then raise exception 'P0928_LATER_DENIED' using errcode='42501';end if;
 select exists(select 1 from public.daftra_invoice_issue_requests q join public.p10_contract_sessions s on s.request_id=q.request_id where q.id=p_issue) into is_contract;
 if is_contract and (p_action is distinct from 'status' or p_payload is not null) then raise exception 'P10_CONTRACT_LATER_COLLECTION_FORBIDDEN' using errcode='23514';end if;
 result:=public.p10_p0928_later_collection_internal(p_actor,p_issue,p_revision,p_action,p_payload);
 if is_contract then return jsonb_set(result,'{canSend}','false'::jsonb,true);end if;
 return result;
end $function$
$base29$ THEN RAISE EXCEPTION 'P0932C_BASELINE_29'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0929_correction_port(uuid,uuid,bigint,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base30$CREATE OR REPLACE FUNCTION public.daftra_p0929_correction_port(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; o jsonb; x jsonb; m jsonb; plan jsonb; rr bigint; rj bigint; pay bigint; pj bigint; rc petatoe_p0913.correction_receipts%ROWTYPE;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0929C_DENIED' USING ERRCODE='42501';END IF;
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
$base30$ THEN RAISE EXCEPTION 'P0932C_BASELINE_30'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0929_refund_port(uuid,uuid,bigint,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base31$CREATE OR REPLACE FUNCTION public.daftra_p0929_refund_port(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE;q public.daftra_invoice_issue_requests%ROWTYPE;f petatoe_p12.finalization_evidence%ROWTYPE;r petatoe_p0913.refund_operations%ROWTYPE;sc jsonb; i jsonb; gross numeric; paid numeric; active boolean; exists_row boolean; rid bigint; jid bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0929_DENIED' USING ERRCODE='42501';END IF;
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
$base31$ THEN RAISE EXCEPTION 'P0932C_BASELINE_31'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0930_replacement_history(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base32$CREATE OR REPLACE FUNCTION public.daftra_p0930_replacement_history(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; history jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN
   RAISE EXCEPTION 'P0930_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests
 WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF NOT EXISTS(SELECT 1 FROM public.daftra_integration_settings WHERE singleton AND revision=p_revision)
   OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
   OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN
   RAISE EXCEPTION 'P0930_SCOPE_CHANGED';
 END IF;
 WITH RECURSIVE lineage AS (
   SELECT c.* FROM petatoe_p0913.correction_cycles c WHERE c.replacement_issue=q.id AND c.request_id=q.request_id AND c.state='released'
   UNION ALL
   SELECT c.* FROM petatoe_p0913.correction_cycles c JOIN lineage n ON n.previous_cycle=c.id
   WHERE c.request_id=q.request_id AND c.generation=n.generation-1 AND c.state='released'
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('invoiceId',c.original_remote::text,'refundId',c.remote_refund::text,
    'gross',to_char(c.gross,'FM999999999999990.00'),'payments',coalesce((
      SELECT jsonb_agg(jsonb_build_array(v.invoice_id,v.payment_id) ORDER BY v.payment_id) FROM (
        SELECT c.original_remote::text AS invoice_id,r.original_payment::text AS payment_id FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id
        UNION ALL
        SELECT c.remote_refund::text,r.reverse_payment::text FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id
      ) v), '[]'::jsonb)) ORDER BY c.generation),'[]'::jsonb)
 INTO history FROM lineage c;
 RETURN history;
END $function$
$base32$ THEN RAISE EXCEPTION 'P0932C_BASELINE_32'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0931_confirmation_receipts(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base33$CREATE OR REPLACE FUNCTION public.daftra_p0931_confirmation_receipts(p_request uuid, p_visit uuid)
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
  IF replacement.actor IS DISTINCT FROM auth.uid() OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=auth.uid() AND u.is_active AND u.role='super_admin')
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
$base33$ THEN RAISE EXCEPTION 'P0932C_BASELINE_33'; END IF;
IF replace(pg_get_functiondef('public.daftra_p09_review_issue_handoff(uuid,uuid,uuid[],jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base34$CREATE OR REPLACE FUNCTION public.daftra_p09_review_issue_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); s public.daftra_integration_settings%ROWTYPE; v public.installation_execution_visits%ROWTYPE;
 ids uuid[]; expected uuid[]; day date; blockers text[]:=ARRAY[]::text[]; line_count integer:=0; qty numeric; line_id uuid; item jsonb; line_ids uuid[]:=ARRAY[]::uuid[]; expected_line_ids uuid[]; submitted_line_ids uuid[]; max_qty numeric; positive_count integer:=0; state_digest text;
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=uid AND p.is_active AND p.role='super_admin') OR NOT coalesce(public.has_screen_permission('installationCompletion','edit'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','view'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','add'),false) THEN RAISE EXCEPTION 'P090607B_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 IF p_request IS NULL OR p_visit IS NULL OR coalesce(cardinality(p_expected_visit_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_expected_visit_ids,NULL::uuid) IS NOT NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'P090607B_INVALID_INPUT' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P090607B_INVALID_LINES' USING ERRCODE='22023'; END IF;
 SELECT * INTO v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request;
 IF NOT FOUND THEN RAISE EXCEPTION 'P090607B_SCOPE_NOT_FOUND' USING ERRCODE='22023'; END IF;
 SELECT array_agg(x ORDER BY x) INTO ids FROM unnest(public.get_installation_execution_group_visit_ids(p_request,p_visit)) x;
 SELECT array_agg(x ORDER BY x) INTO expected FROM (SELECT DISTINCT unnest(p_expected_visit_ids) x) q;
 IF cardinality(expected)<>cardinality(p_expected_visit_ids) OR ids IS DISTINCT FROM expected OR coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR NOT coalesce(p_visit=ANY(ids),false) THEN blockers:=array_append(blockers,'GROUP_CHANGED'); END IF;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF day IS NULL OR v.installation_team_id IS NULL OR EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) AND (x.status IS DISTINCT FROM 'بانتظار التأكيد' OR x.installation_team_id IS DISTINCT FROM v.installation_team_id OR (x.completed_at AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day)) THEN blockers:=array_append(blockers,'GROUP_NOT_PENDING'); END IF;
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=p_request AND q.status='awaiting_issue') OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_request_visits q WHERE q.visit_id=ANY(ids)) THEN blockers:=array_append(blockers,'EXISTING_QUEUE'); END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices q WHERE q.installation_request_id=p_request AND (q.installation_execution_visit_id IS NULL OR q.installation_execution_visit_id=ANY(ids)) AND q.status IS DISTINCT FROM 'ملغاة') THEN blockers:=array_append(blockers,'EXISTING_INVOICE'); END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR jsonb_typeof(item->'executedQuantity') IS DISTINCT FROM 'number' OR jsonb_typeof(item->'scheduledQuantity') IS DISTINCT FROM 'number' OR coalesce(item->>'requestServiceId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'P090607B_INVALID_LINE' USING ERRCODE='22023'; END IF;
  line_id:=(item->>'requestServiceId')::uuid; qty:=(item->>'executedQuantity')::numeric;
  IF line_id=ANY(line_ids) THEN RAISE EXCEPTION 'P090607B_DUPLICATE_LINE' USING ERRCODE='22023'; END IF;
  line_ids:=array_append(line_ids,line_id); line_count:=line_count+1;
  IF qty<0 OR qty<>trunc(qty) OR (item->>'scheduledQuantity')::numeric<0 OR (item->>'scheduledQuantity')::numeric<>trunc((item->>'scheduledQuantity')::numeric) THEN RAISE EXCEPTION 'P090607B_INVALID_QUANTITY' USING ERRCODE='22023'; END IF;
  SELECT z.remaining_quantity INTO max_qty FROM public.get_installation_execution_visit_quantity_summary(p_request,p_visit) z WHERE z.request_service_id=line_id;
  IF NOT FOUND OR qty>max_qty OR max_qty IS NULL THEN blockers:=array_append(blockers,'QUANTITY_OR_SERVICE_CHANGED'); END IF;
  IF qty>0 THEN
   positive_count:=positive_count+1;
   IF NOT EXISTS(SELECT 1 FROM public.installation_execution_visit_services x JOIN public.installation_request_services rs ON rs.id=x.request_service_id WHERE x.visit_id=ANY(ids) AND x.request_service_id=line_id AND rs.installation_request_id=p_request) THEN blockers:=array_append(blockers,'SERVICE_NOT_IN_GROUP'); END IF;
  END IF;
 END LOOP;
 SELECT array_agg(DISTINCT z.request_service_id ORDER BY z.request_service_id) INTO expected_line_ids FROM public.get_installation_execution_visit_quantity_summary(p_request,p_visit) z;
 SELECT array_agg(x ORDER BY x) INTO submitted_line_ids FROM unnest(line_ids) x;
 IF expected_line_ids IS DISTINCT FROM submitted_line_ids THEN blockers:=array_append(blockers,'SERVICE_SET_CHANGED'); END IF;
 IF positive_count=0 THEN blockers:=array_append(blockers,'NO_EXECUTED_QUANTITY'); END IF;
 -- Initial protected handoff scope: finish the request, not an outstanding later visit.
 -- The request-level fence would otherwise suspend subsequent scheduling/collection.
 IF EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.installation_request_id=p_request AND NOT(x.id=ANY(coalesce(ids,ARRAY[]::uuid[]))) AND x.status NOT IN ('مؤكدة','ملغاة')) THEN blockers:=array_append(blockers,'OTHER_ACTIVE_VISITS_PILOT_HOLD'); END IF;
 IF EXISTS(SELECT 1 FROM public.installation_request_services rs WHERE rs.installation_request_id=p_request AND rs.quantity IS DISTINCT FROM (coalesce((SELECT sum(vs.executed_quantity) FROM public.installation_execution_visit_services vs JOIN public.installation_execution_visits ev ON ev.id=vs.visit_id WHERE ev.installation_request_id=p_request AND ev.status='مؤكدة' AND NOT(ev.id=ANY(coalesce(ids,ARRAY[]::uuid[]))) AND vs.request_service_id=rs.id),0)+coalesce((SELECT (x->>'executedQuantity')::numeric FROM jsonb_array_elements(p_lines) x WHERE (x->>'requestServiceId')::uuid=rs.id),0))) THEN blockers:=array_append(blockers,'REMAINING_QUANTITY_PILOT_HOLD'); END IF;
 IF NOT EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) AND x.collection_at IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM public.installation_requests x WHERE x.id=p_request AND x.collection_at IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM public.installation_request_collection x WHERE x.installation_request_id=p_request AND x.collected_at IS NOT NULL) THEN blockers:=array_append(blockers,'COLLECTION_STAGE_NOT_RECORDED'); END IF;
 IF EXISTS(SELECT 1 FROM public.installation_request_collection x WHERE x.installation_request_id=p_request AND nullif(btrim(x.invoice_number),'') IS NOT NULL) THEN blockers:=array_append(blockers,'MANUAL_INVOICE_REFERENCE_PRESENT'); END IF;
 -- Bind the preview to current source rows and submitted quantities; never expose the raw source JSON.
 SELECT encode(sha256(convert_to(jsonb_build_object('revision',s.revision,'request',(SELECT to_jsonb(r) FROM public.installation_requests r WHERE r.id=p_request),'visits',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.installation_execution_visits x WHERE x.installation_request_id=p_request),'visitServices',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.installation_execution_visit_services x JOIN public.installation_execution_visits ev ON ev.id=x.visit_id WHERE ev.installation_request_id=p_request),'services',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.installation_request_services x WHERE x.installation_request_id=p_request),'collection',(SELECT jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text) FROM public.installation_request_collection x WHERE x.installation_request_id=p_request),'receipts',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.event_id) FROM public.installation_collection_receipt_evidence x WHERE x.request_id=p_request),'lines',(SELECT jsonb_agg(x ORDER BY x->>'requestServiceId') FROM jsonb_array_elements(p_lines) x))::text,'UTF8')),'hex') INTO state_digest;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN state_digest:=encode(sha256(convert_to(state_digest||':cycle:'||petatoe_p0913.correction_open_cycle(p_request)::text,'UTF8')),'hex');END IF;
 SELECT coalesce(array_agg(DISTINCT x ORDER BY x),ARRAY[]::text[]) INTO blockers FROM unnest(blockers) x;
 RETURN jsonb_build_object('code','P090607B_HANDOFF_REVIEW','mode',s.requested_mode,'revision',s.revision,'requestId',p_request,'visitId',p_visit,'groupVisitIds',coalesce(ids,ARRAY[]::uuid[]),'executionDate',day,'lineCount',line_count,'positiveLineCount',positive_count,'scopeReady',cardinality(blockers)=0,'scopeSha256',state_digest,'blockers',blockers,'pilotEligible',cardinality(blockers)=0 AND s.requested_mode='manual' AND s.revision=4 AND EXISTS(SELECT 1 FROM public.p090607c_internal_pilot p WHERE p.singleton AND p.actor_id=uid AND p.request_id=p_request AND p.visit_id=p_visit AND p.enabled AND p.expires_at>clock_timestamp()),'handoffAllowed',false,'financialApproved',false,'dispatchAllowed',false,'writeAttempts',0);
END $function$
$base34$ THEN RAISE EXCEPTION 'P0932C_BASELINE_34'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_calendar_read(text,date,date)'::regprocedure),chr(13),'') IS DISTINCT FROM $base35$CREATE OR REPLACE FUNCTION public.p10_contract_calendar_read(p_screen text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb; is_admin boolean; total_count bigint;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles p where p.id=auth.uid() and p.is_active)
 or p_screen is null or p_screen not in ('contractsNew','contractsSessions')
 or public.has_screen_permission(p_screen,'view') is distinct from true then raise exception 'P10_CALENDAR_DENIED' using errcode='42501';end if;
 is_admin:=public.current_user_role()='super_admin'::public.app_role;
 if p_screen='contractsNew' and not is_admin then raise exception 'P10_CALENDAR_DENIED' using errcode='42501';end if;
 if not is_admin and public.has_screen_permission('installationSchedule','view') is distinct from true and public.has_screen_permission('installationExecution','view') is distinct from true then raise exception 'P10_CALENDAR_DENIED' using errcode='42501';end if;
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>41 then raise exception 'P10_CALENDAR_RANGE';end if;
 with rows as (
 select v.id,v.scheduled_date as day,v.scheduled_time as slot,v.installation_team_id as team_id,t.name as team_name,
 a.appointment_car_id as car_id,ca.name as car_name,v.status,
 case when s.id is null then 'ordinary' else 'contract' end as kind,
 c.contract_number,s.ordinal,coalesce(oh.state,'none') as hold
 from public.installation_execution_visits v
 join public.installation_requests r on r.id=v.installation_request_id
 join public.installation_teams t on t.id=v.installation_team_id
 left join lateral public.installation_team_assignment_at(v.installation_team_id,v.scheduled_date) a on true
 left join public.appointment_cars ca on ca.id=a.appointment_car_id
 left join public.p10_contract_sessions s on s.request_id=r.id
 left join public.customer_contracts c on c.id=s.contract_id
 left join public.p10_contract_operational_holds oh on oh.contract_id=s.contract_id and s.request_id=any(oh.request_ids)
 where v.scheduled_date between p_from and p_to and v.scheduled_time is not null
 and public.can_access_installation_request_scope(r.representative_id,v.installation_team_id) is true
 and (s.id is not null or (p_screen='contractsNew' and v.status in ('بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد')))
 ), limited as (select * from rows order by day,slot,team_id,id limit 1500)
 select jsonb_build_object('from',p_from,'to',p_to,'total',(select count(*) from rows),
 'complete',(select count(*) from rows)<=1500,'rows',coalesce((select jsonb_agg(to_jsonb(l) order by l.day,l.slot,l.team_id,l.id) from limited l),'[]'::jsonb)) into result;
 return result;
end $function$
$base35$ THEN RAISE EXCEPTION 'P0932C_BASELINE_35'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_template_archive(uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base36$CREATE OR REPLACE FUNCTION public.p10_contract_template_archive(p_id uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t public.p10_contract_templates%rowtype;
begin
 perform public.p10_assert_admin();select * into t from public.p10_contract_templates where id=p_id for update;
 if not found then raise exception 'P10_TEMPLATE_MISSING';end if;
 if t.archived then return to_jsonb(t);end if;
 if t.revision is distinct from p_revision then raise exception 'P10_TEMPLATE_STALE';end if;
 update public.p10_contract_templates set archived=true,revision=revision+1,actor_id=auth.uid(),updated_at=now() where id=p_id returning * into t;
 insert into public.p10_contract_template_versions(template_id,revision,evidence,actor_id) values(t.id,t.revision,to_jsonb(t),auth.uid());return to_jsonb(t);
end $function$
$base36$ THEN RAISE EXCEPTION 'P0932C_BASELINE_36'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_template_save(uuid,bigint,text,integer,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base37$CREATE OR REPLACE FUNCTION public.p10_contract_template_save(p_id uuid, p_revision bigint, p_name text, p_days integer, p_sessions jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t public.p10_contract_templates%rowtype;s jsonb;l jsonb;clean jsonb:='[]'::jsonb;lines jsonb;n integer;net numeric;discount numeric;
begin
 perform public.p10_assert_admin();
 if p_id is null or p_name is null or length(trim(p_name)) not between 1 and 180 or p_days is null or p_days not between 1 and 3660 or jsonb_typeof(p_sessions) is distinct from 'array' or jsonb_array_length(p_sessions) not between 1 and 120 or octet_length(p_sessions::text)>262144 then raise exception 'P10_INVALID_TEMPLATE';end if;
 for s in select value from jsonb_array_elements(p_sessions) loop
  n:=(s->>'duration')::integer;discount:=(s->>'discount')::numeric;net:=0;lines:='[]'::jsonb;
  if n is null or n not between 1 and 120 or discount is null or discount<0 or discount<>round(discount,2) or jsonb_typeof(s->'services') is distinct from 'array' or jsonb_array_length(s->'services') not between 1 and 100 then raise exception 'P10_INVALID_TEMPLATE_SESSION';end if;
  for l in select value from jsonb_array_elements(s->'services') loop
   if not exists(select 1 from public.installation_service_types where id=(l->>'service_type_id')::uuid and is_active)
    or (l->>'quantity')::numeric is null or (l->>'quantity')::numeric not between 1 and 10000 or (l->>'quantity')::numeric<>trunc((l->>'quantity')::numeric)
    or (l->>'unit_price')::numeric is null or (l->>'unit_price')::numeric not between 0 and 10000000 or (l->>'unit_price')::numeric<>round((l->>'unit_price')::numeric,2)
    or exists(select 1 from jsonb_array_elements(lines) a where a->>'service_type_id'=l->>'service_type_id') then raise exception 'P10_INVALID_TEMPLATE_SERVICE';end if;
   net:=net+(l->>'unit_price')::numeric*(l->>'quantity')::numeric;
   lines:=lines||jsonb_build_array(jsonb_build_object('service_type_id',(l->>'service_type_id')::uuid,'quantity',(l->>'quantity')::integer,'unit_price',to_char((l->>'unit_price')::numeric,'FM999999999999990.00')));
  end loop;
  if discount>net+round(net*.15,2) then raise exception 'P10_INVALID_TEMPLATE_DISCOUNT';end if;
  clean:=clean||jsonb_build_array(jsonb_build_object('duration',n,'discount',to_char(discount,'FM999999999999990.00'),'services',lines));
 end loop;
 -- Explicit allowlist excludes customer data, pets, payments and bookings.
 select * into t from public.p10_contract_templates where id=p_id for update;
 if found then
  if t.archived then raise exception 'P10_TEMPLATE_ARCHIVED';end if;
  if t.name=trim(p_name) and t.duration_days=p_days and t.sessions=clean then return to_jsonb(t);end if;
  if t.revision is distinct from p_revision then raise exception 'P10_TEMPLATE_STALE';end if;
  update public.p10_contract_templates set name=trim(p_name),duration_days=p_days,sessions=clean,revision=revision+1,updated_at=now(),actor_id=auth.uid() where id=p_id returning * into t;
 else
  if coalesce(p_revision,0)<>0 then raise exception 'P10_TEMPLATE_STALE';end if;
  insert into public.p10_contract_templates(id,name,duration_days,sessions,actor_id) values(p_id,trim(p_name),p_days,clean,auth.uid()) returning * into t;
 end if;
 insert into public.p10_contract_template_versions(template_id,revision,evidence,actor_id) values(t.id,t.revision,to_jsonb(t),auth.uid());
 return to_jsonb(t);
end $function$
$base37$ THEN RAISE EXCEPTION 'P0932C_BASELINE_37'; END IF;
IF replace(pg_get_functiondef('public.p10_known_customer_documents_original(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base38$CREATE OR REPLACE FUNCTION public.p10_known_customer_documents_original(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; client bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN
   RAISE EXCEPTION 'P0930_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests
 WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF NOT petatoe_p0913.controlled_mode_active(p_revision) OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
    OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
    OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
    OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 THEN RAISE EXCEPTION 'P0930_SCOPE_CHANGED'; END IF;
 SELECT d.daftra_id INTO STRICT client
 FROM public.daftra_customer_links d WHERE d.crm_id=(q.snapshot->>'customerId')::uuid AND d.branch_id=1;

 RETURN (WITH prior AS (
   SELECT a.id,f.remote_invoice,f.remote_payment,l.plan
   FROM public.daftra_invoice_issue_requests a
   JOIN petatoe_p12.finalization_evidence f ON f.issue=a.id
   JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation AND l.state='complete' AND l.remote_id=f.remote_invoice
   JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.status='صادرة' AND NOT i.is_without_invoice
   WHERE a.id<>q.id AND a.request_id<>q.request_id AND a.status='complete'
     AND a.snapshot->>'customerId'=q.snapshot->>'customerId' AND f.electronic_status='Valid'
     AND l.plan#>>'{intent,clientId}'=client::text AND l.plan->>'issueRequestId'=a.id::text
     AND l.plan->>'snapshotSha256'=a.snapshot_sha256
 ), receipt AS (
   SELECT p.remote_invoice,p.remote_payment AS id,p.plan#>'{paymentEvents,0}' AS proof
   FROM prior p WHERE p.remote_payment IS NOT NULL
   UNION ALL
   SELECT p.remote_invoice,e.remote_payment,e.proof FROM prior p
   JOIN petatoe_p0913.collection_payment_evidence e ON e.issue=p.id
   UNION ALL
   SELECT p.remote_invoice,e.remote_payment,
     jsonb_build_object('reference','PETATOE-PAY-'||e.id::text,'method',e.method,'treasuryId',e.treasury_id::text,'amount',e.amount,'date',e.paid_date::text)
   FROM prior p JOIN petatoe_p0913.later_collection_receipts e ON e.issue=p.id WHERE e.state='complete'
 )
 SELECT jsonb_build_object(
  'invoices',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.remote_invoice::text,'reference',p.plan#>>'{intent,reference}',
    'day',coalesce(p.plan#>>'{intent,invoiceDate}',p.plan#>>'{intent,executionDate}'),'gross',p.plan#>>'{intent,gross}')) FROM prior p),'[]'::jsonb),
  'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('invoiceId',r.remote_invoice::text,'id',r.id::text,'reference',r.proof->>'reference',
    'method',r.proof->>'method','treasuryId',r.proof->>'treasuryId','amount',r.proof->>'amount','day',r.proof->>'date')) FROM receipt r),'[]'::jsonb)
 ));
END;
$function$
$base38$ THEN RAISE EXCEPTION 'P0932C_BASELINE_38'; END IF;
IF replace(pg_get_functiondef('public.p10_p0928_later_collection_internal(uuid,uuid,bigint,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base39$CREATE OR REPLACE FUNCTION public.p10_p0928_later_collection_internal(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; c petatoe_p0913.collection_finalization%ROWTYPE; l petatoe_p0913.later_collection_receipts%ROWTYPE; sc jsonb; rows jsonb; due numeric; n integer; can_send boolean; a numeric; meth text; ref text; dt date; tr bigint; rp bigint; pj bigint; result jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0928_LATER_DENIED' USING ERRCODE='42501'; END IF;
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
$base39$ THEN RAISE EXCEPTION 'P0932C_BASELINE_39'; END IF;
END $check$;
-- Explicit actor permission checks for trusted Edge ports; never impersonate auth.uid().
CREATE FUNCTION petatoe_p0913.actor_screen_p0932c(p_actor uuid,p_screen text,p_action text) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=p_actor AND u.is_active IS TRUE AND (u.role='super_admin' OR EXISTS(
 SELECT 1 FROM public.role_screen_permissions m JOIN public.app_screens s ON s.screen_key=m.screen_key AND s.is_active
 WHERE m.role=u.role AND m.screen_key=p_screen AND CASE p_action WHEN 'view' THEN m.can_view WHEN 'add' THEN m.can_add WHEN 'edit' THEN m.can_edit WHEN 'delete' THEN m.can_delete ELSE false END)))
 $f$;
CREATE FUNCTION petatoe_p0913.actor_visit_scope_p0932c(p_actor uuid,p_request uuid,p_ids uuid[]) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT coalesce(cardinality(p_ids),0) BETWEEN 1 AND 100 AND array_position(p_ids,NULL::uuid) IS NULL AND EXISTS(
 SELECT 1 FROM public.user_profiles u JOIN public.installation_requests r ON r.id=p_request
 LEFT JOIN public.installation_data_access_profiles ap ON ap.user_id=u.id
 WHERE u.id=p_actor AND u.is_active IS TRUE AND
 (SELECT count(*) FROM public.installation_execution_visits v WHERE v.id=ANY(p_ids) AND v.installation_request_id=r.id AND CASE
 WHEN u.role='super_admin' THEN true
 WHEN u.role='viewer' THEN v.installation_team_id IS NOT NULL AND EXISTS(SELECT 1 FROM public.installation_team_access t WHERE t.user_id=u.id AND t.installation_team_id=v.installation_team_id)
 WHEN ap.access_mode='all' THEN true
 WHEN r.representative_id IS NOT NULL THEN u.representative_id=r.representative_id OR (coalesce(ap.access_mode,'own')='selected' AND EXISTS(SELECT 1 FROM public.installation_data_access_representatives ar WHERE ar.user_id=u.id AND ar.representative_id=r.representative_id))
 WHEN u.role::text='sales_representative' THEN false
 ELSE (petatoe_p0913.actor_screen_p0932c(u.id,'installationRequestNew','add') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationRequests','view') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationRequests','edit') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationSchedule','view') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationSchedule','edit') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationCompletion','view') OR petatoe_p0913.actor_screen_p0932c(u.id,'installationReports','view'))
 END)=cardinality(p_ids))
 $f$;
CREATE FUNCTION petatoe_p0913.invoice_actor_p0932c(p_actor uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.actor_screen_p0932c(p_actor,'installationCompletion','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'installationCompletion','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraIssueInvoice','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraIssueInvoice','add') AND petatoe_p0913.actor_screen_p0932c(p_actor,'salesInvoices','add')
 $f$;
CREATE FUNCTION petatoe_p0913.invoice_visit_p0932c(p_actor uuid,p_request uuid,p_visit uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.invoice_actor_p0932c(p_actor) AND EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=p_visit AND v.installation_request_id=p_request) AND petatoe_p0913.actor_visit_scope_p0932c(p_actor,p_request,public.get_installation_execution_group_visit_ids(p_request,p_visit))
 $f$;
CREATE FUNCTION petatoe_p0913.issue_data_scope_p0932c(p_actor uuid,p_issue uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.id=p_issue AND petatoe_p0913.actor_visit_scope_p0932c(p_actor,q.request_id,q.visit_ids))
 $f$;
CREATE FUNCTION petatoe_p0913.invoice_issue_p0932c(p_actor uuid,p_issue uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.invoice_actor_p0932c(p_actor) AND EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.id=p_issue AND q.actor_id=p_actor AND petatoe_p0913.actor_visit_scope_p0932c(p_actor,q.request_id,q.visit_ids))
 $f$;
CREATE FUNCTION petatoe_p0913.correction_actor_p0932c(p_actor uuid,p_issue uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) AND petatoe_p0913.actor_screen_p0932c(p_actor,'salesInvoices','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraCorrection','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraCorrection','add') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraCorrection','edit')
 $f$;
CREATE FUNCTION petatoe_p0913.return_actor_p0932c(p_actor uuid,p_issue uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) AND petatoe_p0913.actor_screen_p0932c(p_actor,'salesInvoices','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraFullReturn','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraFullReturn','add')
 $f$;
CREATE FUNCTION petatoe_p0913.later_actor_p0932c(p_actor uuid,p_issue uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) AND petatoe_p0913.actor_screen_p0932c(p_actor,'salesInvoices','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraIssueInvoice','edit') AND petatoe_p0913.actor_screen_p0932c(p_actor,'installationExecution','edit')
 $f$;
CREATE FUNCTION petatoe_p0913.warehouse_actor_p0932c(p_actor uuid,p_issue uuid,p_action text) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.issue_data_scope_p0932c(p_actor,p_issue) AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraInventory','view') AND CASE
 WHEN p_action='read' THEN true
 WHEN p_action='request' THEN petatoe_p0913.actor_screen_p0932c(p_actor,'daftraStockRequest','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraStockRequest','add')
 WHEN p_action IN ('approve','cancel','claim') THEN petatoe_p0913.actor_screen_p0932c(p_actor,'daftraStockApprove','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraStockApprove','edit')
 WHEN p_action IN ('verify_dispatch','verify_transfer') THEN petatoe_p0913.actor_screen_p0932c(p_actor,'daftraStockReceive','view') AND petatoe_p0913.actor_screen_p0932c(p_actor,'daftraStockReceive','edit')
 ELSE false END
 $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.actor_screen_p0932c(uuid,text,text),petatoe_p0913.actor_visit_scope_p0932c(uuid,uuid,uuid[]),petatoe_p0913.invoice_actor_p0932c(uuid),petatoe_p0913.invoice_visit_p0932c(uuid,uuid,uuid),petatoe_p0913.issue_data_scope_p0932c(uuid,uuid),petatoe_p0913.invoice_issue_p0932c(uuid,uuid),petatoe_p0913.correction_actor_p0932c(uuid,uuid),petatoe_p0913.return_actor_p0932c(uuid,uuid),petatoe_p0913.later_actor_p0932c(uuid,uuid),petatoe_p0913.warehouse_actor_p0932c(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.daftra_p0932_customer_actor_check(p_actor uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
 SELECT auth.role()='service_role' AND petatoe_p0913.invoice_actor_p0932c(p_actor)
 $f$;
REVOKE ALL ON FUNCTION public.daftra_p0932_customer_actor_check(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0932_customer_actor_check(uuid) TO service_role;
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
END $function$;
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
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 r:=petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 IF r->>'operationId' IS DISTINCT FROM p_operation::text OR r->>'fingerprint' IS DISTINCT FROM p_fingerprint OR r->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'P0913_RESERVATION_CONFLICT'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 expected_plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF (expected_plan->>'schemaVersion'='3' OR expected_plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4')) AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
 IF l.kind<>'invoice' OR l.state<>'reserved' OR l.revision<>0 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR l.plan IS DISTINCT FROM expected_plan THEN RAISE EXCEPTION 'P0913_LEDGER'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim WHERE operation_id=l.id OR issue_id=q.id) THEN RAISE EXCEPTION 'P0913_NO_REPLAY'; END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,0,l.fingerprint,p_actor,'claim');
 INSERT INTO petatoe_p0913.dispatch_claim(operation_id,issue_id,actor_id,fingerprint,settings_revision) VALUES(l.id,q.id,p_actor,l.fingerprint,p_revision) RETURNING * INTO a;
 RETURN jsonb_build_object('operationId',a.operation_id,'ticket',a.ticket,'fingerprint',a.fingerprint,'state','sent_unknown','dispatchAllowed',false,'consumeRequired',true);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.consume_ticket(p_issue uuid, p_operation uuid, p_actor uuid, p_ticket uuid, p_fingerprint text, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; c petatoe_p0913.dispatch_claim%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; verified jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR NOT ((s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled FOR SHARE)) OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 SELECT * INTO STRICT c FROM petatoe_p0913.dispatch_claim WHERE operation_id=p_operation FOR UPDATE;
 IF c.issue_id IS DISTINCT FROM p_issue OR c.actor_id IS DISTINCT FROM p_actor OR c.ticket IS DISTINCT FROM p_ticket OR c.fingerprint IS DISTINCT FROM p_fingerprint OR c.settings_revision IS DISTINCT FROM p_revision OR c.consumed_at IS NOT NULL OR c.claimed_at<=clock_timestamp()-interval '20 seconds' THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 IF l.kind<>'invoice' OR l.state<>'sent_unknown' OR l.revision<>1 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR coalesce(l.plan#>>'{intent,issueDate}',l.plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_SCOPE_CHANGED'; END IF;
 IF (l.plan->>'schemaVersion'='3' OR l.plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4')) AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
 verified:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF verified->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR verified->>'operationId' IS DISTINCT FROM l.id::text OR verified->>'fingerprint' IS DISTINCT FROM l.fingerprint THEN RAISE EXCEPTION 'P0913_PLAN_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 UPDATE petatoe_p0913.dispatch_claim SET consumed_at=clock_timestamp() WHERE operation_id=p_operation AND consumed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 RETURN jsonb_build_object('consumed',true,'operationId',l.id,'fingerprint',l.fingerprint,'plan',l.plan);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_scope_allowed(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_scope text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision
 WHERE c.singleton AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) AND c.actor_id=p_actor AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.settings_revision=p_revision AND c.scope_sha256=p_scope
 AND (c.plan_schema_version IN (1,3) OR (c.plan_schema_version=2 AND ((c.service_only AND (petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR (petatoe_p0913.multi_service_scope_safe(p_request,p_visit) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor AND a.execution_date=c.execution_date)))) OR (NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision)))))
 AND (c.execution_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR (c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision) AND c.execution_date<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',c.execution_date::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND (c.authorized_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) OR (c.service_only AND c.plan_schema_version=2 AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor AND a.execution_date=c.execution_date AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date))) AND c.expires_at>clock_timestamp()
 AND petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit))
$function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.customer_operation_step_direct(p_approval uuid, p_action text, p_fresh_coverage text DEFAULT NULL::text, p_remote_id bigint DEFAULT NULL::bigint, p_remote jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE a petatoe_p0913.customer_operation_approval%ROWTYPE; o petatoe_p0913.customer_operation_ledger%ROWTYPE;
 s public.daftra_integration_settings%ROWTYPE; ident jsonb; identity_hash text; remote_hash text; phone_hash text; rn text; rp text; rs text; existing bigint;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('reserve','claim','verify','link') THEN RAISE EXCEPTION 'CUSTOMER_ACTION_HOLD'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT * INTO STRICT a FROM petatoe_p0913.customer_operation_approval WHERE approval_id=p_approval FOR UPDATE;
 -- Only the server-side direct-read wrappers call this private helper.
 IF s.requested_mode<>'manual' OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'CUSTOMER_LIVE_HOLD'; END IF;
 IF a.settings_revision<>s.revision OR a.observed_at>clock_timestamp() OR petatoe_p0913.invoice_visit_p0932c(a.actor_id,a.request_id,a.visit_id) IS NOT TRUE THEN RAISE EXCEPTION 'CUSTOMER_APPROVAL_HOLD'; END IF;
 IF p_action IN ('reserve','claim','verify') AND coalesce(p_fresh_coverage,'') !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'CUSTOMER_COVERAGE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||a.crm_id::text,0)) THEN RAISE EXCEPTION 'CUSTOMER_BUSY'; END IF;
 PERFORM 1 FROM public.installation_requests WHERE id=a.request_id AND customer_id=a.crm_id FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_REQUEST_HOLD'; END IF;
 PERFORM 1 FROM public.installation_execution_visits WHERE id=a.visit_id AND installation_request_id=a.request_id AND status='بانتظار التأكيد' AND completed_at IS NOT NULL AND confirmed_at IS NULL AND (completed_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date FOR SHARE;
 IF NOT FOUND OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=a.request_id) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=a.request_id) THEN RAISE EXCEPTION 'CUSTOMER_VISIT_HOLD'; END IF;
 PERFORM 1 FROM public.customers WHERE id=a.crm_id FOR SHARE;
 ident:=petatoe_p0913.customer_operation_identity(a.crm_id);
 identity_hash:=encode(sha256(convert_to(ident::text,'UTF8')),'hex');
 IF identity_hash IS DISTINCT FROM a.identity_sha256 THEN RAISE EXCEPTION 'CUSTOMER_IDENTITY_CHANGED'; END IF;
 LOCK TABLE public.daftra_customer_links IN SHARE ROW EXCLUSIVE MODE;
 SELECT daftra_id INTO existing FROM public.daftra_customer_links WHERE crm_id=a.crm_id;
 SELECT * INTO o FROM petatoe_p0913.customer_operation_ledger WHERE crm_id=a.crm_id FOR UPDATE;
 IF FOUND AND ROW(o.request_id,o.visit_id,o.actor_id,o.settings_revision,o.identity_sha256,o.independent_coverage_sha256,o.observed_at,o.expires_at,o.action_kind) IS DISTINCT FROM ROW(a.request_id,a.visit_id,a.actor_id,a.settings_revision,a.identity_sha256,a.coverage_sha256,a.observed_at,a.expires_at,a.action_kind) THEN RAISE EXCEPTION 'CUSTOMER_LEDGER_SCOPE_HOLD'; END IF;
 IF o.state='linked' AND existing=o.remote_id AND p_action='link' THEN RETURN jsonb_build_object('state','linked','replay',true,'operationId',o.operation_id,'dispatchAllowed',false); END IF;
 IF existing IS NOT NULL THEN RAISE EXCEPTION 'CUSTOMER_LINK_EXISTS'; END IF;
 IF p_action='reserve' THEN
  IF p_fresh_coverage IS DISTINCT FROM a.coverage_sha256 OR p_remote_id IS NOT NULL OR p_remote IS NOT NULL OR o.operation_id IS NOT NULL THEN RAISE EXCEPTION 'CUSTOMER_RESERVE_HOLD'; END IF;
  INSERT INTO petatoe_p0913.customer_operation_ledger(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,independent_coverage_sha256,observed_at,expires_at,action_kind)
   VALUES(a.crm_id,a.request_id,a.visit_id,a.actor_id,a.settings_revision,a.identity_sha256,a.coverage_sha256,a.observed_at,a.expires_at,a.action_kind) RETURNING * INTO o;
  FOR phone_hash IN SELECT DISTINCT encode(sha256(convert_to(v,'UTF8')),'hex') FROM unnest(ARRAY[ident->>'primary',ident->>'secondary']) v WHERE v IS NOT NULL ORDER BY 1 LOOP
   INSERT INTO petatoe_p0913.customer_operation_phone_claims(phone_sha256,operation_id) VALUES(phone_hash,o.operation_id);
  END LOOP;
 ELSIF p_action='claim' THEN
  IF o.state IS DISTINCT FROM 'reserved' OR a.action_kind<>'create' OR p_fresh_coverage IS DISTINCT FROM a.coverage_sha256 OR p_remote_id IS NOT NULL OR p_remote IS NOT NULL THEN RAISE EXCEPTION 'CUSTOMER_CLAIM_HOLD'; END IF;
  UPDATE petatoe_p0913.customer_operation_ledger SET state='create_unknown',claimed_at=clock_timestamp() WHERE operation_id=o.operation_id RETURNING * INTO o;
 ELSIF p_action='verify' THEN
  IF NOT coalesce((o.state='create_unknown' AND a.action_kind='create') OR (o.state='reserved' AND a.action_kind='match' AND p_remote_id=a.expected_remote_id AND p_fresh_coverage=a.coverage_sha256),false)
   OR p_remote_id IS NULL OR p_remote_id<1 OR p_remote_id>9007199254740991 OR jsonb_typeof(p_remote) IS DISTINCT FROM 'object'
   OR p_remote->>'id' IS DISTINCT FROM p_remote_id::text OR p_remote->>'branch_id' IS DISTINCT FROM '1' OR p_remote->>'suspend' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'CUSTOMER_VERIFY_HOLD'; END IF;
  rn:=lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g'));
  rp:=petatoe_p0913.customer_operation_phone(p_remote->>'phone1');rs:=petatoe_p0913.customer_operation_phone(p_remote->>'phone2');
  IF rn IS DISTINCT FROM ident->>'name' OR NOT coalesce((ident->>'primary') IN (rp,rs),false)
   OR ((ident->>'secondary') IS NOT NULL AND NOT coalesce((ident->>'secondary') IN (rp,rs),false))
   OR EXISTS(SELECT 1 FROM public.daftra_customer_links WHERE daftra_id=p_remote_id) THEN RAISE EXCEPTION 'CUSTOMER_REMOTE_IDENTITY_HOLD'; END IF;
  remote_hash:=encode(sha256(convert_to(p_remote::text,'UTF8')),'hex');
  UPDATE petatoe_p0913.customer_operation_ledger SET state='verified',remote_id=p_remote_id,remote_evidence_sha256=remote_hash,verified_at=clock_timestamp() WHERE operation_id=o.operation_id RETURNING * INTO o;
 ELSE
  IF o.state IS DISTINCT FROM 'verified' OR p_remote_id IS DISTINCT FROM o.remote_id OR p_remote IS NULL OR encode(sha256(convert_to(p_remote::text,'UTF8')),'hex') IS DISTINCT FROM o.remote_evidence_sha256 OR EXISTS(SELECT 1 FROM public.daftra_customer_links WHERE daftra_id=o.remote_id) THEN RAISE EXCEPTION 'CUSTOMER_LINK_HOLD'; END IF;
  INSERT INTO public.daftra_customer_links(crm_id,daftra_id,branch_id,linked_by,review_fingerprint) VALUES(a.crm_id,o.remote_id,1,a.actor_id,o.remote_evidence_sha256);
  UPDATE petatoe_p0913.customer_operation_ledger SET state='linked',linked_at=clock_timestamp() WHERE operation_id=o.operation_id RETURNING * INTO o;
 END IF;
 RETURN jsonb_build_object('state',o.state,'operationId',o.operation_id,'replay',false,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.finalize_verified_collection(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE;
 e petatoe_p12.finalization_evidence%ROWTYPE; snap jsonb; ready jsonb; intent jsonb; pay jsonb;
 canon uuid; customer uuid; created jsonb; local_id uuid; old_sub text; old_claims text;
 settings_mode text; a public.sales_invoices%ROWTYPE;
BEGIN
 IF p_issue IS NULL OR p_actor IS NULL OR p_operation IS NULL OR current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_FINALIZE_INPUT'; END IF;
 SELECT requested_mode INTO STRICT settings_mode FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 snap:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF l.kind<>'invoice' OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint
 OR snap->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR snap->>'operationId' IS DISTINCT FROM l.id::text
 OR snap->>'fingerprint' IS DISTINCT FROM l.fingerprint OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text
 OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 OR l.plan->>'requestId' IS DISTINCT FROM q.request_id::text OR l.plan->>'anchorVisitId' IS DISTINCT FROM q.anchor_visit_id::text
 THEN RAISE EXCEPTION 'P0913_FINALIZE_SCOPE'; END IF;
 IF q.status='complete' THEN RAISE EXCEPTION 'P0928_COLLECTION_REPLAY_USE_STATUS';END IF;
 IF q.status<>'awaiting_issue' OR l.state<>'remote_verified' OR l.revision IS DISTINCT FROM p_revision OR l.remote_id IS DISTINCT FROM p_remote_invoice
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LEDGER_HOLD'; END IF;
 -- The only caller is an owner-only future trusted adapter. This proof contract is NOT remote proof by itself.
 IF p_remote_invoice IS NULL OR p_remote_invoice<=0 OR p_remote_payment IS NOT NULL OR p_payment_journal IS NOT NULL OR p_invoice_journal IS NULL OR p_invoice_journal<=0 OR p_invoice_number IS NULL OR p_invoice_number !~ '^[A-Za-z0-9/_-]{1,64}$' OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,'remoteInvoice',p_remote_invoice,'invoiceNumber',p_invoice_number,'invoiceJournal',p_invoice_journal,'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true,'accountMappingVerified',true,'taxDetailMatch',true,'issueDateVerified',true)) IS NOT TRUE THEN RAISE EXCEPTION 'P0928_COLLECTION_PROOF_HOLD';END IF;
 intent:=l.plan->'intent';
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) OR NOT petatoe_p0913.collection_proof_matches(l.plan,p_proof) OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan THEN RAISE EXCEPTION 'P0928_COLLECTION_CONTRACT_HOLD';END IF;

 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR (petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE invoice_number=p_invoice_number))
 OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL)
 OR (SELECT count(*) FROM public.installation_request_collection WHERE installation_request_id=q.request_id)<>1
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LOCAL_HOLD'; END IF;
 SELECT v.id INTO STRICT canon FROM public.installation_execution_visits v WHERE v.id=ANY(q.visit_ids) ORDER BY v.visit_no,v.id::text LIMIT 1;
 SELECT customer_id INTO STRICT customer FROM public.installation_requests WHERE id=q.request_id;
 IF customer IS DISTINCT FROM (q.snapshot->>'customerId')::uuid THEN RAISE EXCEPTION 'P0913_CUSTOMER_SCOPE'; END IF;
 INSERT INTO petatoe_p0913.local_finalize_permit VALUES(pg_current_xact_id(),q.id,l.id,q.request_id,canon,p_actor,customer,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,(intent->>'net')::numeric,p_remote_invoice);
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 created:=public.create_sales_invoice_from_installation_visit_safe_v1(q.request_id,q.anchor_visit_id,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,false,'daftra-finalize:'||l.id::text);
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 local_id:=(created->>'id')::uuid;
 SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=local_id AND installation_request_id=q.request_id AND installation_execution_visit_id=canon AND invoice_number=p_invoice_number AND invoice_amount=(intent->>'net')::numeric AND invoice_date=coalesce(intent->>'invoiceDate',intent->>'executionDate')::date AND status='صادرة' AND NOT is_without_invoice;
 IF NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=p_invoice_number) THEN RAISE EXCEPTION 'P0913_FINALIZE_COLLECTION_HOLD'; END IF;
 INSERT INTO petatoe_p12.finalization_evidence(issue,operation,local_invoice,remote_invoice,remote_payment,invoice_journal,payment_journal,electronic_status,approved_actor,executed_by)
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',p_actor,'p0928_collection_v4');
 INSERT INTO petatoe_p0913.collection_finalization(issue,gross,collected,outstanding,payment_count) VALUES(q.id,(intent->>'gross')::numeric,(intent->>'collected')::numeric,(intent->>'outstanding')::numeric,jsonb_array_length(p_proof->'payments'));
 INSERT INTO petatoe_p0913.collection_payment_evidence(issue,event_id,payment_intent,remote_payment,payment_journal,proof) SELECT q.id,(x->>'eventId')::bigint,(x->>'paymentIntentId')::uuid,(x->>'remotePayment')::bigint,(x->>'paymentJournal')::bigint,x FROM jsonb_array_elements(p_proof->'payments') x;
 IF p_proof->'inventoryDispatchPending'='true'::jsonb THEN
  INSERT INTO petatoe_p0913.inventory_dispatch_pending(issue,operation,remote_invoice,store_id,observed_delivery_status)
  VALUES(q.id,l.id,p_remote_invoice,(intent->>'storeId')::bigint,p_proof->>'remoteDeliveryStatus');
 ELSIF p_proof->'stockNotRequired'='false'::jsonb THEN
  PERFORM petatoe_p0913.record_inventory_finalization(q.id,l.id,l.plan,p_proof);
 END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'complete');
 UPDATE public.daftra_invoice_issue_requests SET status='complete' WHERE id=q.id AND status='awaiting_issue';
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_FINALIZE_QUEUE_HOLD'; END IF;
 DELETE FROM petatoe_p0913.local_finalize_permit WHERE tx=pg_current_xact_id();
 RETURN jsonb_build_object('state','complete','localInvoiceId',local_id,'remoteId',p_remote_invoice,'replay',false,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.finalize_verified_paid_service(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE;
 e petatoe_p12.finalization_evidence%ROWTYPE; snap jsonb; ready jsonb; intent jsonb; pay jsonb;
 canon uuid; customer uuid; created jsonb; local_id uuid; old_sub text; old_claims text;
 settings_mode text; a public.sales_invoices%ROWTYPE;
BEGIN
 IF p_issue IS NULL OR p_actor IS NULL OR p_operation IS NULL OR current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_FINALIZE_INPUT'; END IF;
 SELECT requested_mode INTO STRICT settings_mode FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 snap:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF l.kind<>'invoice' OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint
 OR snap->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR snap->>'operationId' IS DISTINCT FROM l.id::text
 OR snap->>'fingerprint' IS DISTINCT FROM l.fingerprint OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text
 OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 OR l.plan->>'requestId' IS DISTINCT FROM q.request_id::text OR l.plan->>'anchorVisitId' IS DISTINCT FROM q.anchor_visit_id::text
 THEN RAISE EXCEPTION 'P0913_FINALIZE_SCOPE'; END IF;
 IF q.status='complete' THEN
  SELECT * INTO STRICT e FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND operation=l.id AND remote_invoice=l.remote_id;
  SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=e.local_invoice AND installation_request_id=q.request_id;
  IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM p_remote_invoice OR a.invoice_number IS DISTINCT FROM p_invoice_number
    OR e.remote_payment IS DISTINCT FROM p_remote_payment OR e.invoice_journal IS DISTINCT FROM p_invoice_journal OR e.payment_journal IS DISTINCT FROM p_payment_journal
    OR NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=a.invoice_number)
  THEN RAISE EXCEPTION 'P0913_COMPLETE_CONFLICT'; END IF;
  RETURN jsonb_build_object('state','complete','localInvoiceId',e.local_invoice,'remoteId',e.remote_invoice,'replay',true,'dispatchAllowed',false);
 END IF;
 IF q.status<>'awaiting_issue' OR l.state<>'remote_verified' OR l.revision IS DISTINCT FROM p_revision OR l.remote_id IS DISTINCT FROM p_remote_invoice
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LEDGER_HOLD'; END IF;
 -- The only caller is an owner-only future trusted adapter. This proof contract is NOT remote proof by itself.
 IF p_remote_invoice IS NULL OR p_remote_invoice<=0 OR p_remote_payment IS NULL OR p_remote_payment<=0
 OR p_invoice_journal IS NULL OR p_invoice_journal<=0 OR p_payment_journal IS NULL OR p_payment_journal<=0 OR p_invoice_journal=p_payment_journal
 OR p_invoice_number IS NULL OR p_invoice_number !~ '^[A-Za-z0-9/_-]{1,64}$'
 OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,
 'remoteInvoice',p_remote_invoice,'invoiceNumber',p_invoice_number,'remotePayment',p_remote_payment,'invoiceJournal',p_invoice_journal,'paymentJournal',p_payment_journal,
 'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true)) IS NOT TRUE
 THEN RAISE EXCEPTION 'P0913_FINALIZE_PROOF_HOLD'; END IF;
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) THEN RAISE EXCEPTION 'P0919D_INVENTORY_PROOF_HOLD'; END IF;
 intent:=l.plan->'intent'; pay:=l.plan->'paymentEvents'->0;
 IF intent->>'roundingContract' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP') AND (p_proof->'issueDateVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate') THEN RAISE EXCEPTION 'P0925F_ISSUE_DATE_PROOF_HOLD';END IF;
 IF l.plan->>'environment' IS DISTINCT FROM 'production' OR coalesce(l.plan->>'schemaVersion','') NOT IN ('1','2','3')
 OR intent->>'branchId' IS DISTINCT FROM '1' OR jsonb_typeof(intent->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(intent->'lines') NOT BETWEEN 1 AND 100
 OR jsonb_typeof(l.plan->'paymentEvents') IS DISTINCT FROM 'array' OR jsonb_array_length(l.plan->'paymentEvents')<>1
 OR ((l.plan->>'schemaVersion') IN ('1','2') AND intent->>'headerDiscount' IS NOT NULL)
 OR (l.plan->>'schemaVersion'='3' AND (p_proof->'fixedDiscountVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'discountKind' IS DISTINCT FROM 'fixed_gross_amount' OR (intent->>'headerDiscount')::numeric IS DISTINCT FROM (q.snapshot->>'requestDiscount')::numeric)) OR NOT coalesce(pay->>'method'='manual_payment_20' OR (l.plan->>'schemaVersion'='2' AND pay->>'method'='bank' AND q.snapshot->'receipts'->0->>'paymentMethod'='تحويل بنكي' AND (intent->>'roundingContract'='EXPANDED_PAID_EXACT_4DP' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(intent->'lines') j WHERE j->'stock' IS DISTINCT FROM 'false'::jsonb OR j->>'expectedType' IS DISTINCT FROM '2'))),false) OR pay->>'treasuryId' IS DISTINCT FROM '2'
 OR (pay->>'amount')::numeric IS DISTINCT FROM (intent->>'gross')::numeric OR (intent->>'net')::numeric IS DISTINCT FROM (q.snapshot->>'net')::numeric
 OR (intent->>'gross')::numeric IS DISTINCT FROM (q.snapshot->>'gross')::numeric OR (intent->>'executionDate')::date IS DISTINCT FROM (q.snapshot->>'executionDate')::date
 OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan
 THEN RAISE EXCEPTION 'P0913_FINALIZE_CONTRACT_HOLD'; END IF;
 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR (petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE invoice_number=p_invoice_number))
 OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL)
 OR (SELECT count(*) FROM public.installation_request_collection WHERE installation_request_id=q.request_id)<>1
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LOCAL_HOLD'; END IF;
 SELECT v.id INTO STRICT canon FROM public.installation_execution_visits v WHERE v.id=ANY(q.visit_ids) ORDER BY v.visit_no,v.id::text LIMIT 1;
 SELECT customer_id INTO STRICT customer FROM public.installation_requests WHERE id=q.request_id;
 IF customer IS DISTINCT FROM (q.snapshot->>'customerId')::uuid THEN RAISE EXCEPTION 'P0913_CUSTOMER_SCOPE'; END IF;
 INSERT INTO petatoe_p0913.local_finalize_permit VALUES(pg_current_xact_id(),q.id,l.id,q.request_id,canon,p_actor,customer,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,(intent->>'net')::numeric,p_remote_invoice);
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 created:=public.create_sales_invoice_from_installation_visit_safe_v1(q.request_id,q.anchor_visit_id,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,false,'daftra-finalize:'||l.id::text);
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 local_id:=(created->>'id')::uuid;
 SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=local_id AND installation_request_id=q.request_id AND installation_execution_visit_id=canon AND invoice_number=p_invoice_number AND invoice_amount=(intent->>'net')::numeric AND invoice_date=coalesce(intent->>'invoiceDate',intent->>'executionDate')::date AND status='صادرة' AND NOT is_without_invoice;
 IF NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=p_invoice_number) THEN RAISE EXCEPTION 'P0913_FINALIZE_COLLECTION_HOLD'; END IF;
 INSERT INTO petatoe_p12.finalization_evidence(issue,operation,local_invoice,remote_invoice,remote_payment,invoice_journal,payment_journal,electronic_status,approved_actor,executed_by)
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',p_actor,'p0913_owner_verified_paid_service');
 IF p_proof->'inventoryDispatchPending'='true'::jsonb THEN
  INSERT INTO petatoe_p0913.inventory_dispatch_pending(issue,operation,remote_invoice,store_id,observed_delivery_status)
  VALUES(q.id,l.id,p_remote_invoice,(intent->>'storeId')::bigint,p_proof->>'remoteDeliveryStatus');
 ELSIF p_proof->'stockNotRequired'='false'::jsonb THEN
  PERFORM petatoe_p0913.record_inventory_finalization(q.id,l.id,l.plan,p_proof);
 END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'complete');
 UPDATE public.daftra_invoice_issue_requests SET status='complete' WHERE id=q.id AND status='awaiting_issue';
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_FINALIZE_QUEUE_HOLD'; END IF;
 DELETE FROM petatoe_p0913.local_finalize_permit WHERE tx=pg_current_xact_id();
 RETURN jsonb_build_object('state','complete','localInvoiceId',local_id,'remoteId',p_remote_invoice,'replay',false,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.multi_service_context(p_req uuid, p_vis uuid)
 RETURNS TABLE(request_id uuid, visit_id uuid, actor_id uuid, settings_revision bigint, execution_date date, issue_date date)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select a.request_id,a.visit_id,a.actor_id,a.settings_revision,a.execution_date,a.issue_date
 from petatoe_p0913.multi_service_approval a where a.request_id=p_req and a.visit_id=p_vis
 union all
 select p_req,p_vis,u.id,m.settings_revision,d.executed,d.today
 from petatoe_p0913.multi_service_release g
 join petatoe_p0913.controlled_mode m on m.singleton and m.enabled and m.generation=g.generation and m.settings_revision=g.settings_revision
 join public.installation_execution_visits v on v.id=p_vis and v.installation_request_id=p_req
 cross join lateral (select (v.completed_at at time zone 'Asia/Riyadh')::date executed,
 (statement_timestamp() at time zone 'Asia/Riyadh')::date today) d
 left join petatoe_p0913.controlled_live_scope c on c.singleton and c.request_id=p_req and c.anchor_visit_id=p_vis
 and c.settings_revision=m.settings_revision and c.authorized_at>=g.released_at and c.expires_at>statement_timestamp()
 join public.user_profiles u on u.id=coalesce(c.actor_id,auth.uid()) and u.is_active and petatoe_p0913.invoice_visit_p0932c(u.id,p_req,p_vis)
 where g.singleton and petatoe_p0913.controlled_mode_active(m.settings_revision)
 and not exists(select from petatoe_p0913.activation where enabled)
 and not exists(select from petatoe_p0913.multi_service_approval a where a.request_id=p_req)
 and not exists(select from public.sales_invoices i where i.installation_request_id=p_req)
 and d.executed between date_trunc('month',d.today::timestamp)::date and d.today
 and ((v.status='بانتظار التأكيد' and auth.uid()=u.id and not exists(
 select from public.daftra_invoice_issue_requests q where q.request_id=p_req))
 or (v.status='مؤكدة' and c.actor_id=u.id and c.service_only and c.plan_schema_version=2
 and c.execution_date=d.executed and (auth.uid() is null or auth.uid()=u.id)))
$function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.multi_service_scope_safe(p_request uuid, p_visit uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a
 JOIN public.daftra_integration_settings s ON s.singleton AND s.revision=a.settings_revision AND s.requested_mode='manual'
 JOIN public.installation_requests r ON r.id=a.request_id
 JOIN public.installation_execution_visits v ON v.id=a.visit_id AND v.installation_request_id=r.id
 JOIN public.installation_request_collection co ON co.installation_request_id=r.id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.user_profiles u ON u.id=a.actor_id AND u.is_active AND petatoe_p0913.invoice_visit_p0932c(u.id,p_request,p_visit)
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
 SELECT (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date INTO expanded_issue_date FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(s.revision) AND day<= (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh'));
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
CREATE OR REPLACE FUNCTION petatoe_p0913.preview_paid_service(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE;
 r jsonb; l jsonb; plan jsonb; ids uuid[]; sk text; fp text; enabled_now boolean; b jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR SHARE;
 IF q.actor_id IS DISTINCT FROM p_actor OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 b:=jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',enabled_now,'queueState',q.status,'dispatchAllowed',false,'reservationAllowed',false);
 l:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF q.status='complete' THEN
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text
    OR NOT EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence e WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint)
  THEN RETURN b||jsonb_build_object('reason','COMPLETED_EVIDENCE_HOLD'); END IF;
  RETURN b||jsonb_build_object('reason','ALREADY_COMPLETE','snapshot',l);
 END IF;
 IF q.status<>'awaiting_issue' OR l->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
  RETURN b||jsonb_build_object('reason','EXISTING_OPERATION_REVIEW');
 END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RETURN b||jsonb_build_object('reason','REQUEST_BUSY'); END IF;
 r:=petatoe_p0913.read_issue(q.id);
 IF (r @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR coalesce((r->>'lineCount')::int,0)<1 OR r->>'lineCount' IS DISTINCT FROM r->>'matchedLineCount' THEN RETURN b||jsonb_build_object('reason','LOCAL_READINESS_HOLD'); END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RETURN b||jsonb_build_object('reason','LOCAL_REFERENCE_HOLD'); END IF;
 IF coalesce(q.snapshot->>'issueDate',q.snapshot->>'executionDate')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RETURN b||jsonb_build_object('reason','EXECUTION_DATE_HOLD'); END IF;
 BEGIN
  plan:=petatoe_p0913.build_paid_service_plan(q.id);
 EXCEPTION WHEN OTHERS THEN
  RETURN b||jsonb_build_object('reason',CASE WHEN SQLERRM IN ('P0913_ITEM_REVIEW_REQUIRED','P0913_UNSUPPORTED_PLAN','P0913_LINE_AMOUNT','P0913_LINE_ROUNDING','P0913_FINANCIAL_TOTAL') THEN SQLERRM WHEN SQLSTATE IN ('P0002','P0003') THEN 'MAPPING_MISSING_OR_AMBIGUOUS' ELSE 'PLAN_BUILD_HOLD' END);
 END;
 SELECT array_agg(DISTINCT x ORDER BY x) INTO ids FROM unnest(q.visit_ids) x;
 sk:=petatoe_p0913.correction_invoice_scope(ids,p_issue::text);
 fp:=encode(sha256(convert_to(jsonb_build_object('kind','invoice','scope',sk,'plan',plan)::text,'UTF8')),'hex');
 RETURN b||jsonb_build_object('reason','LOCAL_PLAN_PREVIEW','snapshot',jsonb_build_object('reason','UNRESERVED_PLAN_PREVIEW','scopeKey',sk,'fingerprint',fp,'plan',plan),'remoteEvidenceVerified',false);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_day(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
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
    AND left(r.snapshot->>'executionDate',7)=left(target_day::text,7)
    AND r.snapshot->>'issueDate'<target_day::text
    AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
  ORDER BY r.created_at,r.id
 LOOP
  BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests r WHERE r.id=pending_id FOR UPDATE;
   old_day:=(q.snapshot->>'issueDate')::date; execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day>old_day OR old_day>=target_day
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',target_day::timestamp)
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR petatoe_p0913.invoice_issue_p0932c(q.actor_id,q.id) IS NOT TRUE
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
    IF o.actor_id<>q.actor_id OR o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
    THEN CONTINUE; END IF;
    UPDATE public.daftra_p0906_operation_ledger SET state='cancelled',revision=1,updated_at=clock_timestamp() WHERE id=o.id;
    INSERT INTO public.daftra_p0906_operation_audit(operation_id,revision,event,actor_id,fingerprint)
    VALUES(o.id,1,'cancelled',q.actor_id,o.fingerprint);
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
     AND r.snapshot->>'issueDate'=today::text AND left(r.snapshot->>'executionDate',7)=left(today::text,7)
     AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
   ORDER BY r.created_at,r.id
 LOOP
 BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=candidate FOR UPDATE;
   execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day IS NULL OR execution_day>today
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',today::timestamp)
     OR q.snapshot->>'issueDate' IS DISTINCT FROM today::text
     OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2'
     OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
     OR coalesce(q.snapshot->>'scopeSha256','') !~ '^[a-f0-9]{64}$'
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR petatoe_p0913.invoice_issue_p0932c(q.actor_id,q.id) IS NOT TRUE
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
     IF o.actor_id<>q.actor_id OR o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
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
   IF NOT petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,p_revision) THEN RAISE EXCEPTION 'P09_RENEW_SCOPE_VERIFY_HOLD'; END IF;
   RETURN q.id;
 EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception OR no_data_found OR too_many_rows THEN CONTINUE;
 END;
 END LOOP;
 RETURN NULL;
END
$function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.reserve_issue(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; readiness jsonb; plan jsonb; reserved jsonb; stored jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR s.requested_mode NOT IN ('manual','simulation','live') THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 readiness:=petatoe_p0913.read_issue(p_issue);
 IF (readiness @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE OR coalesce((readiness->>'lineCount')::int,0)<1 OR readiness->>'lineCount' IS DISTINCT FROM readiness->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 IF petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF coalesce(plan#>>'{intent,issueDate}',plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 IF plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4') AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0925F_CONTROLLED_ONLY';END IF;
 reserved:=public.daftra_p0906_ledger_reserve('invoice',NULL,p_actor,plan,q.visit_ids);
 stored:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF stored->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR stored->'plan' IS DISTINCT FROM plan OR stored->>'operationId' IS DISTINCT FROM reserved->>'id' OR stored->>'fingerprint' IS DISTINCT FROM reserved->>'fingerprint' THEN RAISE EXCEPTION 'P0913_RESERVATION_INTEGRITY'; END IF;
 RETURN jsonb_build_object('operationId',reserved->'id','fingerprint',reserved->'fingerprint','state',reserved->'state','replay',reserved->'replay','dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0913_execution_port(p_actor uuid, p_issue uuid, p_action text, p_revision bigint, p_operation uuid DEFAULT NULL::uuid, p_fingerprint text DEFAULT NULL::text, p_ticket uuid DEFAULT NULL::uuid)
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
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE (actor_id=auth.uid() OR public.current_user_role()<>'super_admin') AND status='complete' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND (i.status='صادرة' OR (i.status='ملغاة' AND l->>'historical'='true')) AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'canExecute',petatoe_p0913.invoice_issue_p0932c(auth.uid(),q.id),'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState',CASE WHEN l->>'historical'='true' THEN 'reversed' ELSE 'complete' END,'verifiedNumber',n,'refundId',l->>'refund'));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0915_commit_verified(p_actor uuid, p_issue uuid, p_settings_revision bigint, p_operation uuid, p_fingerprint text, p_ledger_revision bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; out_json jsonb; proof jsonb; inv bigint; pay bigint; ij bigint; pj bigint; num text;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_settings_revision THEN RAISE EXCEPTION 'P0915_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0915_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 e:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e->>'operationId' IS DISTINCT FROM l.id::text OR e->>'fingerprint' IS DISTINCT FROM p_fingerprint OR l.actor_id IS DISTINCT FROM p_actor OR l.revision IS DISTINCT FROM p_ledger_revision OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0915_SCOPE'; END IF;
 -- Completed documents are read-only; no proof flags needed to read an existing verified link.
 IF l.state='complete' AND q.status='complete' THEN
  IF p_proof IS NOT NULL THEN RAISE EXCEPTION 'P0915_REPLAY_INPUT'; END IF;
  SELECT jsonb_build_object('state','complete','operationId',l.id,'revision',l.revision,'remoteId',f.remote_invoice,'localInvoiceId',f.local_invoice,'localLinkVerified',true,'replay',true,'dispatchAllowed',false)
  INTO STRICT out_json FROM petatoe_p12.finalization_evidence f JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice
  WHERE f.issue=q.id AND f.operation=l.id AND f.remote_invoice=l.remote_id AND f.electronic_status='Valid'
   AND EXISTS(SELECT 1 FROM public.installation_request_collection c WHERE c.installation_request_id=q.request_id AND c.invoice_number=i.invoice_number);
  RETURN out_json;
 END IF;
 IF q.status<>'awaiting_issue' OR l.state NOT IN ('sent_unknown','hold','remote_verified') OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL) THEN RAISE EXCEPTION 'P0915_UNCLAIMED'; END IF;
 -- Service-role adapter is the trust boundary; browser cannot submit proof.
 IF jsonb_typeof(p_proof) IS DISTINCT FROM 'object' OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true,'accountMappingVerified',true,'taxDetailMatch',true)) IS NOT TRUE THEN RAISE EXCEPTION 'P0915_PROOF_HOLD'; END IF;
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) THEN RAISE EXCEPTION 'P0919D_INVENTORY_PROOF_HOLD'; END IF;
 IF l.plan#>>'{intent,roundingContract}'='EXPANDED_COLLECTION_V4' THEN
  IF NOT petatoe_p0913.collection_proof_matches(l.plan,p_proof) OR jsonb_typeof(p_proof->'remoteInvoice') IS DISTINCT FROM 'number' OR coalesce(p_proof->>'remoteInvoice','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_proof->>'invoiceNumber','') !~ '^[A-Za-z0-9/_-]{1,64}$' THEN RAISE EXCEPTION 'P0928_COLLECTION_PROOF_IDS';END IF;
  inv:=(p_proof->>'remoteInvoice')::bigint;ij:=(p_proof->>'invoiceJournal')::bigint;num:=p_proof->>'invoiceNumber';
  PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.operation<>l.id AND (f.remote_invoice=inv OR f.invoice_journal=ij OR f.payment_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.remote_payment=(x->>'remotePayment')::bigint OR f.invoice_journal=(x->>'paymentJournal')::bigint OR f.payment_journal=(x->>'paymentJournal')::bigint))) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence f WHERE f.issue<>q.id AND (f.payment_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.event_id=(x->>'eventId')::bigint OR f.payment_intent=(x->>'paymentIntentId')::uuid OR f.remote_payment=(x->>'remotePayment')::bigint OR f.payment_journal=(x->>'paymentJournal')::bigint))) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence f WHERE f.stock_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.stock_journal=(x->>'paymentJournal')::bigint)) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions f WHERE f.stock_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.stock_journal=(x->>'paymentJournal')::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_COLLISION';END IF;
  IF l.state='remote_verified' THEN IF l.remote_id IS DISTINCT FROM inv THEN RAISE EXCEPTION 'P0915_REMOTE_CONFLICT';END IF;
  ELSE PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'verify',inv);SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;END IF;
  proof:=p_proof||jsonb_build_object('ledgerRevision',l.revision);
  out_json:=petatoe_p0913.finalize_verified_collection(q.id,p_actor,l.id,l.revision,l.fingerprint,inv,num,NULL,ij,NULL,proof);
  SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation;
  IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM inv OR out_json->>'state' IS DISTINCT FROM 'complete' THEN RAISE EXCEPTION 'P0915_LOCAL_COMMIT_HOLD';END IF;
  RETURN out_json||jsonb_build_object('operationId',l.id,'revision',l.revision,'localLinkVerified',true);
 END IF;
 IF NOT (SELECT bool_and(jsonb_typeof(p_proof->k)='number' AND (p_proof->>k) ~ '^[1-9][0-9]{0,14}$') FROM unnest(ARRAY['remoteInvoice','remotePayment','invoiceJournal','paymentJournal']) k) THEN RAISE EXCEPTION 'P0915_PROOF_IDS'; END IF;
 inv:=(p_proof->>'remoteInvoice')::bigint;pay:=(p_proof->>'remotePayment')::bigint;ij:=(p_proof->>'invoiceJournal')::bigint;pj:=(p_proof->>'paymentJournal')::bigint;num:=p_proof->>'invoiceNumber';
 IF inv IS NULL OR pay IS NULL OR ij IS NULL OR pj IS NULL OR ij=pj OR num IS NULL OR num !~ '^[A-Za-z0-9/_-]{1,64}$' THEN RAISE EXCEPTION 'P0915_PROOF_IDS'; END IF;
 -- Serializes competing remote document link claims across different requests.
 PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
 IF EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence f WHERE f.issue<>q.id AND (f.remote_payment=pay OR f.payment_journal IN (ij,pj))) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions f WHERE f.stock_journal IN (ij,pj)) THEN RAISE EXCEPTION 'P0928_COLLECTION_COLLISION';END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence f WHERE f.operation<>l.id AND f.stock_journal IN (ij,pj)) THEN RAISE EXCEPTION 'P0919F_STOCK_JOURNAL_COLLISION'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.operation<>l.id AND (f.remote_invoice=inv OR f.remote_payment=pay OR f.invoice_journal IN (ij,pj) OR f.payment_journal IN (ij,pj))) THEN RAISE EXCEPTION 'P0915_REMOTE_DOCUMENT_ALREADY_LINKED'; END IF;
 IF l.state='remote_verified' THEN
  IF l.remote_id IS DISTINCT FROM inv THEN RAISE EXCEPTION 'P0915_REMOTE_CONFLICT'; END IF;
 ELSE
  PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'verify',inv);
  SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 END IF;
 proof:=p_proof||jsonb_build_object('ledgerRevision',l.revision);
 out_json:=petatoe_p0913.finalize_verified_paid_service(q.id,p_actor,l.id,l.revision,l.fingerprint,inv,num,pay,ij,pj,proof);
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation;
 IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM inv OR out_json->>'state' IS DISTINCT FROM 'complete' THEN RAISE EXCEPTION 'P0915_LOCAL_COMMIT_HOLD'; END IF;
 RETURN out_json||jsonb_build_object('operationId',l.id,'revision',l.revision,'localLinkVerified',true);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0915_general_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); b jsonb; previous public.daftra_invoice_issue_requests%ROWTYPE; ordered_visits uuid[]; claim_intent jsonb;
BEGIN
 IF uid IS NULL OR petatoe_p0913.invoice_visit_p0932c(uid,p_request,p_visit) IS NOT TRUE OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 -- Serialize user confirmation with settings transitions. No scope is reserved by merely viewing the form.
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 -- A lost response can be recovered by the same authorized user and exact intent.
 IF p_operation_key='p0913:'||p_expected_scope_sha256 THEN
  SELECT * INTO previous FROM public.daftra_invoice_issue_requests WHERE actor_id=uid AND operation_key=p_operation_key;
  IF FOUND THEN
   SELECT array_agg(v ORDER BY v) INTO ordered_visits FROM unnest(p_expected_visit_ids) v;
   claim_intent:=jsonb_build_object('requestId',p_request,'visitId',p_visit,'visitIds',ordered_visits,'revision',p_expected_revision,
    'scopeSha256',p_expected_scope_sha256,'lines',p_lines,'remainingAction',p_remaining_action,'schedule',p_schedule,'notes',p_notes);
   IF previous.intent IS DISTINCT FROM claim_intent
      OR previous.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(previous.snapshot::text,'UTF8')),'hex')
   THEN RAISE EXCEPTION 'P090607B_REPLAY_CONFLICT'; END IF;
   RETURN jsonb_build_object('id',previous.id,'replay',true,'dispatchAllowed',false);
  END IF;
 END IF;
 b:=public.daftra_p0915_review_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 IF b->'generalEligible' IS DISTINCT FROM 'true'::jsonb OR b->>'revision' IS DISTINCT FROM p_expected_revision::text OR b->>'scopeSha256' IS DISTINCT FROM p_expected_scope_sha256 THEN RAISE EXCEPTION 'P0916_CONTROLLED_HANDOFF_HOLD'; END IF;
 PERFORM petatoe_p0913.authorize_controlled_live(uid,p_request,p_visit,p_expected_revision,p_expected_visit_ids,p_lines);
 RETURN petatoe_p0913.prepare_general_issue_request(p_request,p_visit,p_expected_visit_ids,p_expected_revision,p_expected_scope_sha256,p_lines,p_remaining_action,p_schedule,p_notes,p_operation_key);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0919f_stock_coverage(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b petatoe_p0913.expanded_stock_admin_baseline%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0919F_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2' OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text OR p_revision IS DISTINCT FROM (SELECT revision FROM public.daftra_integration_settings WHERE singleton) THEN RAISE EXCEPTION 'P0919F_COVERAGE_SCOPE'; END IF;
 SELECT * INTO b FROM petatoe_p0913.expanded_stock_admin_baseline WHERE settings_revision=p_revision AND observed_at<=statement_timestamp() AND expires_at>statement_timestamp() ORDER BY observed_at DESC,id DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('adminVerified',false,'reason','STOCK_ADMIN_EVIDENCE_MISSING'); END IF;
 IF b.evidence_sha256 IS DISTINCT FROM encode(sha256(convert_to(jsonb_build_object('revision',b.settings_revision,'identity',b.username_sha256,'stores',b.stores,'observedAt',b.observed_at)::text,'UTF8')),'hex') THEN RETURN jsonb_build_object('adminVerified',false,'reason','STOCK_ADMIN_EVIDENCE_INTEGRITY_HOLD'); END IF;
 RETURN jsonb_build_object('adminVerified',true,'branchId',1,'staffId',3,'roleId',4,'observedAt',b.observed_at,'expiresAt',b.expires_at,'usernameSha256',b.username_sha256,'evidenceSha256',b.evidence_sha256,'stores',b.stores);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0920_appointment_read_port(p_actor uuid, p_request_number text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE;
 request_data jsonb; visit_data jsonb; lines jsonb; visit_lines jsonb; customer_data jsonb; links jsonb; receipt jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.invoice_actor_p0932c(p_actor) IS NOT TRUE THEN
  RAISE EXCEPTION 'P0920_READ_DENIED' USING ERRCODE='42501';
 END IF;
 IF p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' THEN RAISE EXCEPTION 'P0920_READ_INPUT' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM public.installation_requests WHERE request_number=p_request_number)<>1 THEN RETURN NULL; END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE request_number=p_request_number;
 IF r.customer_id IS NULL OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=r.id)<>1
 OR petatoe_p0913.correction_active_finance(r.id) THEN RETURN NULL; END IF;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE installation_request_id=r.id;
 IF petatoe_p0913.invoice_visit_p0932c(p_actor,r.id,v.id) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CUSTOMER_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.confirmed_at IS NOT NULL OR v.completed_at IS NULL THEN RETURN NULL; END IF;
 request_data:=jsonb_build_object('id',r.id,'request_number',r.request_number,'customer_id',r.customer_id,'discount_type',r.discount_type,'discount_value',r.discount_value,'discount_amount',r.discount_amount,'total_services_amount',r.total_services_amount,'tax_rate',r.tax_rate,'tax_amount',r.tax_amount,'final_amount',r.final_amount);
 visit_data:=jsonb_build_object('id',v.id,'status',v.status,'completed_at',v.completed_at,'confirmed_at',v.confirmed_at);
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'quantity',x.quantity,'unit_price',x.unit_price,'line_total',x.line_total) ORDER BY x.id),'[]'::jsonb) INTO lines
 FROM (SELECT id,quantity,unit_price,line_total FROM public.installation_request_services WHERE installation_request_id=r.id ORDER BY id LIMIT 21) x;
 IF jsonb_array_length(lines) NOT BETWEEN 1 AND 20 THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('request_service_id',x.request_service_id,'scheduled_quantity',x.scheduled_quantity,'executed_quantity',x.executed_quantity) ORDER BY x.request_service_id,x.id),'[]'::jsonb) INTO visit_lines
 FROM (SELECT id,request_service_id,scheduled_quantity,executed_quantity FROM public.installation_execution_visit_services WHERE visit_id=v.id ORDER BY request_service_id,id LIMIT 21) x;
 IF jsonb_array_length(visit_lines)<>jsonb_array_length(lines) OR EXISTS(
  SELECT 1 FROM public.installation_execution_visit_services vs LEFT JOIN public.installation_request_services rs ON rs.id=vs.request_service_id AND rs.installation_request_id=r.id WHERE vs.visit_id=v.id AND rs.id IS NULL
 ) OR EXISTS(SELECT 1 FROM public.installation_execution_visit_services WHERE visit_id=v.id GROUP BY request_service_id HAVING count(*)<>1) THEN RETURN NULL; END IF;
 SELECT jsonb_build_object('customer_name',c.customer_name,'phone',c.phone,'normalized_phone',c.normalized_phone,'secondary_phone',c.secondary_phone) INTO customer_data FROM public.customers c WHERE c.id=r.customer_id;
 IF customer_data IS NULL THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(l.daftra_id::text ORDER BY l.daftra_id),'[]'::jsonb) INTO links FROM public.daftra_customer_links l WHERE l.crm_id=r.customer_id AND l.branch_id=1;
 IF jsonb_array_length(links)>1 THEN RETURN NULL; END IF;
 SELECT jsonb_build_object('event_id',e.event_id,'new_amount',e.new_amount,'new_method',e.new_method,'new_collected_at',e.new_collected_at) INTO receipt
 FROM public.installation_collection_events e WHERE e.request_id=r.id ORDER BY e.event_id DESC LIMIT 1;
 RETURN jsonb_build_object('scopeReady',true,'requestNumber',r.request_number,'request',request_data,'visit',visit_data,'lines',lines,'visitLines',visit_lines,'customer',customer_data,'linkedId',links->>0,'collection',receipt);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0922_progress_read(p_issue uuid)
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
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0922_progress_write(p_actor uuid, p_issue uuid, p_run uuid, p_action text, p_stage integer, p_state text, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_run IS NULL OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE OR NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status IN ('awaiting_issue','complete')) THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action NOT IN ('issue','resume') OR p_stage NOT BETWEEN 1 AND 7 OR p_state NOT IN ('running','hold','complete') OR (p_state='hold') IS DISTINCT FROM (p_reason IS NOT NULL) OR (p_reason IS NOT NULL AND p_reason !~ '^[A-Z0-9_]{1,90}$') THEN RAISE EXCEPTION 'PROGRESS_INPUT'; END IF;
 INSERT INTO petatoe_p0913.issue_progress(issue_id,run_id,action,stage,state,reason) VALUES(p_issue,p_run,p_action,p_stage,p_state,p_reason)
 ON CONFLICT(issue_id,run_id) DO UPDATE SET stage=excluded.stage,state=excluded.state,reason=excluded.reason,updated_at=clock_timestamp()
 WHERE issue_progress.state='running' AND issue_progress.action=excluded.action AND excluded.stage>=issue_progress.stage;
 RETURN FOUND;
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0925_customer_create_step(p_actor uuid, p_request_number text, p_request uuid, p_visit uuid, p_crm uuid, p_coverage_sha256 text, p_count integer, p_action text, p_remote jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; e petatoe_p0913.customer_match_reference%ROWTYPE; a petatoe_p0913.customer_operation_approval%ROWTYPE; o petatoe_p0913.customer_operation_ledger%ROWTYPE; ident jsonb; scope jsonb; fp text; z jsonb; rid bigint; prior bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit) IS NOT TRUE THEN RAISE EXCEPTION 'CUSTOMER_CREATE_DENIED' USING ERRCODE='42501'; END IF;
 IF p_request IS NULL OR p_visit IS NULL OR p_crm IS NULL OR p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' OR coalesce(p_coverage_sha256,'') !~ '^[0-9a-f]{64}$' OR p_count IS NULL OR p_count NOT BETWEEN 1 AND 2000 OR p_action IS NULL OR p_action NOT IN ('claim','finish','recover') OR (p_action='claim' AND p_remote IS NOT NULL) OR (p_action<>'claim' AND (jsonb_typeof(p_remote) IS DISTINCT FROM 'object' OR octet_length(p_remote::text)>5000 OR coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$')) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_INPUT' USING ERRCODE='22023'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.requested_mode<>'manual' OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_MODE_HOLD'; END IF;
 -- Compatibility timestamps are audit metadata, not a prerequisite or expiry gate.
 e.settings_revision:=s.revision;e.coverage_sha256:=p_coverage_sha256;e.customer_count:=p_count;e.observed_at:=clock_timestamp();e.expires_at:=e.observed_at+interval '15 minutes';
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||p_crm::text,0)) THEN RAISE EXCEPTION 'CUSTOMER_BUSY'; END IF;
 PERFORM 1 FROM public.installation_requests WHERE id=p_request AND request_number=p_request_number AND customer_id=p_crm FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_REQUEST_HOLD'; END IF;
 PERFORM 1 FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request AND status='بانتظار التأكيد' AND confirmed_at IS NULL AND completed_at IS NOT NULL AND (completed_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date FOR SHARE;
 IF NOT FOUND OR petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'CUSTOMER_VISIT_HOLD'; END IF;
 -- Unknown CRM classification requires the explicit individual confirmation in the UI.
 -- Do not silently convert a classified business to an individual.
 PERFORM 1 FROM public.customers WHERE id=p_crm AND customer_type IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_TYPE_REVIEW_HOLD'; END IF;
 ident:=petatoe_p0913.customer_operation_identity(p_crm);fp:=encode(sha256(convert_to(ident::text,'UTF8')),'hex');
 LOCK TABLE public.daftra_customer_links IN SHARE ROW EXCLUSIVE MODE;
 SELECT daftra_id INTO prior FROM public.daftra_customer_links WHERE crm_id=p_crm;
 IF prior IS NOT NULL THEN RAISE EXCEPTION 'CUSTOMER_LINK_EXISTS'; END IF;
 scope:=public.daftra_p0920_appointment_read_port(p_actor,p_request_number);
 IF scope->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR scope->'request'->>'id' IS DISTINCT FROM p_request::text OR scope->'visit'->>'id' IS DISTINCT FROM p_visit::text OR scope->'request'->>'customer_id' IS DISTINCT FROM p_crm::text THEN RAISE EXCEPTION 'CUSTOMER_SCOPE_CHANGED'; END IF;
 SELECT * INTO o FROM petatoe_p0913.customer_operation_ledger WHERE crm_id=p_crm FOR UPDATE;
 IF p_action='claim' THEN
  -- The authenticated OAuth POST enforces the actual remote creation permission.
  IF o.operation_id IS NOT NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_RECOVERY_ONLY'; END IF;
  INSERT INTO petatoe_p0913.customer_operation_approval(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,coverage_sha256,observed_at,expires_at,action_kind,expected_remote_id) VALUES(p_crm,p_request,p_visit,p_actor,s.revision,fp,e.coverage_sha256,e.observed_at,e.expires_at,'create',NULL) RETURNING * INTO a;
  z:=petatoe_p0913.customer_operation_step_direct(a.approval_id,'reserve',e.coverage_sha256);
  IF z->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'CUSTOMER_RESERVE_HOLD'; END IF;
  z:=petatoe_p0913.customer_operation_step_direct(a.approval_id,'claim',e.coverage_sha256);
  IF z->>'state' IS DISTINCT FROM 'create_unknown' OR z->>'replay' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'CUSTOMER_CLAIM_HOLD'; END IF;
  RETURN z||jsonb_build_object('postAllowed',true,'dispatchAllowed',false);
 END IF;
 SELECT * INTO STRICT a FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm AND request_id=p_request AND visit_id=p_visit AND actor_id=p_actor AND action_kind='create' AND settings_revision=s.revision AND identity_sha256=fp FOR UPDATE;
 IF o.state IS DISTINCT FROM 'create_unknown' OR o.action_kind IS DISTINCT FROM 'create' OR o.claimed_at IS NULL OR o.actor_id IS DISTINCT FROM p_actor OR o.request_id IS DISTINCT FROM p_request OR o.visit_id IS DISTINCT FROM p_visit THEN RAISE EXCEPTION 'CUSTOMER_CREATE_RECOVERY_HOLD'; END IF;
 -- finish/recover use the current complete post-claim scan supplied by the trusted Edge handler.
 IF e.observed_at<o.claimed_at THEN RAISE EXCEPTION 'CUSTOMER_RECOVERY_REFERENCE_BEFORE_CLAIM'; END IF;
 IF p_remote->>'type' IS DISTINCT FROM '2' OR NOT (p_remote ? 'bn1' AND p_remote ? 'bn2') OR coalesce(p_remote->>'bn1','')<>'' OR coalesce(p_remote->>'bn2','')<>'' THEN RAISE EXCEPTION 'CUSTOMER_TYPE_READBACK_HOLD'; END IF;
 rid:=(p_remote->>'id')::bigint;
 z:=petatoe_p0913.customer_operation_step_direct(a.approval_id,'verify',e.coverage_sha256,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'CUSTOMER_VERIFY_HOLD'; END IF;
 z:=petatoe_p0913.customer_operation_step_direct(a.approval_id,'link',e.coverage_sha256,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'linked' THEN RAISE EXCEPTION 'CUSTOMER_LINK_HOLD'; END IF;
 RETURN z||jsonb_build_object('postAllowed',false,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0925_customer_match_commit(p_actor uuid, p_request_number text, p_request uuid, p_visit uuid, p_crm uuid, p_coverage_sha256 text, p_count integer, p_remote jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; e petatoe_p0913.customer_match_reference%ROWTYPE; ident jsonb; scope jsonb; a uuid; rid bigint; prior bigint; z jsonb; fp text;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit) IS NOT TRUE THEN RAISE EXCEPTION 'CUSTOMER_MATCH_DENIED' USING ERRCODE='42501'; END IF;
 IF p_request IS NULL OR p_visit IS NULL OR p_crm IS NULL OR p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' OR coalesce(p_coverage_sha256,'') !~ '^[0-9a-f]{64}$' OR p_count NOT BETWEEN 1 AND 2000 OR jsonb_typeof(p_remote) IS DISTINCT FROM 'object' OR octet_length(p_remote::text)>5000 OR coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'CUSTOMER_MATCH_INPUT' USING ERRCODE='22023'; END IF;
 rid:=(p_remote->>'id')::bigint;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.requested_mode<>'manual' OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CUSTOMER_MATCH_MODE_HOLD'; END IF;
 -- Compatibility timestamps are audit metadata, not a prerequisite or expiry gate.
 e.settings_revision:=s.revision;e.coverage_sha256:=p_coverage_sha256;e.customer_count:=p_count;e.observed_at:=clock_timestamp();e.expires_at:=e.observed_at+interval '15 minutes';
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||p_crm::text,0)) THEN RAISE EXCEPTION 'CUSTOMER_BUSY'; END IF;
 PERFORM 1 FROM public.installation_requests WHERE id=p_request AND request_number=p_request_number AND customer_id=p_crm FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_REQUEST_HOLD'; END IF;
 PERFORM 1 FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request AND status='بانتظار التأكيد' AND confirmed_at IS NULL AND (completed_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date FOR SHARE;
 IF NOT FOUND OR petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'CUSTOMER_VISIT_HOLD'; END IF;
 PERFORM 1 FROM public.customers WHERE id=p_crm FOR SHARE;
 ident:=petatoe_p0913.customer_operation_identity(p_crm);
 -- The canonical remote row must agree with the CRM record independently of the Edge matcher.
 IF p_remote->>'branch_id' IS DISTINCT FROM '1' OR p_remote->>'suspend' IS DISTINCT FROM '0' OR lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g')) IS DISTINCT FROM ident->>'name'
 OR NOT coalesce((ident->>'primary') IN (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)
 OR ((ident->>'secondary') IS NOT NULL AND NOT coalesce((ident->>'secondary') IN (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)) THEN RAISE EXCEPTION 'CUSTOMER_REMOTE_IDENTITY_HOLD'; END IF;
 LOCK TABLE public.daftra_customer_links IN SHARE ROW EXCLUSIVE MODE;
 SELECT daftra_id INTO prior FROM public.daftra_customer_links WHERE crm_id=p_crm;
 IF prior=rid THEN RETURN jsonb_build_object('state','linked','replay',true,'remoteWrites',0,'dispatchAllowed',false); END IF;
 IF prior IS NOT NULL OR EXISTS(SELECT 1 FROM public.daftra_customer_links WHERE daftra_id=rid) OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm) OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_ledger WHERE crm_id=p_crm OR remote_id=rid) THEN RAISE EXCEPTION 'CUSTOMER_LINK_CONFLICT'; END IF;
 scope:=public.daftra_p0920_appointment_read_port(p_actor,p_request_number);
 IF scope->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR scope->'request'->>'id' IS DISTINCT FROM p_request::text OR scope->'visit'->>'id' IS DISTINCT FROM p_visit::text OR scope->'request'->>'customer_id' IS DISTINCT FROM p_crm::text THEN RAISE EXCEPTION 'CUSTOMER_SCOPE_CHANGED'; END IF;
 fp:=encode(sha256(convert_to(ident::text,'UTF8')),'hex');
 INSERT INTO petatoe_p0913.customer_operation_approval(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,coverage_sha256,observed_at,expires_at,action_kind,expected_remote_id) VALUES(p_crm,p_request,p_visit,p_actor,s.revision,fp,e.coverage_sha256,e.observed_at,e.expires_at,'match',rid) RETURNING approval_id INTO a;
 z:=petatoe_p0913.customer_operation_step_direct(a,'reserve',e.coverage_sha256);
 z:=petatoe_p0913.customer_operation_step_direct(a,'verify',e.coverage_sha256,rid,p_remote);
 z:=petatoe_p0913.customer_operation_step_direct(a,'link',NULL,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'linked' THEN RAISE EXCEPTION 'CUSTOMER_LINK_HOLD'; END IF;
 RETURN z||jsonb_build_object('remoteWrites',0,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0927_claim_transfer(p_actor uuid, p_issue uuid, p_action uuid, p_plan jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE w petatoe_p0913.warehouse_actions%ROWTYPE; ref text;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.warehouse_actor_p0932c(p_actor,p_issue,'claim') IS NOT TRUE THEN RAISE EXCEPTION 'WAREHOUSE_AUTH' USING ERRCODE='42501';END IF;
 -- Match the existing workflow row-lock order. Serialize direct transfer
 -- claims to prevent simultaneous overlapping unverified source allocations.
 PERFORM 1 FROM petatoe_p0913.inventory_dispatch_pending WHERE issue=p_issue FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','P0927_TRANSFER_SCOPE_HOLD','consumed',false);END IF;
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.inventory_dispatch_pending p JOIN petatoe_p12.finalization_evidence f ON f.issue=p.issue AND f.operation=p.operation AND f.remote_invoice=p.remote_invoice AND f.electronic_status='Valid' JOIN public.daftra_invoice_issue_requests q ON q.id=p.issue AND q.status='complete' JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice JOIN public.daftra_p0906_operation_ledger l ON l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice AND l.plan->>'issueRequestId'=p.issue::text AND l.plan#>>'{intent,storeId}'=p.store_id::text WHERE p.issue=p_issue) THEN RETURN jsonb_build_object('code','P0927_TRANSFER_SCOPE_HOLD','consumed',false);END IF;
 PERFORM pg_advisory_xact_lock(92702,2);
 SELECT * INTO w FROM petatoe_p0913.warehouse_actions WHERE id=p_action AND issue=p_issue FOR UPDATE;
 IF NOT FOUND OR w.kind<>'transfer' OR w.state<>'approved' OR w.plan IS DISTINCT FROM p_plan OR w.approved_by IS NULL OR w.approved_at IS NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims WHERE action_id=p_action) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c JOIN petatoe_p0913.warehouse_actions a ON a.id=c.action_id WHERE a.state<>'verified' AND c.plan->>'sourceStore'=w.plan->>'sourceStore' AND EXISTS(SELECT 1 FROM jsonb_array_elements(c.plan->'lines') x JOIN jsonb_array_elements(w.plan->'lines') y ON x->>'productId'=y->>'productId')) THEN RETURN jsonb_build_object('code','P0927_TRANSFER_CLAIM_HOLD','consumed',false);END IF;
 ref:='PETATOE-TRANSFER-'||w.id::text;
 INSERT INTO petatoe_p0913.warehouse_transfer_claims(action_id,issue,reference,plan,actor) VALUES(w.id,p_issue,ref,w.plan,p_actor);
 RETURN jsonb_build_object('code','P0927_TRANSFER_CLAIM','consumed',true,'actionId',w.id,'issueId',p_issue,'reference',ref,'plan',w.plan);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0927_inventory_scope(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE out_json jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active)
 OR public.has_screen_permission('daftraInventory','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0927_WAREHOUSE_DENIED' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object('code','P0927_INVENTORY_SCOPE','issueId',p.issue,'remoteInvoice',p.remote_invoice::text,'invoiceNumber',i.invoice_number,'invoiceDate',i.invoice_date::text,'storeId',p.store_id::text,
  'intent',jsonb_build_object('branchId',l.plan#>>'{intent,branchId}','storeId',l.plan#>>'{intent,storeId}','sourceId',l.plan#>>'{intent,sourceId}','reference',l.plan#>>'{intent,reference}','lines',l.plan#>'{intent,lines}'),'writeAllowed',false)
 INTO out_json
 FROM petatoe_p0913.inventory_dispatch_pending p
 JOIN petatoe_p12.finalization_evidence f ON f.issue=p.issue AND f.operation=p.operation AND f.remote_invoice=p.remote_invoice AND f.electronic_status='Valid'
 JOIN public.daftra_p0906_operation_ledger l ON l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice
 JOIN public.daftra_invoice_issue_requests q ON q.id=p.issue AND q.status='complete'
 JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice
 WHERE p.issue=p_issue AND petatoe_p0913.warehouse_actor_p0932c(auth.uid(),p.issue,'read') AND l.plan->>'schemaVersion'='2' AND l.plan->>'issueRequestId'=q.id::text AND l.plan->>'snapshotSha256'=q.snapshot_sha256
 AND q.snapshot_sha256=encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 AND l.plan#>>'{intent,branchId}'='1' AND l.plan#>>'{intent,storeId}'=p.store_id::text
 AND (l.plan#>>'{intent,sourceId}',p.store_id::text) IN (('1','2'),('2','3'))
 AND coalesce(l.plan#>>'{intent,invoiceDate}',l.plan#>>'{intent,executionDate}')=i.invoice_date::text
 AND EXISTS(SELECT 1 FROM jsonb_array_elements(l.plan#>'{intent,lines}') x WHERE x->'stock'='true'::jsonb);
 RETURN coalesce(out_json,jsonb_build_object('code','P0927_INVENTORY_SCOPE_HOLD','writeAllowed',false));
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0927_inventory_workspace(p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE out_rows jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active)
 OR public.has_screen_permission('daftraInventory','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0927_WAREHOUSE_DENIED' USING ERRCODE='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 100000 THEN RAISE EXCEPTION 'P0927_PAGE_HOLD' USING ERRCODE='22023'; END IF;
 SELECT coalesce(jsonb_agg(z.item ORDER BY z.recorded_at DESC,z.issue),'[]'::jsonb) INTO out_rows FROM (
 SELECT p.issue,p.recorded_at,jsonb_build_object(
 'issueId',p.issue,'invoiceNumber',i.invoice_number,'remoteInvoice',p.remote_invoice::text,'requestNumber',q.snapshot->'requestNumber',
 'invoiceDate',i.invoice_date,'executionDate',l.plan#>>'{intent,executionDate}','storeId',p.store_id::text,'routeName',l.plan#>>'{intent,routeName}',
 'observedDeliveryStatus',p.observed_delivery_status,'observedAt',p.recorded_at,
 'dispatchState',CASE WHEN ie.issue IS NOT NULL THEN 'posted_verified' WHEN p.observed_delivery_status='3' THEN 'pending' ELSE 'review_required' END,
 'requisitionId',ie.requisition::text,'stockJournalId',ie.stock_journal::text,
 'lines',(SELECT jsonb_agg(jsonb_build_object('productId',a.product_id,'quantity',a.qty,'name',coalesce((SELECT max(c.crm_name) FROM public.daftra_p0906_catalog_candidates c WHERE c.kind='item' AND c.branch_id=1 AND c.daftra_id::text=a.product_id),a.product_id)) ORDER BY a.product_id) FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(l.plan#>'{intent,lines}') x WHERE x->'stock'='true'::jsonb GROUP BY 1) a)) item
 FROM petatoe_p0913.inventory_dispatch_pending p
 JOIN petatoe_p12.finalization_evidence f ON f.issue=p.issue AND f.operation=p.operation AND f.remote_invoice=p.remote_invoice
 JOIN public.daftra_p0906_operation_ledger l ON l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice
 JOIN public.daftra_invoice_issue_requests q ON q.id=p.issue AND q.status='complete'
 JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice
 LEFT JOIN petatoe_p0913.inventory_finalization_evidence ie ON ie.issue=p.issue AND ie.operation=p.operation AND ie.remote_invoice=p.remote_invoice
 WHERE petatoe_p0913.warehouse_actor_p0932c(auth.uid(),p.issue,'read')
 ORDER BY p.recorded_at DESC,p.issue LIMIT p_limit OFFSET p_offset
 ) z;
 RETURN jsonb_build_object('code','P0927_INVENTORY_WORKSPACE','rows',out_rows,'writeAllowed',false,'limit',p_limit,'offset',p_offset);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0927_warehouse_workflow(p_actor uuid, p_issue uuid, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE p petatoe_p0913.inventory_dispatch_pending%ROWTYPE; a petatoe_p0913.warehouse_actions%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; plan jsonb; stock jsonb; ev jsonb; act uuid; kind text; issue_day date; r bigint; j bigint; movement jsonb; output jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.warehouse_actor_p0932c(p_actor,p_issue,p_action) IS NOT TRUE OR p_action NOT IN ('read','request','approve','cancel','verify_dispatch','verify_transfer') OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'WAREHOUSE_AUTH_OR_INPUT' USING ERRCODE='42501'; END IF;
 SELECT * INTO p FROM petatoe_p0913.inventory_dispatch_pending WHERE issue=p_issue FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','P0927_WORKFLOW_SCOPE_HOLD'); END IF;
 SELECT e.* INTO STRICT f FROM petatoe_p12.finalization_evidence e JOIN public.daftra_invoice_issue_requests q ON q.id=e.issue AND q.status='complete' JOIN public.sales_invoices i ON i.id=e.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice WHERE e.issue=p.issue AND e.operation=p.operation AND e.remote_invoice=p.remote_invoice;
 SELECT l.plan,i.invoice_date INTO STRICT plan,issue_day FROM public.daftra_p0906_operation_ledger l JOIN public.sales_invoices i ON i.id=f.local_invoice WHERE l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice AND l.plan->>'issueRequestId'=p.issue::text AND l.plan#>>'{intent,storeId}'=p.store_id::text;
 SELECT jsonb_agg(jsonb_build_object('productId',product_id,'quantity',qty) ORDER BY product_id) INTO stock FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(plan#>'{intent,lines}') x WHERE x->'stock'='true'::jsonb GROUP BY 1) s;
 IF stock IS NULL THEN RAISE EXCEPTION 'WAREHOUSE_STOCK_SCOPE'; END IF;
 IF p_action='request' THEN
  kind:=p_payload->>'kind';ev:=p_payload->'plan';
  IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND state IN ('requested','approved')) OR kind NOT IN ('dispatch','transfer') OR jsonb_typeof(ev) IS DISTINCT FROM 'object' OR ev->>'destinationStore' IS DISTINCT FROM p.store_id::text OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'WAREHOUSE_REQUEST_HOLD'; END IF;
  IF kind='transfer' THEN
   IF coalesce(ev->>'sourceStore','') NOT IN ('1','2','3') OR ev->>'sourceStore'=p.store_id::text OR jsonb_typeof(ev->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(ev->'lines') NOT BETWEEN 1 AND 100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ev->'lines') x WHERE jsonb_typeof(x->'quantity') IS DISTINCT FROM 'number' OR coalesce(x->>'quantity','') !~ '^[1-9][0-9]{0,8}$' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(stock) s WHERE s->>'productId'=x->>'productId' AND (s->>'quantity')::numeric >= (x->>'quantity')::numeric)) OR (SELECT count(DISTINCT x->>'productId') FROM jsonb_array_elements(ev->'lines') x)<>jsonb_array_length(ev->'lines') THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_PLAN_HOLD';END IF;
  ELSIF ev ? 'lines' OR ev ? 'sourceStore' THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_PLAN_HOLD'; END IF;
  INSERT INTO petatoe_p0913.warehouse_actions(issue,kind,plan,requested_by) VALUES(p_issue,kind,ev,p_actor);
 ELSIF p_action IN ('approve','cancel','verify_transfer') THEN
  IF coalesce(p_payload->>'actionId','') !~ '^[a-f0-9-]{36}$' THEN RAISE EXCEPTION 'WAREHOUSE_ACTION_ID'; END IF;
  act:=(p_payload->>'actionId')::uuid;SELECT * INTO STRICT a FROM petatoe_p0913.warehouse_actions WHERE id=act AND issue=p_issue FOR UPDATE;
  IF p_action='approve' THEN
   IF a.state<>'requested' OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN RAISE EXCEPTION 'WAREHOUSE_APPROVE_HOLD';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='approved',approved_by=p_actor,approved_at=clock_timestamp() WHERE id=act;
  ELSIF p_action='cancel' THEN
   IF a.state<>'requested' AND NOT(a.state='approved' AND a.kind='transfer' AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c WHERE c.action_id=a.id)) THEN RAISE EXCEPTION 'WAREHOUSE_CANCEL_HOLD';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='cancelled' WHERE id=act;
  ELSE
   ev:=p_payload->'proof';
   IF a.kind<>'transfer' OR a.state<>'approved' OR ev->>'sourceStore' IS DISTINCT FROM a.plan->>'sourceStore' OR ev->>'destinationStore' IS DISTINCT FROM a.plan->>'destinationStore' OR ev->'stockLines' IS DISTINCT FROM a.plan->'lines' THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_VERIFY_HOLD';END IF;
  END IF;
 ELSIF p_action='verify_dispatch' THEN
  ev:=p_payload->'proof';
  IF ev->>'remoteInvoice' IS DISTINCT FROM p.remote_invoice::text OR ev->>'storeId' IS DISTINCT FROM p.store_id::text OR ev->'stockLines' IS DISTINCT FROM stock THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_VERIFY_HOLD';END IF;
 END IF;
 IF p_action IN ('verify_transfer','verify_dispatch') THEN
  -- Serialize the two proof families across invoices before checking unique remote IDs.
  PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
  PERFORM pg_advisory_xact_lock(92702,1);
  IF jsonb_typeof(ev) IS DISTINCT FROM 'object' OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockJournalId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockCost','') !~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' OR (ev->>'stockCost')::numeric<=0 OR coalesce(ev->>'postingDate','') !~ '^\d{4}-\d{2}-\d{2}$' OR (ev->>'postingDate')::date<issue_day OR (ev->>'postingDate')::date>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR jsonb_typeof(ev->'movementIds') IS DISTINCT FROM 'array' OR jsonb_array_length(ev->'movementIds') NOT BETWEEN 1 AND 200 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ev->'movementIds') x WHERE jsonb_typeof(x) IS DISTINCT FROM 'string' OR (x#>>'{}') !~ '^[1-9][0-9]{0,14}$') OR (SELECT count(DISTINCT x) FROM jsonb_array_elements(ev->'movementIds') x)<>jsonb_array_length(ev->'movementIds') THEN RAISE EXCEPTION 'WAREHOUSE_PROOF_HOLD';END IF;
  r:=(ev->>'requisitionId')::bigint;j:=(ev->>'stockJournalId')::bigint;
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE invoice_journal=j OR payment_journal=j) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE payment_journal=j) THEN RAISE EXCEPTION 'WAREHOUSE_JOURNAL_COLLISION'; END IF;
  IF p_action='verify_transfer' THEN
   IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE requisition=r OR stock_journal=j) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_movements WHERE movement_id IN (SELECT (x#>>'{}')::bigint FROM jsonb_array_elements(ev->'movementIds') x)) OR jsonb_array_length(ev->'movementIds')<2*jsonb_array_length(a.plan->'lines') THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_COLLISION';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='verified',proof=ev,verified_at=clock_timestamp(),remote_requisition=r,stock_journal=j WHERE id=act;
   INSERT INTO petatoe_p0913.warehouse_transfer_movements(movement_id,action_id) SELECT (x#>>'{}')::bigint,act FROM jsonb_array_elements(ev->'movementIds') x;
  ELSE
   IF EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND kind='transfer' AND state IN ('requested','approved')) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE kind='transfer' AND (remote_requisition=r OR stock_journal=j)) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_movements WHERE movement_id IN (SELECT (x#>>'{}')::bigint FROM jsonb_array_elements(ev->'movementIds') x)) OR jsonb_array_length(ev->'movementIds')<jsonb_array_length(stock) THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_COLLISION';END IF;
   IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN
    IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue AND proof=ev AND requisition=r AND stock_journal=j) THEN RAISE EXCEPTION 'WAREHOUSE_PROOF_CHANGED';END IF;
   ELSE
    INSERT INTO petatoe_p0913.inventory_finalization_evidence(issue,operation,remote_invoice,requisition,stock_journal,store_id,stock_cost,proof) VALUES(p.issue,p.operation,p.remote_invoice,r,j,p.store_id,(ev->>'stockCost')::numeric,ev);
    INSERT INTO petatoe_p0913.inventory_finalization_movements(movement_id,issue) SELECT (x#>>'{}')::bigint,p_issue FROM jsonb_array_elements(ev->'movementIds') x;
   END IF;
   IF EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND kind='dispatch' AND state IN ('requested','approved') AND plan->>'requisitionId' IS DISTINCT FROM r::text) THEN RAISE EXCEPTION 'WAREHOUSE_ORIGINAL_REQUISITION_CHANGED';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='verified',proof=ev,verified_at=clock_timestamp(),remote_requisition=r,stock_journal=j WHERE issue=p_issue AND kind='dispatch' AND state IN ('requested','approved') AND plan->>'requisitionId'=r::text;
  END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',w.id,'kind',w.kind,'state',w.state,'plan',w.plan,'reference',CASE WHEN w.kind='transfer' THEN 'PETATOE-TRANSFER-'||w.id::text END,'requestedAt',w.requested_at,'approvedAt',w.approved_at,'verifiedAt',w.verified_at,'remoteRequisition',w.remote_requisition::text,'stockJournal',w.stock_journal::text,'remoteClaim',EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c WHERE c.action_id=w.id)) ORDER BY w.requested_at DESC),'[]'::jsonb) INTO output FROM (SELECT * FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue ORDER BY requested_at DESC LIMIT 100) w;
 RETURN jsonb_build_object('code','P0927_WORKFLOW_LOCAL','state',CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN 'posted_verified' ELSE 'pending' END,'actions',output);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0928_later_collection_port(p_actor uuid, p_issue uuid, p_revision bigint, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare is_contract boolean; result jsonb;
begin
 if NOT (petatoe_p0913.later_actor_p0932c(p_actor,p_issue) OR (p_action='status' AND p_payload IS NULL AND petatoe_p0913.correction_actor_p0932c(p_actor,p_issue))) then raise exception 'P0928_LATER_DENIED' using errcode='42501';end if;
 select exists(select 1 from public.daftra_invoice_issue_requests q join public.p10_contract_sessions s on s.request_id=q.request_id where q.id=p_issue) into is_contract;
 if is_contract and (p_action is distinct from 'status' or p_payload is not null) then raise exception 'P10_CONTRACT_LATER_COLLECTION_FORBIDDEN' using errcode='23514';end if;
 result:=public.p10_p0928_later_collection_internal(p_actor,p_issue,p_revision,p_action,p_payload);
 if is_contract then return jsonb_set(result,'{canSend}','false'::jsonb,true);end if;
 return result;
end $function$;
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
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0930_replacement_history(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; history jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN
   RAISE EXCEPTION 'P0930_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests
 WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF NOT EXISTS(SELECT 1 FROM public.daftra_integration_settings WHERE singleton AND revision=p_revision)
   OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
   OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN
   RAISE EXCEPTION 'P0930_SCOPE_CHANGED';
 END IF;
 WITH RECURSIVE lineage AS (
   SELECT c.* FROM petatoe_p0913.correction_cycles c WHERE c.replacement_issue=q.id AND c.request_id=q.request_id AND c.state='released'
   UNION ALL
   SELECT c.* FROM petatoe_p0913.correction_cycles c JOIN lineage n ON n.previous_cycle=c.id
   WHERE c.request_id=q.request_id AND c.generation=n.generation-1 AND c.state='released'
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('invoiceId',c.original_remote::text,'refundId',c.remote_refund::text,
    'gross',to_char(c.gross,'FM999999999999990.00'),'payments',coalesce((
      SELECT jsonb_agg(jsonb_build_array(v.invoice_id,v.payment_id) ORDER BY v.payment_id) FROM (
        SELECT c.original_remote::text AS invoice_id,r.original_payment::text AS payment_id FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id
        UNION ALL
        SELECT c.remote_refund::text,r.reverse_payment::text FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id
      ) v), '[]'::jsonb)) ORDER BY c.generation),'[]'::jsonb)
 INTO history FROM lineage c;
 RETURN history;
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
$function$;
CREATE OR REPLACE FUNCTION public.daftra_p09_review_issue_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); s public.daftra_integration_settings%ROWTYPE; v public.installation_execution_visits%ROWTYPE;
 ids uuid[]; expected uuid[]; day date; blockers text[]:=ARRAY[]::text[]; line_count integer:=0; qty numeric; line_id uuid; item jsonb; line_ids uuid[]:=ARRAY[]::uuid[]; expected_line_ids uuid[]; submitted_line_ids uuid[]; max_qty numeric; positive_count integer:=0; state_digest text;
BEGIN
 IF uid IS NULL OR petatoe_p0913.invoice_visit_p0932c(uid,p_request,p_visit) IS NOT TRUE OR NOT coalesce(public.has_screen_permission('installationCompletion','edit'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','view'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','add'),false) THEN RAISE EXCEPTION 'P090607B_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 IF p_request IS NULL OR p_visit IS NULL OR coalesce(cardinality(p_expected_visit_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_expected_visit_ids,NULL::uuid) IS NOT NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'P090607B_INVALID_INPUT' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P090607B_INVALID_LINES' USING ERRCODE='22023'; END IF;
 SELECT * INTO v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request;
 IF NOT FOUND THEN RAISE EXCEPTION 'P090607B_SCOPE_NOT_FOUND' USING ERRCODE='22023'; END IF;
 SELECT array_agg(x ORDER BY x) INTO ids FROM unnest(public.get_installation_execution_group_visit_ids(p_request,p_visit)) x;
 SELECT array_agg(x ORDER BY x) INTO expected FROM (SELECT DISTINCT unnest(p_expected_visit_ids) x) q;
 IF cardinality(expected)<>cardinality(p_expected_visit_ids) OR ids IS DISTINCT FROM expected OR coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR NOT coalesce(p_visit=ANY(ids),false) THEN blockers:=array_append(blockers,'GROUP_CHANGED'); END IF;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF day IS NULL OR v.installation_team_id IS NULL OR EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) AND (x.status IS DISTINCT FROM 'بانتظار التأكيد' OR x.installation_team_id IS DISTINCT FROM v.installation_team_id OR (x.completed_at AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day)) THEN blockers:=array_append(blockers,'GROUP_NOT_PENDING'); END IF;
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=p_request AND q.status='awaiting_issue') OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_request_visits q WHERE q.visit_id=ANY(ids)) THEN blockers:=array_append(blockers,'EXISTING_QUEUE'); END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices q WHERE q.installation_request_id=p_request AND (q.installation_execution_visit_id IS NULL OR q.installation_execution_visit_id=ANY(ids)) AND q.status IS DISTINCT FROM 'ملغاة') THEN blockers:=array_append(blockers,'EXISTING_INVOICE'); END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR jsonb_typeof(item->'executedQuantity') IS DISTINCT FROM 'number' OR jsonb_typeof(item->'scheduledQuantity') IS DISTINCT FROM 'number' OR coalesce(item->>'requestServiceId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'P090607B_INVALID_LINE' USING ERRCODE='22023'; END IF;
  line_id:=(item->>'requestServiceId')::uuid; qty:=(item->>'executedQuantity')::numeric;
  IF line_id=ANY(line_ids) THEN RAISE EXCEPTION 'P090607B_DUPLICATE_LINE' USING ERRCODE='22023'; END IF;
  line_ids:=array_append(line_ids,line_id); line_count:=line_count+1;
  IF qty<0 OR qty<>trunc(qty) OR (item->>'scheduledQuantity')::numeric<0 OR (item->>'scheduledQuantity')::numeric<>trunc((item->>'scheduledQuantity')::numeric) THEN RAISE EXCEPTION 'P090607B_INVALID_QUANTITY' USING ERRCODE='22023'; END IF;
  SELECT z.remaining_quantity INTO max_qty FROM public.get_installation_execution_visit_quantity_summary(p_request,p_visit) z WHERE z.request_service_id=line_id;
  IF NOT FOUND OR qty>max_qty OR max_qty IS NULL THEN blockers:=array_append(blockers,'QUANTITY_OR_SERVICE_CHANGED'); END IF;
  IF qty>0 THEN
   positive_count:=positive_count+1;
   IF NOT EXISTS(SELECT 1 FROM public.installation_execution_visit_services x JOIN public.installation_request_services rs ON rs.id=x.request_service_id WHERE x.visit_id=ANY(ids) AND x.request_service_id=line_id AND rs.installation_request_id=p_request) THEN blockers:=array_append(blockers,'SERVICE_NOT_IN_GROUP'); END IF;
  END IF;
 END LOOP;
 SELECT array_agg(DISTINCT z.request_service_id ORDER BY z.request_service_id) INTO expected_line_ids FROM public.get_installation_execution_visit_quantity_summary(p_request,p_visit) z;
 SELECT array_agg(x ORDER BY x) INTO submitted_line_ids FROM unnest(line_ids) x;
 IF expected_line_ids IS DISTINCT FROM submitted_line_ids THEN blockers:=array_append(blockers,'SERVICE_SET_CHANGED'); END IF;
 IF positive_count=0 THEN blockers:=array_append(blockers,'NO_EXECUTED_QUANTITY'); END IF;
 -- Initial protected handoff scope: finish the request, not an outstanding later visit.
 -- The request-level fence would otherwise suspend subsequent scheduling/collection.
 IF EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.installation_request_id=p_request AND NOT(x.id=ANY(coalesce(ids,ARRAY[]::uuid[]))) AND x.status NOT IN ('مؤكدة','ملغاة')) THEN blockers:=array_append(blockers,'OTHER_ACTIVE_VISITS_PILOT_HOLD'); END IF;
 IF EXISTS(SELECT 1 FROM public.installation_request_services rs WHERE rs.installation_request_id=p_request AND rs.quantity IS DISTINCT FROM (coalesce((SELECT sum(vs.executed_quantity) FROM public.installation_execution_visit_services vs JOIN public.installation_execution_visits ev ON ev.id=vs.visit_id WHERE ev.installation_request_id=p_request AND ev.status='مؤكدة' AND NOT(ev.id=ANY(coalesce(ids,ARRAY[]::uuid[]))) AND vs.request_service_id=rs.id),0)+coalesce((SELECT (x->>'executedQuantity')::numeric FROM jsonb_array_elements(p_lines) x WHERE (x->>'requestServiceId')::uuid=rs.id),0))) THEN blockers:=array_append(blockers,'REMAINING_QUANTITY_PILOT_HOLD'); END IF;
 IF NOT EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) AND x.collection_at IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM public.installation_requests x WHERE x.id=p_request AND x.collection_at IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM public.installation_request_collection x WHERE x.installation_request_id=p_request AND x.collected_at IS NOT NULL) THEN blockers:=array_append(blockers,'COLLECTION_STAGE_NOT_RECORDED'); END IF;
 IF EXISTS(SELECT 1 FROM public.installation_request_collection x WHERE x.installation_request_id=p_request AND nullif(btrim(x.invoice_number),'') IS NOT NULL) THEN blockers:=array_append(blockers,'MANUAL_INVOICE_REFERENCE_PRESENT'); END IF;
 -- Bind the preview to current source rows and submitted quantities; never expose the raw source JSON.
 SELECT encode(sha256(convert_to(jsonb_build_object('revision',s.revision,'request',(SELECT to_jsonb(r) FROM public.installation_requests r WHERE r.id=p_request),'visits',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.installation_execution_visits x WHERE x.installation_request_id=p_request),'visitServices',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.installation_execution_visit_services x JOIN public.installation_execution_visits ev ON ev.id=x.visit_id WHERE ev.installation_request_id=p_request),'services',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.installation_request_services x WHERE x.installation_request_id=p_request),'collection',(SELECT jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text) FROM public.installation_request_collection x WHERE x.installation_request_id=p_request),'receipts',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.event_id) FROM public.installation_collection_receipt_evidence x WHERE x.request_id=p_request),'lines',(SELECT jsonb_agg(x ORDER BY x->>'requestServiceId') FROM jsonb_array_elements(p_lines) x))::text,'UTF8')),'hex') INTO state_digest;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN state_digest:=encode(sha256(convert_to(state_digest||':cycle:'||petatoe_p0913.correction_open_cycle(p_request)::text,'UTF8')),'hex');END IF;
 SELECT coalesce(array_agg(DISTINCT x ORDER BY x),ARRAY[]::text[]) INTO blockers FROM unnest(blockers) x;
 RETURN jsonb_build_object('code','P090607B_HANDOFF_REVIEW','mode',s.requested_mode,'revision',s.revision,'requestId',p_request,'visitId',p_visit,'groupVisitIds',coalesce(ids,ARRAY[]::uuid[]),'executionDate',day,'lineCount',line_count,'positiveLineCount',positive_count,'scopeReady',cardinality(blockers)=0,'scopeSha256',state_digest,'blockers',blockers,'pilotEligible',cardinality(blockers)=0 AND s.requested_mode='manual' AND s.revision=4 AND EXISTS(SELECT 1 FROM public.p090607c_internal_pilot p WHERE p.singleton AND p.actor_id=uid AND p.request_id=p_request AND p.visit_id=p_visit AND p.enabled AND p.expires_at>clock_timestamp()),'handoffAllowed',false,'financialApproved',false,'dispatchAllowed',false,'writeAttempts',0);
END $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_calendar_read(p_screen text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb; is_admin boolean; total_count bigint;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles p where p.id=auth.uid() and p.is_active)
 or p_screen is null or p_screen not in ('contractsNew','contractsSessions')
 or public.has_screen_permission(p_screen,'view') is distinct from true then raise exception 'P10_CALENDAR_DENIED' using errcode='42501';end if;
 is_admin:=public.current_user_role()='super_admin'::public.app_role;
 if not is_admin and public.has_screen_permission('installationSchedule','view') is distinct from true and public.has_screen_permission('installationExecution','view') is distinct from true then raise exception 'P10_CALENDAR_DENIED' using errcode='42501';end if;
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>41 then raise exception 'P10_CALENDAR_RANGE';end if;
 with rows as (
 select v.id,v.scheduled_date as day,v.scheduled_time as slot,v.installation_team_id as team_id,t.name as team_name,
 a.appointment_car_id as car_id,ca.name as car_name,v.status,
 case when s.id is null then 'ordinary' else 'contract' end as kind,
 c.contract_number,s.ordinal,coalesce(oh.state,'none') as hold
 from public.installation_execution_visits v
 join public.installation_requests r on r.id=v.installation_request_id
 join public.installation_teams t on t.id=v.installation_team_id
 left join lateral public.installation_team_assignment_at(v.installation_team_id,v.scheduled_date) a on true
 left join public.appointment_cars ca on ca.id=a.appointment_car_id
 left join public.p10_contract_sessions s on s.request_id=r.id
 left join public.customer_contracts c on c.id=s.contract_id
 left join public.p10_contract_operational_holds oh on oh.contract_id=s.contract_id and s.request_id=any(oh.request_ids)
 where v.scheduled_date between p_from and p_to and v.scheduled_time is not null
 and public.can_access_installation_request_scope(r.representative_id,v.installation_team_id) is true
 and (s.id is not null or (p_screen='contractsNew' and v.status in ('بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد')))
 ), limited as (select * from rows order by day,slot,team_id,id limit 1500)
 select jsonb_build_object('from',p_from,'to',p_to,'total',(select count(*) from rows),
 'complete',(select count(*) from rows)<=1500,'rows',coalesce((select jsonb_agg(to_jsonb(l) order by l.day,l.slot,l.team_id,l.id) from limited l),'[]'::jsonb)) into result;
 return result;
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_template_archive(p_id uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t public.p10_contract_templates%rowtype;
begin
 if petatoe_p0913.actor_screen_p0932c(auth.uid(),'contractsTemplates','view') IS NOT TRUE OR petatoe_p0913.actor_screen_p0932c(auth.uid(),'contractsTemplates','delete') IS NOT TRUE then raise exception 'P10_TEMPLATE_DENIED' using errcode='42501';end if;select * into t from public.p10_contract_templates where id=p_id for update;
 if not found then raise exception 'P10_TEMPLATE_MISSING';end if;
 if t.archived then return to_jsonb(t);end if;
 if t.revision is distinct from p_revision then raise exception 'P10_TEMPLATE_STALE';end if;
 update public.p10_contract_templates set archived=true,revision=revision+1,actor_id=auth.uid(),updated_at=now() where id=p_id returning * into t;
 insert into public.p10_contract_template_versions(template_id,revision,evidence,actor_id) values(t.id,t.revision,to_jsonb(t),auth.uid());return to_jsonb(t);
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_template_save(p_id uuid, p_revision bigint, p_name text, p_days integer, p_sessions jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t public.p10_contract_templates%rowtype;s jsonb;l jsonb;clean jsonb:='[]'::jsonb;lines jsonb;n integer;net numeric;discount numeric;
begin
 if petatoe_p0913.actor_screen_p0932c(auth.uid(),'contractsTemplates','view') IS NOT TRUE OR NOT (petatoe_p0913.actor_screen_p0932c(auth.uid(),'contractsTemplates','add') OR petatoe_p0913.actor_screen_p0932c(auth.uid(),'contractsTemplates','edit')) then raise exception 'P10_TEMPLATE_DENIED' using errcode='42501';end if;
 if p_id is null or p_name is null or length(trim(p_name)) not between 1 and 180 or p_days is null or p_days not between 1 and 3660 or jsonb_typeof(p_sessions) is distinct from 'array' or jsonb_array_length(p_sessions) not between 1 and 120 or octet_length(p_sessions::text)>262144 then raise exception 'P10_INVALID_TEMPLATE';end if;
 for s in select value from jsonb_array_elements(p_sessions) loop
  n:=(s->>'duration')::integer;discount:=(s->>'discount')::numeric;net:=0;lines:='[]'::jsonb;
  if n is null or n not between 1 and 120 or discount is null or discount<0 or discount<>round(discount,2) or jsonb_typeof(s->'services') is distinct from 'array' or jsonb_array_length(s->'services') not between 1 and 100 then raise exception 'P10_INVALID_TEMPLATE_SESSION';end if;
  for l in select value from jsonb_array_elements(s->'services') loop
   if not exists(select 1 from public.installation_service_types where id=(l->>'service_type_id')::uuid and is_active)
    or (l->>'quantity')::numeric is null or (l->>'quantity')::numeric not between 1 and 10000 or (l->>'quantity')::numeric<>trunc((l->>'quantity')::numeric)
    or (l->>'unit_price')::numeric is null or (l->>'unit_price')::numeric not between 0 and 10000000 or (l->>'unit_price')::numeric<>round((l->>'unit_price')::numeric,2)
    or exists(select 1 from jsonb_array_elements(lines) a where a->>'service_type_id'=l->>'service_type_id') then raise exception 'P10_INVALID_TEMPLATE_SERVICE';end if;
   net:=net+(l->>'unit_price')::numeric*(l->>'quantity')::numeric;
   lines:=lines||jsonb_build_array(jsonb_build_object('service_type_id',(l->>'service_type_id')::uuid,'quantity',(l->>'quantity')::integer,'unit_price',to_char((l->>'unit_price')::numeric,'FM999999999999990.00')));
  end loop;
  if discount>net+round(net*.15,2) then raise exception 'P10_INVALID_TEMPLATE_DISCOUNT';end if;
  clean:=clean||jsonb_build_array(jsonb_build_object('duration',n,'discount',to_char(discount,'FM999999999999990.00'),'services',lines));
 end loop;
 -- Explicit allowlist excludes customer data, pets, payments and bookings.
 select * into t from public.p10_contract_templates where id=p_id for update;
 if found then
  if petatoe_p0913.actor_screen_p0932c(auth.uid(),'contractsTemplates','edit') IS NOT TRUE then raise exception 'P10_TEMPLATE_EDIT_DENIED' using errcode='42501';end if;
  if t.archived then raise exception 'P10_TEMPLATE_ARCHIVED';end if;
  if t.name=trim(p_name) and t.duration_days=p_days and t.sessions=clean then return to_jsonb(t);end if;
  if t.revision is distinct from p_revision then raise exception 'P10_TEMPLATE_STALE';end if;
  update public.p10_contract_templates set name=trim(p_name),duration_days=p_days,sessions=clean,revision=revision+1,updated_at=now(),actor_id=auth.uid() where id=p_id returning * into t;
 else
  if petatoe_p0913.actor_screen_p0932c(auth.uid(),'contractsTemplates','add') IS NOT TRUE then raise exception 'P10_TEMPLATE_ADD_DENIED' using errcode='42501';end if;
  if coalesce(p_revision,0)<>0 then raise exception 'P10_TEMPLATE_STALE';end if;
  insert into public.p10_contract_templates(id,name,duration_days,sessions,actor_id) values(p_id,trim(p_name),p_days,clean,auth.uid()) returning * into t;
 end if;
 insert into public.p10_contract_template_versions(template_id,revision,evidence,actor_id) values(t.id,t.revision,to_jsonb(t),auth.uid());
 return to_jsonb(t);
end $function$;
CREATE OR REPLACE FUNCTION public.p10_known_customer_documents_original(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; client bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN
   RAISE EXCEPTION 'P0930_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests
 WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF NOT petatoe_p0913.controlled_mode_active(p_revision) OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
    OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
    OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
    OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 THEN RAISE EXCEPTION 'P0930_SCOPE_CHANGED'; END IF;
 SELECT d.daftra_id INTO STRICT client
 FROM public.daftra_customer_links d WHERE d.crm_id=(q.snapshot->>'customerId')::uuid AND d.branch_id=1;

 RETURN (WITH prior AS (
   SELECT a.id,f.remote_invoice,f.remote_payment,l.plan
   FROM public.daftra_invoice_issue_requests a
   JOIN petatoe_p12.finalization_evidence f ON f.issue=a.id
   JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation AND l.state='complete' AND l.remote_id=f.remote_invoice
   JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.status='صادرة' AND NOT i.is_without_invoice
   WHERE a.id<>q.id AND a.request_id<>q.request_id AND a.status='complete'
     AND a.snapshot->>'customerId'=q.snapshot->>'customerId' AND f.electronic_status='Valid'
     AND l.plan#>>'{intent,clientId}'=client::text AND l.plan->>'issueRequestId'=a.id::text
     AND l.plan->>'snapshotSha256'=a.snapshot_sha256
 ), receipt AS (
   SELECT p.remote_invoice,p.remote_payment AS id,p.plan#>'{paymentEvents,0}' AS proof
   FROM prior p WHERE p.remote_payment IS NOT NULL
   UNION ALL
   SELECT p.remote_invoice,e.remote_payment,e.proof FROM prior p
   JOIN petatoe_p0913.collection_payment_evidence e ON e.issue=p.id
   UNION ALL
   SELECT p.remote_invoice,e.remote_payment,
     jsonb_build_object('reference','PETATOE-PAY-'||e.id::text,'method',e.method,'treasuryId',e.treasury_id::text,'amount',e.amount,'date',e.paid_date::text)
   FROM prior p JOIN petatoe_p0913.later_collection_receipts e ON e.issue=p.id WHERE e.state='complete'
 )
 SELECT jsonb_build_object(
  'invoices',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.remote_invoice::text,'reference',p.plan#>>'{intent,reference}',
    'day',coalesce(p.plan#>>'{intent,invoiceDate}',p.plan#>>'{intent,executionDate}'),'gross',p.plan#>>'{intent,gross}')) FROM prior p),'[]'::jsonb),
  'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('invoiceId',r.remote_invoice::text,'id',r.id::text,'reference',r.proof->>'reference',
    'method',r.proof->>'method','treasuryId',r.proof->>'treasuryId','amount',r.proof->>'amount','day',r.proof->>'date')) FROM receipt r),'[]'::jsonb)
 ));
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
END $function$;
DO $test$ DECLARE u record; r record; n int:=0; q uuid; a uuid; c uuid; req uuid; vis uuid; old_sub text:=current_setting('request.jwt.claim.sub',true);old_claims text:=current_setting('request.jwt.claims',true);BEGIN
 SELECT id INTO STRICT q FROM public.user_profiles WHERE full_name='قاسم مكه' AND is_active;
 SELECT id INTO STRICT c FROM public.user_profiles WHERE role='chairman' AND is_active LIMIT 1;
 SELECT id INTO STRICT a FROM public.user_profiles WHERE role='super_admin' AND is_active LIMIT 1;
 SELECT installation_request_id,id INTO STRICT req,vis FROM public.installation_execution_visits WHERE status='بانتظار التأكيد' ORDER BY id LIMIT 1;
 IF petatoe_p0913.invoice_actor_p0932c(q) IS NOT TRUE OR petatoe_p0913.invoice_visit_p0932c(q,req,vis) IS NOT TRUE OR petatoe_p0913.invoice_actor_p0932c(c) IS NOT FALSE OR petatoe_p0913.invoice_actor_p0932c(a) IS NOT TRUE OR petatoe_p0913.invoice_actor_p0932c(NULL) IS NOT FALSE THEN RAISE EXCEPTION 'P0932C_ACTOR_TEST'; END IF;
 IF petatoe_p0913.invoice_visit_p0932c(q,gen_random_uuid(),vis) IS NOT FALSE OR petatoe_p0913.invoice_visit_p0932c(q,req,gen_random_uuid()) IS NOT FALSE OR petatoe_p0913.invoice_issue_p0932c(q,gen_random_uuid()) IS NOT FALSE OR petatoe_p0913.actor_visit_scope_p0932c(q,req,ARRAY[vis,vis]) IS NOT FALSE THEN RAISE EXCEPTION 'P0932C_SCOPE_TEST';END IF;
 IF petatoe_p0913.actor_screen_p0932c(q,'daftraFullReturn','add') OR petatoe_p0913.actor_screen_p0932c(q,'daftraSettings','edit') OR petatoe_p0913.actor_screen_p0932c(q,'daftraInventory','view') OR petatoe_p0913.actor_screen_p0932c(q,'contractsNew','add') THEN RAISE EXCEPTION 'P0932C_PRIVILEGE_EXPANSION';END IF;
 -- Compare explicit actor scope against the preexisting caller-scope function on current data.
 FOR u IN SELECT id FROM public.user_profiles WHERE is_active LOOP
  PERFORM set_config('request.jwt.claim.sub',u.id::text,true);PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u.id,'role','authenticated')::text,true);
  FOR r IN SELECT v.id,v.installation_request_id,v.installation_team_id,i.representative_id FROM public.installation_execution_visits v JOIN public.installation_requests i ON i.id=v.installation_request_id ORDER BY v.id LIMIT 50 LOOP
   IF petatoe_p0913.actor_visit_scope_p0932c(u.id,r.installation_request_id,ARRAY[r.id]) IS DISTINCT FROM coalesce(public.can_access_installation_request_scope(r.representative_id,r.installation_team_id),false) THEN RAISE EXCEPTION 'P0932C_SCOPE_PARITY';END IF;n:=n+1;
  END LOOP;
 END LOOP;
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);PERFORM set_config('request.jwt.claims',coalesce(old_claims,'{}'),true);
 IF has_function_privilege('authenticated','public.daftra_p0932_customer_actor_check(uuid)','EXECUTE') OR has_function_privilege('anon','public.daftra_p0932_customer_actor_check(uuid)','EXECUTE') OR NOT has_function_privilege('service_role','public.daftra_p0932_customer_actor_check(uuid)','EXECUTE') THEN RAISE EXCEPTION 'P0932C_SERVICE_ACL';END IF;
 IF has_function_privilege('authenticated','petatoe_p0913.actor_screen_p0932c(uuid,text,text)','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.invoice_issue_p0932c(uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'P0932C_PRIVATE_ACL';END IF;
END $test$;
