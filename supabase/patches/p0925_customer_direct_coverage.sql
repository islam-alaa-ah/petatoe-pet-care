-- Customer lifecycle only: current complete server-side Daftra reads replace the expired
-- administrator snapshot. No changes to invoice, payment or global activation gates.
-- Historical expires_at columns remain audit-compatible; direct paths do not use them as gates.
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
END $function$;
revoke all on function petatoe_p0913.customer_operation_step_direct(uuid,text,text,bigint,jsonb) from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.daftra_p0925_customer_match_commit(p_actor uuid, p_request_number text, p_request uuid, p_visit uuid, p_crm uuid, p_coverage_sha256 text, p_count integer, p_remote jsonb)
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
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0925_customer_create_step(p_actor uuid, p_request_number text, p_request uuid, p_visit uuid, p_crm uuid, p_coverage_sha256 text, p_count integer, p_action text, p_remote jsonb DEFAULT NULL::jsonb)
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
END $function$;
CREATE OR REPLACE FUNCTION public.p10_receipt_customer_create_step(p_actor uuid, p_receipt uuid, p_identity_hash text, p_contact_hash text, p_coverage_hash text, p_count integer, p_action text, p_remote jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a jsonb; b jsonb; crm uuid; ident jsonb; e petatoe_p0913.customer_match_reference%rowtype; s public.daftra_integration_settings%rowtype; o petatoe_p0913.customer_operation_ledger%rowtype; m public.p10_receipt_customer_create_operations%rowtype; anchor record; rid bigint; ph text; fp text;
begin
 if p_action not in ('claim','finish','recover') or p_action is null or coalesce(p_identity_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_contact_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_coverage_hash,'') !~ '^[0-9a-f]{64}$' or p_count is null or p_count not between 1 and 2000
 or (p_action='claim' and p_remote is not null) or (p_action<>'claim' and (jsonb_typeof(p_remote) is distinct from 'object' or octet_length(p_remote::text)>5000 or coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$')) then raise exception 'P10_CUSTOMER_CREATE_INPUT';end if;
 a:=public.p10_receipt_customer_create_scope(p_actor,p_receipt);crm:=(a->>'customerId')::uuid;
 if not pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||crm::text,0)) then raise exception 'P10_CUSTOMER_BUSY';end if;
 select * into strict s from public.daftra_integration_settings where singleton for share;
 if s.requested_mode<>'manual' or not petatoe_p0913.controlled_mode_active(s.revision) or exists(select 1 from petatoe_p0913.activation where enabled) then raise exception 'P10_CUSTOMER_CREATE_MODE_HOLD';end if;
 perform 1 from public.user_profiles where id=p_actor and is_active and role='super_admin' for share;if not found then raise exception 'P10_CUSTOMER_SCOPE_DENIED';end if;
 perform 1 from public.p10_contract_receipt_evidence where id=p_receipt and customer_id=crm for share;if not found then raise exception 'P10_CUSTOMER_RECEIPT_SCOPE_HOLD';end if;
 perform 1 from public.customers where id=crm and customer_type is null for share;if not found then raise exception 'P10_CUSTOMER_TYPE_REVIEW_HOLD';end if;
 lock table public.daftra_customer_links in share row exclusive mode;
 b:=public.p10_receipt_customer_create_scope(p_actor,p_receipt);
 if b->>'customerId' is distinct from crm::text or b->>'identityHash' is distinct from p_identity_hash or b->>'contactHash' is distinct from p_contact_hash or (b->>'revision')::bigint is distinct from s.revision then raise exception 'P10_CUSTOMER_IDENTITY_CHANGED';end if;
 ident:=petatoe_p0913.customer_operation_identity(crm);
 if p_action='claim' then
  if b->>'createState' is distinct from 'new' or b->>'linkedId' is not null then return jsonb_build_object('state','held','postAllowed',false);end if;
 -- Compatibility timestamps are audit metadata, not a prerequisite or expiry gate.
 e.settings_revision:=s.revision;e.coverage_sha256:=p_coverage_hash;e.customer_count:=p_count;e.observed_at:=clock_timestamp();e.expires_at:=e.observed_at+interval '15 minutes';
  select x.request_id,x.initial_visit_id into anchor from public.p10_contract_receipt_evidence r join public.p10_contract_sessions x on x.contract_id=r.contract_id join public.installation_requests q on q.id=x.request_id and q.customer_id=crm join public.installation_execution_visits v on v.id=x.initial_visit_id and v.installation_request_id=q.id where r.id=p_receipt order by x.ordinal limit 1;
  if not found then raise exception 'P10_CUSTOMER_SESSION_SCOPE_HOLD';end if;
  insert into petatoe_p0913.customer_operation_ledger(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,independent_coverage_sha256,observed_at,expires_at,action_kind)
  values(crm,anchor.request_id,anchor.initial_visit_id,p_actor,s.revision,p_identity_hash,e.coverage_sha256,e.observed_at,e.expires_at,'create') returning * into o;
  for ph in select distinct encode(sha256(convert_to(v,'UTF8')),'hex') from unnest(array[ident->>'primary',ident->>'secondary']) v where v is not null order by 1 loop
   insert into petatoe_p0913.customer_operation_phone_claims(phone_sha256,operation_id) values(ph,o.operation_id);
  end loop;
  insert into public.p10_receipt_customer_create_operations(operation_id,receipt_id,customer_id,contact_hash) values(o.operation_id,p_receipt,crm,p_contact_hash);
  update petatoe_p0913.customer_operation_ledger set state='create_unknown',claimed_at=clock_timestamp() where operation_id=o.operation_id returning * into o;
  return jsonb_build_object('state','create_unknown','operationId',o.operation_id,'postAllowed',true,'dispatchAllowed',false);
 end if;
 if b->>'createState' is distinct from 'create_unknown' or b->>'linkedId' is not null then return jsonb_build_object('state','held','postAllowed',false);end if;
 select * into strict m from public.p10_receipt_customer_create_operations where customer_id=crm and receipt_id=p_receipt and contact_hash=p_contact_hash for update;
 select * into strict o from petatoe_p0913.customer_operation_ledger where operation_id=m.operation_id and state='create_unknown' and settings_revision=s.revision and identity_sha256=p_identity_hash for update;
 -- Recovery never grants a second POST; direct live evidence is supplied by the server.
 if p_action='finish' and o.actor_id is distinct from p_actor then return jsonb_build_object('state','held','postAllowed',false);end if;
 rid:=(p_remote->>'id')::bigint;
 if p_remote->>'type' is distinct from '2' or not (p_remote ? 'bn1' and p_remote ? 'bn2') or coalesce(p_remote->>'bn1','')<>'' or coalesce(p_remote->>'bn2','')<>''
 or p_remote->>'branch_id' is distinct from '1' or p_remote->>'suspend' is distinct from '0' or lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g')) is distinct from ident->>'name'
 or not coalesce((ident->>'primary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)
 or (ident->>'secondary' is not null and not coalesce((ident->>'secondary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false))
 or exists(select 1 from public.daftra_customer_links where crm_id=crm or daftra_id=rid)
 or exists(select 1 from petatoe_p0913.customer_operation_ledger where operation_id<>o.operation_id and remote_id=rid) then raise exception 'P10_CUSTOMER_CREATE_IDENTITY_HOLD';end if;
 fp:=encode(sha256(convert_to(p_remote::text,'UTF8')),'hex');
 update petatoe_p0913.customer_operation_ledger set state='verified',remote_id=rid,remote_evidence_sha256=fp,verified_at=clock_timestamp() where operation_id=o.operation_id;
 insert into public.daftra_customer_links(crm_id,daftra_id,branch_id,linked_by,review_fingerprint) values(crm,rid,1,p_actor,fp);
 update petatoe_p0913.customer_operation_ledger set state='linked',linked_at=clock_timestamp() where operation_id=o.operation_id;
 return jsonb_build_object('state','linked','operationId',o.operation_id,'postAllowed',false,'dispatchAllowed',false);
end $function$;
