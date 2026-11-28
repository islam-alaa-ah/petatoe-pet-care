-- PETATOE | APPT-TIMEOUT-FIX-01
-- Run the WHOLE file in Supabase SQL Editor as postgres.
-- This patch changes one existing function body and five SELECT policies only.
-- It preserves existing screen/data scopes, grants, owner, RLS flags and write policies.
-- It intentionally leaves the separately tracked legacy service correlation unchanged.
-- Guarded against definition drift. Stop and share any STOP/error message.
-- A recoverable backup must exist before APPLY. This is one atomic transaction.
BEGIN;
SET LOCAL search_path=pg_catalog,public;
SET LOCAL statement_timeout='15s';
SET LOCAL lock_timeout='1s';
DO $patch$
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
  SELECT jsonb_build_object(
  'functions', (SELECT jsonb_agg(CASE WHEN p.oid='public.get_installation_schedule_global()'::regprocedure
    THEN to_jsonb(p)-'prosrc' ELSE to_jsonb(p) END ORDER BY p.oid)
    FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public'),
  'policies', (SELECT jsonb_agg(CASE WHEN (p.polrelid,p.polname) IN (('public.customers'::regclass,'customers canonical identity select'),('public.installation_requests'::regclass,'installation requests scoped select'),('public.installation_request_services'::regclass,'installation request services scoped select'),('public.installation_execution_visits'::regclass,'installation visits scoped read'),('public.installation_request_collection'::regclass,'appointment collection view'))
    THEN to_jsonb(p)-'polqual' ELSE to_jsonb(p) END ORDER BY p.oid)
    FROM pg_catalog.pg_policy p JOIN pg_catalog.pg_class cl ON cl.oid=p.polrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=cl.relnamespace WHERE n.nspname='public'),
  'relations', (SELECT jsonb_agg(jsonb_build_object('oid',cl.oid,'name',cl.relname,'kind',cl.relkind,
    'owner',cl.relowner,'acl',cl.relacl,'options',cl.reloptions,'rls',cl.relrowsecurity,'forced',cl.relforcerowsecurity) ORDER BY cl.oid)
    FROM pg_catalog.pg_class cl JOIN pg_catalog.pg_namespace n ON n.oid=cl.relnamespace WHERE n.nspname='public'),
  'columns', (SELECT jsonb_agg(to_jsonb(a) ORDER BY a.attrelid,a.attnum)
    FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class cl ON cl.oid=a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=cl.relnamespace WHERE n.nspname='public' AND a.attnum>0),
  'indexes', (SELECT jsonb_agg(to_jsonb(i) ORDER BY i.indexrelid)
    FROM pg_catalog.pg_index i JOIN pg_catalog.pg_class cl ON cl.oid=i.indrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=cl.relnamespace WHERE n.nspname='public'),
  'triggers', (SELECT jsonb_agg(to_jsonb(t) ORDER BY t.oid)
    FROM pg_catalog.pg_trigger t JOIN pg_catalog.pg_class cl ON cl.oid=t.tgrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=cl.relnamespace WHERE n.nspname='public'),
  'role_settings', (SELECT jsonb_agg(to_jsonb(s) ORDER BY s.setdatabase,s.setrole) FROM pg_catalog.pg_db_role_setting s),
  'roles', (SELECT jsonb_agg(jsonb_build_object('oid',r.oid,'name',r.rolname,'super',r.rolsuper,
    'inherit',r.rolinherit,'bypass',r.rolbypassrls,'config',r.rolconfig) ORDER BY r.oid) FROM pg_catalog.pg_roles r)
) INTO v_before;
  IF v_state='PRE' THEN
    EXECUTE convert_from(decode('435245415445204f52205245504c4143452046554e4354494f4e207075626c69632e6765745f696e7374616c6c6174696f6e5f7363686564756c655f676c6f62616c28290a2052455455524e53206a736f6e620a204c414e475541474520706c706773716c0a20535441424c4520534543555249545920444546494e45520a20534554207365617263685f7061746820544f20277075626c6963272c202761757468270a4153202466756e6374696f6e240a6465636c6172650a2020765f726573756c74206a736f6e623b0a2020765f756e726573747269637465645f73636f706520626f6f6c65616e3b0a626567696e0a2020696620617574682e7569642829206973206e756c6c207468656e0a20202020726169736520657863657074696f6e202741757468656e7469636174696f6e20726571756972656427207573696e6720657272636f64653d273432353031273b0a2020656e642069663b0a0a20206966206e6f74207075626c69632e6861735f73637265656e5f7065726d697373696f6e2827696e7374616c6c6174696f6e5363686564756c65272c27766965772729207468656e0a20202020726169736520657863657074696f6e20274d697373696e6720696e7374616c6c6174696f6e207363686564756c652076696577207065726d697373696f6e27207573696e6720657272636f64653d273432353031273b0a2020656e642069663b0a0a20202d2d2045786163746c792074686520756e6976657273616c2d74727565206272616e63686573206f66207468652063617074757265642073636f70652068656c7065722e0a20202d2d205669657765722f6f776e2f73656c65637465642f756e6b6e6f776e206361736573206b65657020746865206f726967696e616c207065722d726571756573742068656c7065722e0a2020765f756e726573747269637465645f73636f7065203a3d0a202020207075626c69632e63757272656e745f757365725f726f6c6528293d2773757065725f61646d696e270a202020206f7220287075626c69632e63757272656e745f757365725f726f6c6528293c3e27766965776572270a2020202020202020616e64207075626c69632e63757272656e745f696e7374616c6c6174696f6e5f646174615f6163636573735f6d6f646528293d27616c6c27293b0a0a2020776974682073636f7065645f7265717565737473206173206d6174657269616c697a656420280a2020202073656c65637420722e69642c20722e726571756573745f6e756d6265722c20722e637573746f6d65725f6f726465725f6e756d6265722c20722e637573746f6d65725f69642c0a202020202020722e726570726573656e7461746976655f69642c20722e7363686564756c65645f646174652c20722e7363686564756c65645f74696d652c20722e74696d655f736c6f742c0a202020202020722e7374617475732c20722e7072696f726974792c20722e746563686e696369616e5f69642c20722e61737369676e65645f746563686e696369616e5f6e616d652c0a202020202020722e696e7374616c6c6174696f6e5f7465616d5f69642c20722e696e7374616c6c6174696f6e5f616464726573732c0a202020202020722e746f74616c5f73657276696365735f636f756e742c20722e746f74616c5f73657276696365735f616d6f756e742c20722e61737369676e6d656e745f6e6f7465732c0a20202020202063617365207768656e20765f756e726573747269637465645f73636f7065207468656e207472756520656c73650a20202020202020207075626c69632e63616e5f6163636573735f696e7374616c6c6174696f6e5f726571756573745f73636f706528722e726570726573656e7461746976655f69642c722e696e7374616c6c6174696f6e5f7465616d5f6964290a202020202020656e642061732063616e5f6f7065726174650a2020202066726f6d207075626c69632e696e7374616c6c6174696f6e5f726571756573747320720a20202020776865726520636f616c6573636528722e7374617475732c272729206e6f7420696e202827d985d984d8bad98a272c27d985d984d8bad8a7d8a927290a2020292c206974656d73206173206d6174657269616c697a656420280a2020202073656c656374206a736f6e625f6275696c645f6f626a656374280a202020202020276964272c722e69642c0a20202020202027726571756573745f6e756d626572272c722e726571756573745f6e756d6265722c0a20202020202027637573746f6d65725f6f726465725f6e756d626572272c636f616c6573636528722e637573746f6d65725f6f726465725f6e756d6265722c2727292c0a20202020202027637573746f6d65725f6e616d65272c63617365207768656e20722e63616e5f6f706572617465207468656e20636f616c6573636528632e637573746f6d65725f6e616d652c27272920656c736520272720656e642c0a20202020202027637573746f6d65725f70686f6e65272c63617365207768656e20722e63616e5f6f706572617465207468656e20636f616c6573636528632e70686f6e652c27272920656c736520272720656e642c0a20202020202027637573746f6d65725f6d61736b6564272c6e6f7420722e63616e5f6f7065726174652c0a20202020202027726570726573656e7461746976655f6964272c722e726570726573656e7461746976655f69642c0a20202020202027726570726573656e7461746976655f6e616d65272c636f616c65736365287265702e66756c6c5f6e616d652c2727292c0a202020202020277363686564756c65645f64617465272c722e7363686564756c65645f646174652c0a202020202020277363686564756c65645f74696d65272c722e7363686564756c65645f74696d652c0a2020202020202774696d655f736c6f74272c636f616c6573636528722e74696d655f736c6f742c2727292c0a20202020202027737461747573272c636f616c6573636528722e7374617475732c27d8a8d8a7d986d8aad8b8d8a7d8b120d8a7d984d985d8b1d8a7d8acd8b9d8a927292c0a202020202020277072696f72697479272c636f616c6573636528722e7072696f726974792c27d8b9d8a7d8afd98ad8a927292c0a20202020202027746563686e696369616e5f6964272c722e746563686e696369616e5f69642c0a20202020202027746563686e696369616e5f6e616d65272c636f616c6573636528722e61737369676e65645f746563686e696369616e5f6e616d652c746563682e66756c6c5f6e616d652c2727292c0a20202020202027746563686e696369616e5f737461747573272c636f616c6573636528746563682e7374617475732c2727292c0a202020202020277465616d5f6964272c722e696e7374616c6c6174696f6e5f7465616d5f69642c0a202020202020277465616d5f6e616d65272c636f616c65736365287465616d2e6e616d652c2727292c0a20202020202027696e7374616c6c6174696f6e5f61646472657373272c636f616c6573636528722e696e7374616c6c6174696f6e5f616464726573732c2727292c0a20202020202027746f74616c5f73657276696365735f636f756e74272c636f616c6573636528722e746f74616c5f73657276696365735f636f756e742c30292c0a20202020202027746f74616c5f73657276696365735f616d6f756e74272c636f616c6573636528722e746f74616c5f73657276696365735f616d6f756e742c30292c0a2020202020202761737369676e6d656e745f6e6f746573272c636f616c6573636528722e61737369676e6d656e745f6e6f7465732c2727292c0a2020202020202763616e5f6f706572617465272c722e63616e5f6f7065726174652c0a202020202020277365727669636573272c636f616c6573636528732e73657276696365732c275b5d273a3a6a736f6e62290a2020202029206974656d0a2020202066726f6d2073636f7065645f726571756573747320720a202020206c656674206a6f696e207075626c69632e637573746f6d6572732063206f6e20632e69643d722e637573746f6d65725f69640a202020206c656674206a6f696e207075626c69632e73616c65735f726570726573656e7461746976657320726570206f6e207265702e69643d722e726570726573656e7461746976655f69640a202020206c656674206a6f696e207075626c69632e696e7374616c6c6174696f6e5f746563686e696369616e732074656368206f6e20746563682e69643d722e746563686e696369616e5f69640a202020206c656674206a6f696e207075626c69632e696e7374616c6c6174696f6e5f7465616d73207465616d206f6e207465616d2e69643d722e696e7374616c6c6174696f6e5f7465616d5f69640a202020206c656674206a6f696e206c61746572616c20280a20202020202073656c656374206a736f6e625f616767286a736f6e625f6275696c645f6f626a656374280a2020202020202020276964272c72732e69642c0a2020202020202020276e616d65272c636f616c657363652873742e6e616d652c27d8aed8afd985d8a927292c0a2020202020202020277175616e74697479272c636f616c657363652872732e7175616e746974792c30292c0a202020202020202027756e69745f7072696365272c636f616c657363652872732e756e69745f70726963652c30292c0a2020202020202020276c696e655f746f74616c272c636f616c657363652872732e6c696e655f746f74616c2c30290a20202020202029206f726465722062792072732e6964292073657276696365730a20202020202066726f6d207075626c69632e696e7374616c6c6174696f6e5f726571756573745f73657276696365732072730a2020202020206c656674206a6f696e207075626c69632e696e7374616c6c6174696f6e5f736572766963655f7479706573207374206f6e2073742e69643d72732e736572766963655f747970655f69640a20202020202077686572652072732e696e7374616c6c6174696f6e5f726571756573745f69643d722e69640a20202020292073206f6e20747275650a2020290a202073656c65637420636f616c65736365286a736f6e625f616767286974656d206f726465722062790a202020206974656d2d3e3e277363686564756c65645f6461746527206e756c6c73206c6173742c0a202020206974656d2d3e3e277363686564756c65645f74696d6527206e756c6c73206c6173742c0a202020206974656d2d3e3e27726571756573745f6e756d626572270a2020292c275b5d273a3a6a736f6e622920696e746f20765f726573756c742066726f6d206974656d733b0a0a202072657475726e20765f726573756c743b0a656e643b0a2466756e6374696f6e240a','hex'),'UTF8');
    EXECUTE 'ALTER POLICY "customers canonical identity select" ON public.customers USING ((SELECT public.can_read_customer_identity()))';
    EXECUTE 'ALTER POLICY "installation requests scoped select" ON public.installation_requests USING ((((SELECT public.has_screen_permission(''installationRequests''::text, ''view''::text)) OR (SELECT public.has_screen_permission(''installationSchedule''::text, ''view''::text)) OR (SELECT public.has_screen_permission(''installationExecution''::text, ''view''::text)) OR (SELECT public.has_screen_permission(''installationCompletion''::text, ''view''::text)) OR (SELECT public.has_screen_permission(''installationExceptions''::text, ''view''::text)) OR (SELECT public.has_screen_permission(''installationReports''::text, ''view''::text)) OR (SELECT public.has_screen_permission(''installationsOverview''::text, ''view''::text))) AND (CASE WHEN (SELECT auth.uid() IS NOT NULL AND (
      public.current_user_role()=''super_admin''::public.app_role
      OR (public.current_user_role()<>''viewer''::public.app_role
          AND public.current_installation_data_access_mode()=''all''::text)
    )) THEN true ELSE public.can_access_installation_request_scope(representative_id, installation_team_id) END) AND can_access_installation_assignment(installation_team_id, assigned_technician_name)))';
    EXECUTE 'ALTER POLICY "installation request services scoped select" ON public.installation_request_services USING (((EXISTS ( SELECT 1
   FROM installation_requests r
  WHERE ((r.id = installation_request_services.installation_request_id) AND (CASE WHEN (SELECT auth.uid() IS NOT NULL AND (
      public.current_user_role()=''super_admin''::public.app_role
      OR (public.current_user_role()<>''viewer''::public.app_role
          AND public.current_installation_data_access_mode()=''all''::text)
    )) THEN true ELSE public.can_access_installation_request_scope(r.representative_id, r.installation_team_id) END)))) OR ((SELECT public.has_screen_permission(''installationExecution''::text, ''view''::text)) AND (EXISTS ( SELECT 1
   FROM installation_execution_visits v
  WHERE ((v.installation_request_id = v.installation_request_id) AND can_access_installation_team(v.installation_team_id)))))))';
    EXECUTE 'ALTER POLICY "installation visits scoped read" ON public.installation_execution_visits USING (((EXISTS ( SELECT 1
   FROM installation_requests r
  WHERE ((r.id = installation_execution_visits.installation_request_id) AND (CASE WHEN (SELECT auth.uid() IS NOT NULL AND (
      public.current_user_role()=''super_admin''::public.app_role
      OR (public.current_user_role()<>''viewer''::public.app_role
          AND public.current_installation_data_access_mode()=''all''::text)
    )) THEN true ELSE public.can_access_installation_request_scope(r.representative_id, r.installation_team_id) END) AND can_access_installation_assignment(r.installation_team_id, installation_execution_visits.technician_name)))) AND ((SELECT public.has_screen_permission(''installationExecution''::text, ''view''::text)) OR (SELECT public.has_screen_permission(''installationSchedule''::text, ''view''::text)) OR (SELECT public.has_screen_permission(''installationCompletion''::text, ''view''::text)))))';
    EXECUTE 'ALTER POLICY "appointment collection view" ON public.installation_request_collection USING ((EXISTS ( SELECT 1
   FROM installation_requests r
  WHERE ((r.id = installation_request_collection.installation_request_id) AND (CASE WHEN (SELECT auth.uid() IS NOT NULL AND (
      public.current_user_role()=''super_admin''::public.app_role
      OR (public.current_user_role()<>''viewer''::public.app_role
          AND public.current_installation_data_access_mode()=''all''::text)
    )) THEN true ELSE public.can_access_installation_request_scope(r.representative_id, r.installation_team_id) END)))))';
  END IF;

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
  IF v_state<>'POST' THEN RAISE EXCEPTION 'STOP: APPLY did not reach complete POST state'; END IF;
  SELECT jsonb_build_object(
  'functions', (SELECT jsonb_agg(CASE WHEN p.oid='public.get_installation_schedule_global()'::regprocedure
    THEN to_jsonb(p)-'prosrc' ELSE to_jsonb(p) END ORDER BY p.oid)
    FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public'),
  'policies', (SELECT jsonb_agg(CASE WHEN (p.polrelid,p.polname) IN (('public.customers'::regclass,'customers canonical identity select'),('public.installation_requests'::regclass,'installation requests scoped select'),('public.installation_request_services'::regclass,'installation request services scoped select'),('public.installation_execution_visits'::regclass,'installation visits scoped read'),('public.installation_request_collection'::regclass,'appointment collection view'))
    THEN to_jsonb(p)-'polqual' ELSE to_jsonb(p) END ORDER BY p.oid)
    FROM pg_catalog.pg_policy p JOIN pg_catalog.pg_class cl ON cl.oid=p.polrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=cl.relnamespace WHERE n.nspname='public'),
  'relations', (SELECT jsonb_agg(jsonb_build_object('oid',cl.oid,'name',cl.relname,'kind',cl.relkind,
    'owner',cl.relowner,'acl',cl.relacl,'options',cl.reloptions,'rls',cl.relrowsecurity,'forced',cl.relforcerowsecurity) ORDER BY cl.oid)
    FROM pg_catalog.pg_class cl JOIN pg_catalog.pg_namespace n ON n.oid=cl.relnamespace WHERE n.nspname='public'),
  'columns', (SELECT jsonb_agg(to_jsonb(a) ORDER BY a.attrelid,a.attnum)
    FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class cl ON cl.oid=a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=cl.relnamespace WHERE n.nspname='public' AND a.attnum>0),
  'indexes', (SELECT jsonb_agg(to_jsonb(i) ORDER BY i.indexrelid)
    FROM pg_catalog.pg_index i JOIN pg_catalog.pg_class cl ON cl.oid=i.indrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=cl.relnamespace WHERE n.nspname='public'),
  'triggers', (SELECT jsonb_agg(to_jsonb(t) ORDER BY t.oid)
    FROM pg_catalog.pg_trigger t JOIN pg_catalog.pg_class cl ON cl.oid=t.tgrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=cl.relnamespace WHERE n.nspname='public'),
  'role_settings', (SELECT jsonb_agg(to_jsonb(s) ORDER BY s.setdatabase,s.setrole) FROM pg_catalog.pg_db_role_setting s),
  'roles', (SELECT jsonb_agg(jsonb_build_object('oid',r.oid,'name',r.rolname,'super',r.rolsuper,
    'inherit',r.rolinherit,'bypass',r.rolbypassrls,'config',r.rolconfig) ORDER BY r.oid) FROM pg_catalog.pg_roles r)
) INTO v_after;
  IF v_before IS DISTINCT FROM v_after THEN
    RAISE EXCEPTION 'STOP: unrelated function metadata, policies, grants, schema or role settings changed; transaction aborted';
  END IF;
  v_result:=jsonb_build_object(
    'phase','APPT-TIMEOUT-FIX-01','operation','APPLY','checked_at',clock_timestamp(),
    'status','APPLY_COMPLETED_OR_ALREADY_PRESENT_RUN_VERIFY','state',v_state,'target_function','public.get_installation_schedule_global()',
    'target_read_policies',5,'authenticated_execute',has_function_privilege('authenticated','public.get_installation_schedule_global()','EXECUTE'),
    'anonymous_execute',has_function_privilege('anon','public.get_installation_schedule_global()','EXECUTE'),
    'application_dml_in_patch',false,'legacy_service_correlation_changed',false,
    'live_screen_and_performance_checks_required',true);
  PERFORM set_config('petatoe_timeout_fix.result',v_result::text,true);
  v_result:=v_result||jsonb_build_object('untargeted_metadata_and_all_grants_preserved',true,'metadata_hash',md5(v_after::text));
  PERFORM set_config('petatoe_timeout_fix.result',v_result::text,true);
END
$patch$;
SELECT current_setting('petatoe_timeout_fix.result')::jsonb AS appointment_timeout_fix_result;
COMMIT;
