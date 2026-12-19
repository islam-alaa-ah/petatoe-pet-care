-- P09.18: renew only independently observed administrator evidence.
-- No public refresh endpoint, no credential storage, no financial writes.
BEGIN;
CREATE TABLE petatoe_p0913.linked_audit_refresh_log(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 issue_id uuid NOT NULL REFERENCES public.daftra_invoice_issue_requests(id),
 previous_revision bigint NOT NULL,
 settings_revision bigint NOT NULL,
 controlled_generation bigint NOT NULL,
 previous_observed_at timestamptz NOT NULL,
 observed_at timestamptz NOT NULL,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 permissions_count integer NOT NULL CHECK(permissions_count>0),
 refund_count integer NOT NULL CHECK(refund_count>0),
 credit_count integer NOT NULL CHECK(credit_count>0),
 evidence_sha256 text NOT NULL CHECK(evidence_sha256 ~ '^[a-f0-9]{64}$'),
 source text NOT NULL DEFAULT 'independent_admin_connector' CHECK(source='independent_admin_connector'),
 UNIQUE(issue_id,observed_at)
);
ALTER TABLE petatoe_p0913.linked_audit_refresh_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.linked_audit_refresh_log FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.refresh_admin_evidence(p_revision bigint,p_generation bigint,p_observed_at timestamptz,p_username_sha256 text,p_permissions jsonb,p_refunds jsonb,p_credits jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
DECLARE s public.daftra_integration_settings%ROWTYPE; m petatoe_p0913.controlled_mode%ROWTYPE; b petatoe_p0913.linked_audit_baseline%ROWTYPE; now_at timestamptz; d jsonb; row_data jsonb; typ text; n integer; digest text;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 SELECT * INTO STRICT m FROM petatoe_p0913.controlled_mode WHERE singleton FOR UPDATE;
 now_at:=clock_timestamp();
 IF s.revision IS DISTINCT FROM p_revision OR m.generation IS DISTINCT FROM p_generation OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'P0918_MODE_CONFLICT'; END IF;
 -- Never change evidence while an authorization or issue is active. Recovery is a separate path.
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>now_at) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') THEN RAISE EXCEPTION 'P0918_ACTIVE_OPERATION_HOLD'; END IF;
 SELECT t.* INTO STRICT b FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.staff_id=3 AND t.role_id=4 FOR UPDATE OF t;
 IF p_observed_at IS NULL OR p_observed_at<=b.observed_at OR p_observed_at>now_at+interval '30 seconds' OR p_observed_at<now_at-interval '2 minutes' THEN RAISE EXCEPTION 'P0918_OBSERVATION_HOLD'; END IF;
 IF p_username_sha256 IS DISTINCT FROM b.username_sha256 THEN RAISE EXCEPTION 'P0918_IDENTITY_HOLD'; END IF;
 IF jsonb_typeof(p_permissions) IS DISTINCT FROM 'array' OR jsonb_array_length(p_permissions) NOT BETWEEN 6 AND 200 OR NOT (p_permissions @> '[24,2109,2118,4,25,131]'::jsonb) OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_permissions) x WHERE jsonb_typeof(x)<>'number' OR x::text !~ '^[1-9][0-9]{0,9}$') OR (SELECT count(DISTINCT x) FROM jsonb_array_elements(p_permissions) x)<>jsonb_array_length(p_permissions) THEN RAISE EXCEPTION 'P0918_PERMISSION_HOLD'; END IF;
 FOR typ,d IN SELECT '6',p_refunds UNION ALL SELECT '5',p_credits LOOP
  IF jsonb_typeof(d) IS DISTINCT FROM 'array' OR jsonb_array_length(d) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P0918_DOCUMENT_SET_HOLD'; END IF;
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(d) x WHERE x->>2<>'3') OR (SELECT count(DISTINCT x->>0) FROM jsonb_array_elements(d) x)<>jsonb_array_length(d) THEN RAISE EXCEPTION 'P0918_POSITIVE_CONTROL_HOLD'; END IF;
  FOR row_data IN SELECT x FROM jsonb_array_elements(d) x LOOP
   IF jsonb_typeof(row_data) IS DISTINCT FROM 'array' OR jsonb_array_length(row_data)<>9 OR coalesce(row_data->>0,'') !~ '^[1-9][0-9]{0,14}$' OR coalesce(row_data->>1,'') !~ '^[1-9][0-9]{0,14}$' OR coalesce(row_data->>2,'') !~ '^[1-9][0-9]{0,14}$' OR row_data->>3 IS DISTINCT FROM '1' OR row_data->>4 IS DISTINCT FROM typ OR coalesce(row_data->>5,'') NOT IN ('0','1') OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence e WHERE e.issue=b.issue_id AND (row_data->>7=e.remote_invoice::text OR row_data->>8=e.remote_invoice::text)) THEN RAISE EXCEPTION 'P0918_DOCUMENT_SCOPE_HOLD'; END IF;
  END LOOP;
 END LOOP;
 digest:=encode(sha256(convert_to(jsonb_build_object('revision',p_revision,'generation',p_generation,'observed',p_observed_at,'identity',p_username_sha256,'permissions',p_permissions,'refunds',p_refunds,'credits',p_credits)::text,'UTF8')),'hex');
 UPDATE petatoe_p0913.linked_audit_baseline SET settings_revision=p_revision,observed_at=p_observed_at,expires_at=p_observed_at+interval '12 hours',permissions=p_permissions,refunds=p_refunds,credits=p_credits
 WHERE issue_id=b.issue_id AND observed_at=b.observed_at AND fingerprint=b.fingerprint;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'P0918_CAS_HOLD'; END IF;
 INSERT INTO petatoe_p0913.linked_audit_refresh_log(issue_id,previous_revision,settings_revision,controlled_generation,previous_observed_at,observed_at,permissions_count,refund_count,credit_count,evidence_sha256)
 VALUES(b.issue_id,b.settings_revision,p_revision,p_generation,b.observed_at,p_observed_at,jsonb_array_length(p_permissions),jsonb_array_length(p_refunds),jsonb_array_length(p_credits),digest);
 IF NOT petatoe_p0913.controlled_coverage_fresh() THEN RAISE EXCEPTION 'P0918_REFRESH_VERIFY_HOLD'; END IF;
 RETURN jsonb_build_object('status','VERIFIED','revision',p_revision,'generation',p_generation,'observedAt',p_observed_at,'preflightUntil',p_observed_at+interval '13 minutes','dispatchUntil',p_observed_at+interval '15 minutes','permissions',jsonb_array_length(p_permissions),'refunds',jsonb_array_length(p_refunds),'credits',jsonb_array_length(p_credits),'dispatchAllowed',false);
