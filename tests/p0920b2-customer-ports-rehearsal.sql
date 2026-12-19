BEGIN;
-- P09.20B2: owner-only transaction ports. No browser or service-role grant.
-- Approval is deliberately separate from transport; zero approvals on install.
CREATE TABLE petatoe_p0913.customer_operation_approval (
 approval_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 crm_id uuid NOT NULL UNIQUE, request_id uuid NOT NULL, visit_id uuid NOT NULL,
 actor_id uuid NOT NULL, settings_revision bigint NOT NULL CHECK(settings_revision>=0),
 identity_sha256 text NOT NULL CHECK(identity_sha256 ~ '^[a-f0-9]{64}$'),
 coverage_sha256 text NOT NULL CHECK(coverage_sha256 ~ '^[a-f0-9]{64}$'),
 observed_at timestamptz NOT NULL, expires_at timestamptz NOT NULL,
 action_kind text NOT NULL CHECK(action_kind IN ('create','match')),
 expected_remote_id bigint CHECK(expected_remote_id>0 AND expected_remote_id<=9007199254740991),
 CHECK((action_kind='create' AND expected_remote_id IS NULL) OR (action_kind='match' AND expected_remote_id IS NOT NULL)),
 CHECK(expires_at>observed_at AND expires_at<=observed_at+interval '15 minutes')
);
ALTER TABLE petatoe_p0913.customer_operation_approval ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.customer_operation_approval FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.customer_operation_phone(p text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $f$
DECLARE n text;
BEGIN
 IF p IS NULL OR btrim(p)='' THEN RETURN NULL; END IF;
 n:=regexp_replace(translate(btrim(p),'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789'),'[[:space:]()-]','','g');
 IF n ~ '^05[0-9]{8}$' THEN RETURN '966'||substr(n,2); END IF;
 IF n ~ '^9665[0-9]{8}$' THEN RETURN n; END IF;
 IF n ~ '^\+9665[0-9]{8}$' THEN RETURN substr(n,2); END IF;
 IF n ~ '^009665[0-9]{8}$' THEN RETURN substr(n,3); END IF;
 RETURN NULL;
END $f$;
CREATE FUNCTION petatoe_p0913.customer_operation_identity(p_crm uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path TO '' AS $f$
DECLARE c record; a text; b text; d text; n text;
BEGIN
 SELECT customer_name,phone,normalized_phone,secondary_phone INTO STRICT c FROM public.customers WHERE id=p_crm;
 a:=petatoe_p0913.customer_operation_phone(c.phone); b:=petatoe_p0913.customer_operation_phone(c.normalized_phone); d:=petatoe_p0913.customer_operation_phone(c.secondary_phone);
 n:=lower(regexp_replace(btrim(c.customer_name),'[[:space:]]+',' ','g'));
 IF n IS NULL OR n='' OR coalesce(a,b) IS NULL OR (a IS NOT NULL AND b IS NOT NULL AND a<>b)
 OR (nullif(btrim(c.phone),'') IS NOT NULL AND a IS NULL) OR (nullif(btrim(c.normalized_phone),'') IS NOT NULL AND b IS NULL)
 OR (nullif(btrim(c.secondary_phone),'') IS NOT NULL AND d IS NULL) THEN RAISE EXCEPTION 'CUSTOMER_IDENTITY_HOLD'; END IF;
 RETURN jsonb_build_object('crmId',p_crm,'name',n,'primary',coalesce(a,b),'secondary',CASE WHEN d IS DISTINCT FROM coalesce(a,b) THEN d ELSE NULL END);
END $f$;
CREATE FUNCTION petatoe_p0913.customer_operation_step(p_approval uuid,p_action text,p_fresh_coverage text DEFAULT NULL,p_remote_id bigint DEFAULT NULL,p_remote jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO '' AS $f$
DECLARE a petatoe_p0913.customer_operation_approval%ROWTYPE; o petatoe_p0913.customer_operation_ledger%ROWTYPE;
 s public.daftra_integration_settings%ROWTYPE; ident jsonb; identity_hash text; remote_hash text; phone_hash text; rn text; rp text; rs text; existing bigint;
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('reserve','claim','verify','link') THEN RAISE EXCEPTION 'CUSTOMER_ACTION_HOLD'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.requested_mode IS DISTINCT FROM 'live' OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled FOR SHARE) THEN RAISE EXCEPTION 'CUSTOMER_LIVE_HOLD'; END IF;
 SELECT * INTO STRICT a FROM petatoe_p0913.customer_operation_approval WHERE approval_id=p_approval FOR UPDATE;
 IF a.settings_revision<>s.revision OR a.observed_at>clock_timestamp() OR a.expires_at<=clock_timestamp() OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=a.actor_id AND is_active AND role='super_admin' FOR SHARE) THEN RAISE EXCEPTION 'CUSTOMER_APPROVAL_HOLD'; END IF;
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
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.customer_operation_phone(text),petatoe_p0913.customer_operation_identity(uuid),petatoe_p0913.customer_operation_step(uuid,text,text,bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON FUNCTION petatoe_p0913.customer_operation_step(uuid,text,text,bigint,jsonb) IS 'Private owner-only transaction contract. Approval and fresh complete independent remote evidence must be established by trusted server before use; never expose raw step or accept browser evidence. No transport; manual mode blocks every action. Recovery after evidence expiry requires separately reviewed scope renewal.';

DO $t$ BEGIN
 IF petatoe_p0913.customer_operation_phone('٠٥٠١٢٣٤٥٦٧') IS DISTINCT FROM '966501234567' OR petatoe_p0913.customer_operation_phone('+966 50 123 4567') IS DISTINCT FROM '966501234567' OR petatoe_p0913.customer_operation_phone('00966501234567') IS DISTINCT FROM '966501234567' OR petatoe_p0913.customer_operation_phone('501234567') IS NOT NULL THEN RAISE EXCEPTION 'PHONE_TEST_FAILED'; END IF;
 BEGIN PERFORM petatoe_p0913.customer_operation_step(gen_random_uuid(),'reserve'); RAISE EXCEPTION 'UNEXPECTED_ALLOW'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'CUSTOMER_LIVE_HOLD' THEN RAISE; END IF; END;
 BEGIN PERFORM petatoe_p0913.customer_operation_step(gen_random_uuid(),'claim'); RAISE EXCEPTION 'UNEXPECTED_ALLOW'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'CUSTOMER_LIVE_HOLD' THEN RAISE; END IF; END;
 BEGIN PERFORM petatoe_p0913.customer_operation_step(gen_random_uuid(),'verify'); RAISE EXCEPTION 'UNEXPECTED_ALLOW'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'CUSTOMER_LIVE_HOLD' THEN RAISE; END IF; END;
 BEGIN PERFORM petatoe_p0913.customer_operation_step(gen_random_uuid(),'link'); RAISE EXCEPTION 'UNEXPECTED_ALLOW'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'CUSTOMER_LIVE_HOLD' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) r WHERE has_function_privilege(r,'petatoe_p0913.customer_operation_step(uuid,text,text,bigint,jsonb)','EXECUTE') OR has_table_privilege(r,'petatoe_p0913.customer_operation_approval','SELECT')) THEN RAISE EXCEPTION 'PERMISSION_TEST_FAILED'; END IF;
END $t$;
ROLLBACK;