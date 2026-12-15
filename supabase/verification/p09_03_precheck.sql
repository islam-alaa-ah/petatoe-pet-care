-- Read only; P09.02 must be installed. Expected status: READY.
WITH checks AS (
 SELECT
  to_regclass('public.daftra_integration_settings') IS NOT NULL AS foundation_exists,
  to_regprocedure('public.has_screen_permission(text,text)') IS NOT NULL AS permission_helper_exists,
  (SELECT count(*) FROM public.app_screens WHERE screen_key='daftraCenter' AND is_active)=1 AS center_ready,
  (SELECT count(*) FROM public.daftra_integration_settings WHERE singleton AND requested_mode='manual')=1 AS manual_ready,
  to_regclass('public.daftra_engine_operations') IS NULL AS table_clear,
  (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('daftra_p09_engine_guard','daftra_p09_engine_list','daftra_p09_sim_enqueue','daftra_p09_sim_process','daftra_p09_probe_reserve','daftra_p09_probe_finish'))=0 AS rpc_clear
) SELECT CASE WHEN foundation_exists AND permission_helper_exists AND center_ready AND manual_ready AND table_clear AND rpc_clear THEN 'P09.03_PRECHECK_READY' ELSE 'HOLD' END AS status,* FROM checks;
