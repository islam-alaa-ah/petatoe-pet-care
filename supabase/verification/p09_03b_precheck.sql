-- Read only. Run once before migration; all checks must be true.
with c as (select
 to_regclass('public.daftra_integration_settings') is not null and to_regclass('public.daftra_engine_operations') is not null as engine_exists,
 to_regprocedure('public.daftra_p09_engine_guard(boolean)') is not null as guard_exists,
 exists(select 1 from public.app_screens where screen_key='daftraCenter' and is_active) as center_ready,
 exists(select 1 from public.daftra_integration_settings where singleton and requested_mode='manual' and revision=4) as manual_ready,
 exists(select 1 from public.daftra_engine_operations where kind='probe' and state='completed' and result_code='ok') as connection_verified,
 exists(select 1 from public.daftra_engine_operations where kind='simulation' and state='completed' and result_code='simulated') as simulation_verified,
 not exists(select 1 from public.daftra_engine_operations where state in ('queued','running','failed','unknown')) as old_engine_clear,
 to_regclass('public.daftra_read_cursor') is null and to_regclass('public.daftra_read_documents') is null and to_regclass('public.daftra_read_runs') is null as tables_clear,
 not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('daftra_p09_read_authorize','daftra_p09_read_status','daftra_p09_read_reserve','daftra_p09_read_finish')) as functions_clear
) select case when engine_exists and guard_exists and center_ready and manual_ready and connection_verified and simulation_verified and old_engine_clear and tables_clear and functions_clear then 'P09.03B_PRECHECK_READY' else 'HOLD' end as status,* from c;
