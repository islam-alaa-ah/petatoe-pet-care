-- PETATOE | APPT-TIMEOUT-FIX-01
-- Run the WHOLE file in Supabase SQL Editor as postgres.
-- This patch changes one existing function body and five SELECT policies only.
-- It preserves existing screen/data scopes, grants, owner, RLS flags and write policies.
-- It intentionally leaves the separately tracked legacy service correlation unchanged.
-- Guarded against definition drift. Stop and share any STOP/error message.
BEGIN TRANSACTION READ ONLY;
SET LOCAL search_path=pg_catalog,public;
SET LOCAL statement_timeout='15s';
SET LOCAL lock_timeout='1s';
DO $check$
DECLARE
  e record;
  v_policy record;
  v_oid oid;
  v_hash text;
  v_state text;
  v_before jsonb;
  v_after jsonb;
  v_result jsonb;
BEGIN

  IF current_user<>'postgres' THEN RAISE EXCEPTION 'STOP: run this whole file as postgres'; END IF;
  IF current_setting('server_version_num')::integer<120000 THEN
    RAISE EXCEPTION 'STOP: PostgreSQL 12 or newer is required'; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated' AND NOT rolsuper AND NOT rolbypassrls) THEN
    RAISE EXCEPTION 'STOP: authenticated role is absent or bypasses RLS'; END IF;
  IF NOT has_schema_privilege('authenticated','public','USAGE')
    OR NOT has_schema_privilege('authenticated','auth','USAGE')
    OR NOT has_type_privilege('authenticated','public.app_role','USAGE')
    OR NOT has_function_privilege('authenticated','auth.uid()','EXECUTE')
    OR NOT has_function_privilege('authenticated','public.current_user_role()','EXECUTE')
    OR NOT has_function_privilege('authenticated','public.current_installation_data_access_mode()','EXECUTE') THEN
    RAISE EXCEPTION 'STOP: authenticated lacks an existing read dependency; no grants are changed by this patch'; END IF;
  SELECT md5(pg_get_functiondef('public.get_installation_schedule_global()'::regprocedure)) INTO v_hash;
  v_state:=CASE v_hash WHEN '5c2c3cd264e08b90c81d260c399a665f' THEN 'PRE' WHEN '6a745939dad8f39cfac2521531d34ffa' THEN 'POST' ELSE NULL END;
  IF v_state IS NULL THEN RAISE EXCEPTION 'STOP: schedule function differs from captured baseline and this patch'; END IF;
  IF (SELECT pg_get_userbyid(proowner) FROM pg_catalog.pg_proc WHERE oid='public.get_installation_schedule_global()'::regprocedure)<>'postgres'
    OR NOT has_function_privilege('authenticated','public.get_installation_schedule_global()','EXECUTE') THEN
    RAISE EXCEPTION 'STOP: schedule function owner/execute permission differs from expected context'; END IF;
  FOR e IN SELECT * FROM (VALUES
    ('public.can_access_installation_assignment(uuid,text)','348183055d76c5f0ebf8492c62426458'),
    ('public.can_access_installation_representative(uuid)','e7538b4ab46b239256e3d3034cc51329'),
    ('public.can_access_installation_request_scope(uuid,uuid)','309fe26177e9d492d4c013285f394dc2'),
    ('public.can_access_installation_team(uuid)','fcf1ffe2bf76ff2112eca6d71b22d06e'),
    ('public.can_access_unassigned_appointment()','f62dd1555467e04afbcb8bc6daff735e'),
    ('public.current_installation_data_access_mode()','9fdbe9c2fdaaf67571e93f3cdc9ee782'),
    ('public.current_user_role()','fa3f54e0a330af55bcab5a8996bcfa06'),
    ('public.has_screen_permission(text,text)','eeb5e91d7b2dac48cbb67c45243fbd2b'),
    ('public.normalize_installation_technician_name(text)','96ab587cd20517797aca42254afba3c7'),
    ('public.can_access_representative(uuid)','dfe2e10ea4643534c664c97168ebaa3f'),
    ('public.can_read_customer_identity()','825b992c7c322380b9dfc2aca2c88fc0'),
    ('public.is_management_user()','e914f98cca9dcd9735256f61bbc8e2fb')
  ) x(identity,expected_md5) LOOP
    v_oid:=to_regprocedure(e.identity);
    IF v_oid IS NULL OR md5(pg_get_functiondef(v_oid))<>e.expected_md5 THEN
      RAISE EXCEPTION 'STOP: prerequisite function changed: %',e.identity;
    END IF;
  END LOOP;
  FOR e IN SELECT * FROM (VALUES
    ('public.customers','customers canonical identity select','15a744f7f4603ca7ad847541a1055ae8','90a81c6f7cdc70faecdf6854f65b0f4c'),
    ('public.installation_requests','installation requests scoped select','c9f4f93ace3dbf99d542083c6197ff4f','61f9993ea759d17190d1215b2b8b4d45'),
    ('public.installation_request_services','installation request services scoped select','da16841743ad0de7959f876b6000bb57','6aa58b935c9f081714c6f57ad6783912'),
    ('public.installation_execution_visits','installation visits scoped read','024a3829602e73dabc6017260d176f13','96d300810c87c9b817d2003b03e19264'),
    ('public.installation_request_collection','appointment collection view','9191fa5750f0aa250cfa36e37eb6e180','b098bfdf9ac372827f842a432ee0bdbc')
  ) x(relation_name,policy_name,pre_md5,post_md5) LOOP
    SELECT p.*,cl.relrowsecurity INTO v_policy FROM pg_catalog.pg_policy p
    JOIN pg_catalog.pg_class cl ON cl.oid=p.polrelid
    WHERE p.polrelid=to_regclass(e.relation_name) AND p.polname=e.policy_name;
    IF NOT FOUND THEN RAISE EXCEPTION 'STOP: expected policy is missing: % / %',e.relation_name,e.policy_name; END IF;
    IF v_policy.polcmd<>'r' OR NOT v_policy.polpermissive OR v_policy.polwithcheck IS NOT NULL
      OR v_policy.polroles<>ARRAY[to_regrole('authenticated')::oid] OR NOT v_policy.relrowsecurity THEN
      RAISE EXCEPTION 'STOP: policy roles/command/RLS configuration changed: %',e.policy_name;
    END IF;
    v_hash:=md5(pg_get_expr(v_policy.polqual,v_policy.polrelid));
    IF v_hash IS DISTINCT FROM (CASE v_state WHEN 'PRE' THEN e.pre_md5 ELSE e.post_md5 END) THEN
      RAISE EXCEPTION 'STOP: mixed state or modified policy: % / %',e.relation_name,e.policy_name;
    END IF;
  END LOOP;
  IF v_state<>'POST' THEN RAISE EXCEPTION 'STOP: expected POST state for VERIFY'; END IF;
  v_result:=jsonb_build_object(
    'phase','APPT-TIMEOUT-FIX-01','operation','VERIFY','checked_at',clock_timestamp(),
    'status','POST_METADATA_PASS_LIVE_AND_PERFORMANCE_PENDING','state',v_state,'target_function','public.get_installation_schedule_global()',
    'target_read_policies',5,'authenticated_execute',has_function_privilege('authenticated','public.get_installation_schedule_global()','EXECUTE'),
    'anonymous_execute',has_function_privilege('anon','public.get_installation_schedule_global()','EXECUTE'),
    'application_dml_in_patch',false,'legacy_service_correlation_changed',false,
    'live_screen_and_performance_checks_required',true);
  PERFORM set_config('petatoe_timeout_fix.result',v_result::text,true);
END
$check$;
SELECT current_setting('petatoe_timeout_fix.result')::jsonb AS appointment_timeout_fix_result;
ROLLBACK;
