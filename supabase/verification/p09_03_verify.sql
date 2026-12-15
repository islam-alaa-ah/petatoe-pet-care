-- Read-only verification, one result set. Before any live diagnostic the ledger is empty.
WITH f AS (
 SELECT p.oid,p.proname,p.prosecdef,p.proconfig FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname IN ('daftra_p09_engine_guard','daftra_p09_engine_list','daftra_p09_sim_enqueue','daftra_p09_sim_process','daftra_p09_probe_reserve','daftra_p09_probe_finish')
), c AS (SELECT
 (SELECT count(*) FROM f) AS engine_functions,
 (SELECT count(*) FROM f WHERE prosecdef AND EXISTS(SELECT 1 FROM unnest(proconfig) AS x WHERE x IN ('search_path=','search_path=""'))) AS hardened_functions,
 (SELECT count(*) FROM f WHERE has_function_privilege('anon',oid,'EXECUTE')) AS anon_execute,
 (SELECT count(*) FROM f WHERE has_function_privilege('authenticated',oid,'EXECUTE')) AS auth_execute,
 (SELECT count(*) FROM f WHERE proname IN ('daftra_p09_engine_guard','daftra_p09_probe_finish') AND has_function_privilege('authenticated',oid,'EXECUTE')) AS internal_auth_violations,
 has_function_privilege('service_role','public.daftra_p09_probe_finish(uuid,text)','EXECUTE') AS server_finish,
 (SELECT relrowsecurity FROM pg_class WHERE oid='public.daftra_engine_operations'::regclass) AS rls,
 (has_table_privilege('anon','public.daftra_engine_operations','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_table_privilege('authenticated','public.daftra_engine_operations','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) AS direct_access,
 EXISTS(SELECT 1 FROM pg_index WHERE indexrelid=to_regclass('public.daftra_engine_sim_once') AND indisunique AND indisvalid) AS unique_guard,
 (SELECT count(*) FROM public.daftra_engine_operations) AS operations,
 (SELECT requested_mode FROM public.daftra_integration_settings WHERE singleton) AS requested_mode,
 (SELECT revision FROM public.daftra_integration_settings WHERE singleton) AS revision
) SELECT CASE WHEN engine_functions=6 AND hardened_functions=6 AND anon_execute=0 AND auth_execute=4 AND internal_auth_violations=0 AND server_finish AND rls AND NOT direct_access AND unique_guard AND operations=0 AND requested_mode='manual' THEN 'P09.03_DATABASE_PASS' ELSE 'HOLD' END AS status,* FROM c;
