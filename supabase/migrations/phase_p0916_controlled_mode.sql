-- Controlled live is a distinct opt-in policy; underlying global mode remains manual.
BEGIN;
CREATE TABLE petatoe_p0913.controlled_mode(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 enabled boolean NOT NULL DEFAULT false,
 settings_revision bigint NOT NULL,
 generation bigint NOT NULL DEFAULT 0 CHECK(generation>=0),
 changed_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
INSERT INTO petatoe_p0913.controlled_mode(singleton,enabled,settings_revision)
SELECT true,false,revision FROM public.daftra_integration_settings WHERE singleton;
ALTER TABLE petatoe_p0913.controlled_mode ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.controlled_mode FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE petatoe_p0913.controlled_mode_audit(
 generation bigint PRIMARY KEY,
 old_enabled boolean NOT NULL,new_enabled boolean NOT NULL,
 settings_revision bigint NOT NULL,actor uuid,
 source text NOT NULL CHECK(source IN ('settings','operator_deployment')),
 changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK((source='settings' AND actor IS NOT NULL) OR (source='operator_deployment' AND actor IS NULL))
);
ALTER TABLE petatoe_p0913.controlled_mode_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.controlled_mode_audit FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.controlled_mode_active(p_revision bigint)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=m.settings_revision WHERE m.singleton AND m.enabled AND s.revision=p_revision)
$$;
REVOKE ALL ON FUNCTION petatoe_p0913.controlled_mode_active(bigint) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.controlled_coverage_fresh()
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.expires_at>clock_timestamp()+interval '2 minutes' AND t.observed_at>clock_timestamp()-interval '13 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb)
$$;
REVOKE ALL ON FUNCTION petatoe_p0913.controlled_coverage_fresh() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_scope_allowed(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_scope text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision
 WHERE c.singleton AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) AND c.actor_id=p_actor AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.settings_revision=p_revision AND c.scope_sha256=p_scope
 AND c.execution_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND c.expires_at>clock_timestamp()
 AND EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=p_actor AND p.is_active AND p.role='super_admin'))
