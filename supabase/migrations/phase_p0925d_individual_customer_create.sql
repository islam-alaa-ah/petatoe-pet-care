-- P09.25D: explicit individual customer creation; no invoice authority.
-- Only a server-authenticated, approved appointment may acquire the durable one-shot claim.
-- Recovery can only verify/link an existing claim against a new independent full reference; never resend.
CREATE OR REPLACE FUNCTION petatoe_p0913.customer_operation_step(p_approval uuid, p_action text, p_fresh_coverage text DEFAULT NULL::text, p_remote_id bigint DEFAULT NULL::bigint, p_remote jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE a petatoe_p0913.customer_operation_approval%ROWTYPE; o petatoe_p0913.customer_operation_ledger%ROWTYPE;
 s public.daftra_integration_settings%ROWTYPE; ident jsonb; identity_hash text; remote_hash text; phone_hash text; rn text; rp text; rs text; existing bigint; fresh_recovery boolean:=false;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('reserve','claim','verify','link') THEN RAISE EXCEPTION 'CUSTOMER_ACTION_HOLD'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT * INTO STRICT a FROM petatoe_p0913.customer_operation_approval WHERE approval_id=p_approval FOR UPDATE;
 fresh_recovery:=s.requested_mode='manual' AND a.action_kind='create' AND p_action IN ('verify','link') AND EXISTS(SELECT 1 FROM petatoe_p0913.customer_match_reference e WHERE e.singleton AND e.settings_revision=s.revision AND e.coverage_sha256=p_fresh_coverage AND e.observed_at<=clock_timestamp() AND e.expires_at>clock_timestamp() FOR SHARE);
 IF NOT ((s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled FOR SHARE))
 OR (s.requested_mode='manual' AND ((a.action_kind='match' AND p_action IN ('reserve','verify','link')) OR (a.action_kind='create' AND p_action IN ('reserve','claim','verify','link'))) AND petatoe_p0913.controlled_mode_active(s.revision)
 AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled)
 AND (fresh_recovery OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_match_reference e WHERE singleton AND e.settings_revision=s.revision AND e.coverage_sha256=a.coverage_sha256 AND e.observed_at=a.observed_at AND e.expires_at=a.expires_at AND e.observed_at<=clock_timestamp() AND e.expires_at>clock_timestamp() FOR SHARE)))) THEN RAISE EXCEPTION 'CUSTOMER_LIVE_HOLD'; END IF;
 IF a.settings_revision<>s.revision OR a.observed_at>clock_timestamp() OR (a.expires_at<=clock_timestamp() AND NOT fresh_recovery) OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=a.actor_id AND is_active AND role='super_admin' FOR SHARE) THEN RAISE EXCEPTION 'CUSTOMER_APPROVAL_HOLD'; END IF;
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
CREATE FUNCTION public.daftra_p0925_customer_create_step(p_actor uuid,p_request_number text,p_request uuid,p_visit uuid,p_crm uuid,p_coverage_sha256 text,p_count integer,p_action text,p_remote jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE s public.daftra_integration_settings%ROWTYPE; e petatoe_p0913.customer_match_reference%ROWTYPE; a petatoe_p0913.customer_operation_approval%ROWTYPE; o petatoe_p0913.customer_operation_ledger%ROWTYPE; ident jsonb; scope jsonb; fp text; z jsonb; rid bigint; prior bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin' FOR SHARE) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_DENIED' USING ERRCODE='42501'; END IF;
 IF p_request IS NULL OR p_visit IS NULL OR p_crm IS NULL OR p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' OR coalesce(p_coverage_sha256,'') !~ '^[0-9a-f]{64}$' OR p_count IS NULL OR p_count NOT BETWEEN 1 AND 2000 OR p_action IS NULL OR p_action NOT IN ('claim','finish','recover') OR (p_action='claim' AND p_remote IS NOT NULL) OR (p_action<>'claim' AND (jsonb_typeof(p_remote) IS DISTINCT FROM 'object' OR octet_length(p_remote::text)>5000 OR coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$')) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_INPUT' USING ERRCODE='22023'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.requested_mode<>'manual' OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_MODE_HOLD'; END IF;
 SELECT * INTO STRICT e FROM petatoe_p0913.customer_match_reference WHERE singleton FOR SHARE;
 IF e.settings_revision<>s.revision OR e.coverage_sha256 IS DISTINCT FROM p_coverage_sha256 OR e.customer_count IS DISTINCT FROM p_count OR e.observed_at>clock_timestamp() OR e.expires_at<=clock_timestamp() OR (p_action='claim' AND e.expires_at<=clock_timestamp()+interval '2 minutes') THEN RAISE EXCEPTION 'CUSTOMER_REFERENCE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||p_crm::text,0)) THEN RAISE EXCEPTION 'CUSTOMER_BUSY'; END IF;
 PERFORM 1 FROM public.installation_requests WHERE id=p_request AND request_number=p_request_number AND customer_id=p_crm FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_REQUEST_HOLD'; END IF;
 PERFORM 1 FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request AND status='بانتظار التأكيد' AND confirmed_at IS NULL AND completed_at IS NOT NULL AND (completed_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date FOR SHARE;
 IF NOT FOUND OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request) THEN RAISE EXCEPTION 'CUSTOMER_VISIT_HOLD'; END IF;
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
  IF NOT petatoe_p0913.controlled_coverage_fresh() OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline t WHERE t.settings_revision=s.revision AND t.branch_id=1 AND t.staff_id=3 AND t.role_id=4 AND t.permissions @> '[1,3]'::jsonb AND t.observed_at<=clock_timestamp() AND t.observed_at>clock_timestamp()-interval '13 minutes') THEN RAISE EXCEPTION 'CUSTOMER_CREATE_PERMISSION_HOLD'; END IF;
  IF o.operation_id IS NOT NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_RECOVERY_ONLY'; END IF;
  INSERT INTO petatoe_p0913.customer_operation_approval(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,coverage_sha256,observed_at,expires_at,action_kind,expected_remote_id) VALUES(p_crm,p_request,p_visit,p_actor,s.revision,fp,e.coverage_sha256,e.observed_at,e.expires_at,'create',NULL) RETURNING * INTO a;
  z:=petatoe_p0913.customer_operation_step(a.approval_id,'reserve',e.coverage_sha256);
  IF z->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'CUSTOMER_RESERVE_HOLD'; END IF;
  z:=petatoe_p0913.customer_operation_step(a.approval_id,'claim',e.coverage_sha256);
  IF z->>'state' IS DISTINCT FROM 'create_unknown' OR z->>'replay' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'CUSTOMER_CLAIM_HOLD'; END IF;
  RETURN z||jsonb_build_object('postAllowed',true,'dispatchAllowed',false);
 END IF;
 SELECT * INTO STRICT a FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm AND request_id=p_request AND visit_id=p_visit AND actor_id=p_actor AND action_kind='create' AND settings_revision=s.revision AND identity_sha256=fp FOR UPDATE;
 IF o.state IS DISTINCT FROM 'create_unknown' OR o.action_kind IS DISTINCT FROM 'create' OR o.claimed_at IS NULL OR o.actor_id IS DISTINCT FROM p_actor OR o.request_id IS DISTINCT FROM p_request OR o.visit_id IS DISTINCT FROM p_visit THEN RAISE EXCEPTION 'CUSTOMER_CREATE_RECOVERY_HOLD'; END IF;
 IF p_action='finish' AND (a.coverage_sha256 IS DISTINCT FROM e.coverage_sha256 OR a.observed_at IS DISTINCT FROM e.observed_at OR a.expires_at IS DISTINCT FROM e.expires_at) THEN RAISE EXCEPTION 'CUSTOMER_REFERENCE_CHANGED'; END IF;
 IF p_action='recover' AND e.observed_at<o.claimed_at THEN RAISE EXCEPTION 'CUSTOMER_RECOVERY_REFERENCE_BEFORE_CLAIM'; END IF;
 IF p_remote->>'type' IS DISTINCT FROM '2' OR NOT (p_remote ? 'bn1' AND p_remote ? 'bn2') OR coalesce(p_remote->>'bn1','')<>'' OR coalesce(p_remote->>'bn2','')<>'' THEN RAISE EXCEPTION 'CUSTOMER_TYPE_READBACK_HOLD'; END IF;
 rid:=(p_remote->>'id')::bigint;
 z:=petatoe_p0913.customer_operation_step(a.approval_id,'verify',e.coverage_sha256,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'CUSTOMER_VERIFY_HOLD'; END IF;
 z:=petatoe_p0913.customer_operation_step(a.approval_id,'link',e.coverage_sha256,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'linked' THEN RAISE EXCEPTION 'CUSTOMER_LINK_HOLD'; END IF;
 RETURN z||jsonb_build_object('postAllowed',false,'dispatchAllowed',false);
END $f$;
REVOKE ALL ON FUNCTION public.daftra_p0925_customer_create_step(uuid,text,uuid,uuid,uuid,text,integer,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0925_customer_create_step(uuid,text,uuid,uuid,uuid,text,integer,text,jsonb) TO service_role;