END $$;
REVOKE ALL ON FUNCTION petatoe_p0913.refresh_admin_evidence(bigint,bigint,timestamptz,text,jsonb,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_coverage_fresh()
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.settings_revision=(SELECT revision FROM public.daftra_integration_settings WHERE singleton) AND t.expires_at>clock_timestamp()+interval '2 minutes' AND t.observed_at>clock_timestamp()-interval '13 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb)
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
 WHERE t.branch_id=1 AND t.settings_revision=s.revision AND t.expires_at>clock_timestamp() AND t.observed_at>clock_timestamp()-interval '15 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb;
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
CREATE OR REPLACE FUNCTION public.daftra_p0915_dispatch_coverage(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 WHERE t.branch_id=1 AND t.settings_revision=p_revision AND t.expires_at>clock_timestamp() AND t.observed_at>clock_timestamp()-interval '15 minutes'
 AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb
 ORDER BY t.observed_at DESC,t.issue_id LIMIT 1;
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('branchId',b.branch_id,'staffId',b.staff_id,'roleId',b.role_id,'permissions',b.permissions,
 'usernameSha256',b.username_sha256,'refunds',b.refunds,'credits',b.credits,'observedAt',b.observed_at,
 'expiresAt',least(b.expires_at,b.observed_at+interval '15 minutes'),'adminVerified',true);
END $function$
;
COMMIT;