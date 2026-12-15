-- P09.03C read-only precheck. No migration or Edge redeployment required.
with f as (select p.oid,p.proname,p.prosecdef,p.proconfig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('daftra_p09_read_authorize','daftra_p09_read_status','daftra_p09_read_reserve','daftra_p09_read_finish')),
t as (select c.oid,c.relrowsecurity from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname in ('daftra_read_cursor','daftra_read_documents','daftra_read_runs')),
c as (select
 (select count(*) from f) as functions,
 (select count(*) from f where prosecdef and exists(select 1 from unnest(proconfig) x where x in ('search_path=','search_path=""'))) as hardened,
 (select count(*) from f where has_function_privilege('anon',oid,'EXECUTE')) as anon_execute,
 (select count(*) from f where has_function_privilege('authenticated',oid,'EXECUTE')) as auth_execute,
 (select count(*) from f where proname in ('daftra_p09_read_reserve','daftra_p09_read_finish') and not has_function_privilege('authenticated',oid,'EXECUTE') and has_function_privilege('service_role',oid,'EXECUTE')) as server_only,
 (select count(*) from t where relrowsecurity) as rls_tables,
 (select count(*) from t where has_table_privilege('anon',oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege('authenticated',oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) as direct_access,
 exists(select 1 from pg_index where indexrelid=to_regclass('public.daftra_read_single_running') and indisunique and indisvalid) as single_run_guard,
 exists(select 1 from pg_index where indexrelid=to_regclass('public.daftra_read_page_once') and indisunique and indisvalid) as page_once_guard,
 exists(select 1 from pg_index where indrelid=to_regclass('public.daftra_read_documents') and indisprimary and indisvalid) as document_pk,
 (select count(*) from public.daftra_read_cursor where singleton and cycle=3 and scope='recent' and next_page=3 and complete and upstream_total=22 and last_success is not null) as cursor_ready,
 (select count(*) from public.daftra_read_documents) as documents,
 (select count(*) from public.daftra_read_runs) as runs,
 (select count(*) from public.daftra_read_runs where state='completed' and result_code='ok') as completed_batches,
 (select count(*) from public.daftra_read_runs where state<>'completed') as unresolved_batches,
 (select count(*) from public.daftra_engine_operations) as old_engine_records,
 (select requested_mode from public.daftra_integration_settings where singleton) as requested_mode,
 (select revision from public.daftra_integration_settings where singleton) as revision
) select case when functions=4 and hardened=4 and anon_execute=0 and auth_execute=2 and server_only=2 and rls_tables=3 and direct_access=0 and single_run_guard and page_once_guard and document_pk and cursor_ready=1 and documents=42 and runs=6 and completed_batches=6 and unresolved_batches=0 and old_engine_records=2 and requested_mode='manual' and revision=4 then 'P09.03C_PRECHECK_READY' else 'HOLD' end as status,* from c;