$function$
;
CREATE OR REPLACE FUNCTION petatoe_p0913.authorize_controlled_live(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; v public.installation_execution_visits%ROWTYPE; b jsonb; prior_sub text; prior_claims text; day date; exp timestamptz; line jsonb; authorized_now timestamptz;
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
END $function$
;
CREATE FUNCTION public.daftra_p0916_get_mode()
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE b jsonb; m petatoe_p0913.controlled_mode%ROWTYPE; active boolean;
BEGIN
 b:=public.daftra_p09_get_settings();
 SELECT * INTO STRICT m FROM petatoe_p0913.controlled_mode WHERE singleton;
 active:=petatoe_p0913.controlled_mode_active((b->>'revision')::bigint);
 RETURN b||jsonb_build_object('selected_mode',CASE WHEN active THEN 'controlled' ELSE b->>'requested_mode' END,'controlled_enabled',active,'controlled_generation',m.generation,'coverage_fresh',petatoe_p0913.controlled_coverage_fresh(),'automatic_enabled',false);
END $$;
REVOKE ALL ON FUNCTION public.daftra_p0916_get_mode() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0916_get_mode() TO authenticated;
CREATE FUNCTION public.daftra_p0916_save_mode(p_mode text,p_expected_revision bigint,p_expected_generation bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE s public.daftra_integration_settings%ROWTYPE; m petatoe_p0913.controlled_mode%ROWTYPE; actor uuid:=auth.uid(); want boolean; previous boolean; b jsonb;
BEGIN
 IF actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=actor AND is_active) OR public.has_screen_permission('daftraSettings','view') IS NOT TRUE OR public.has_screen_permission('daftraSettings','edit') IS NOT TRUE THEN RAISE EXCEPTION 'P0916_DENIED' USING ERRCODE='42501'; END IF;
 IF p_mode IS NULL OR p_mode NOT IN ('manual','simulation','controlled') THEN RAISE EXCEPTION 'P0916_MODE_HOLD' USING ERRCODE='23514'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 SELECT * INTO STRICT m FROM petatoe_p0913.controlled_mode WHERE singleton FOR UPDATE;
 IF p_expected_revision IS DISTINCT FROM s.revision OR p_expected_generation IS DISTINCT FROM m.generation THEN RAISE EXCEPTION 'P0916_SETTINGS_CONFLICT' USING ERRCODE='40001'; END IF;
 want:=p_mode='controlled'; previous:=petatoe_p0913.controlled_mode_active(s.revision);
 IF want AND NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0916_DENIED' USING ERRCODE='42501'; END IF;
 IF want AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'P0916_AUTOMATIC_HOLD'; END IF;
 IF previous IS DISTINCT FROM want OR (CASE WHEN want THEN 'manual' ELSE p_mode END) IS DISTINCT FROM s.requested_mode OR m.enabled IS DISTINCT FROM want THEN
  -- An issued/sent_unknown request remains fenced and recoverable. Disable revokes unused scopes, not financial links.
  DELETE FROM petatoe_p0913.controlled_live_scope;
  IF (CASE WHEN want THEN 'manual' ELSE p_mode END) IS DISTINCT FROM s.requested_mode THEN
   b:=public.daftra_p09_save_mode(CASE WHEN want THEN 'manual' ELSE p_mode END,s.revision);
   SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
  END IF;
  UPDATE petatoe_p0913.controlled_mode SET enabled=want,settings_revision=s.revision,generation=m.generation+1,changed_at=clock_timestamp() WHERE singleton;
  INSERT INTO petatoe_p0913.controlled_mode_audit(generation,old_enabled,new_enabled,settings_revision,actor,source) VALUES(m.generation+1,previous,want,s.revision,actor,'settings');
 END IF;
 RETURN public.daftra_p0916_get_mode();
END $$;
REVOKE ALL ON FUNCTION public.daftra_p0916_save_mode(text,bigint,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0916_save_mode(text,bigint,bigint) TO authenticated;
-- Preflight read only. Exact narrow contract mirrored from the owner-only authorizer.
CREATE FUNCTION petatoe_p0913.controlled_candidate(p_request uuid,p_visit uuid,p_lines jsonb)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $$
DECLARE v public.installation_execution_visits%ROWTYPE; day date; line jsonb;
BEGIN
 SELECT * INTO v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request;
 IF NOT FOUND OR v.status IS DISTINCT FROM 'بانتظار التأكيد' THEN RETURN false; END IF;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF day IS DISTINCT FROM (statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request) THEN RETURN false; END IF;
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
END $$;
REVOKE ALL ON FUNCTION petatoe_p0913.controlled_candidate(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.daftra_p0915_review_handoff(p_request uuid,p_visit uuid,p_expected_visit_ids uuid[],p_lines jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE b jsonb; active boolean; candidate boolean; fresh boolean; eligible boolean;
BEGIN
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 active:=petatoe_p0913.controlled_mode_active((b->>'revision')::bigint);
 candidate:=active AND b->'scopeReady'='true'::jsonb AND petatoe_p0913.controlled_candidate(p_request,p_visit,p_lines);
 fresh:=petatoe_p0913.controlled_coverage_fresh();
 eligible:=candidate AND fresh AND NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp());
 RETURN b||jsonb_build_object('generalEligible',eligible,'controlledEnabled',active,'controlledCandidate',candidate,'coverageFresh',fresh);
END $$;
CREATE OR REPLACE FUNCTION public.daftra_p0915_general_handoff(p_request uuid,p_visit uuid,p_expected_visit_ids uuid[],p_expected_revision bigint,p_expected_scope_sha256 text,p_lines jsonb,p_remaining_action text,p_schedule jsonb,p_notes text,p_operation_key text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE uid uuid:=auth.uid(); b jsonb;
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=uid AND is_active AND role='super_admin') OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 -- Serialize user confirmation with settings transitions. No scope is reserved by merely viewing the form.
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 b:=public.daftra_p0915_review_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 IF b->'generalEligible' IS DISTINCT FROM 'true'::jsonb OR b->>'revision' IS DISTINCT FROM p_expected_revision::text OR b->>'scopeSha256' IS DISTINCT FROM p_expected_scope_sha256 THEN RAISE EXCEPTION 'P0916_CONTROLLED_HANDOFF_HOLD'; END IF;
 PERFORM petatoe_p0913.authorize_controlled_live(uid,p_request,p_visit,p_expected_revision,p_expected_visit_ids,p_lines);
 RETURN petatoe_p0913.prepare_general_issue_request(p_request,p_visit,p_expected_visit_ids,p_expected_revision,p_expected_scope_sha256,p_lines,p_remaining_action,p_schedule,p_notes,p_operation_key);
END $$;
REVOKE ALL ON FUNCTION public.daftra_p0915_review_handoff(uuid,uuid,uuid[],jsonb), public.daftra_p0915_general_handoff(uuid,uuid,uuid[],bigint,text,jsonb,text,jsonb,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0915_review_handoff(uuid,uuid,uuid[],jsonb), public.daftra_p0915_general_handoff(uuid,uuid,uuid[],bigint,text,jsonb,text,jsonb,text,text) TO authenticated;
COMMIT;