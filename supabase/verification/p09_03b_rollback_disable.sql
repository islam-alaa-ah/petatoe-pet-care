-- OPTIONAL rollback only, after removing new UI and waiting for running batches to finish.
-- Preserves all cache and audit data; disables only the P09.03B entry points.
begin;
select pg_catalog.pg_advisory_xact_lock(90303,2);
do $$ begin if exists(select 1 from public.daftra_read_runs where state='running' and started_at>=now()-interval '2 minutes') then raise exception 'DAFTRA_READ_BUSY'; end if; end $$;
revoke execute on function public.daftra_p09_read_authorize(),public.daftra_p09_read_status() from authenticated;
revoke execute on function public.daftra_p09_read_reserve(uuid,text,bigint,integer),public.daftra_p09_read_finish(uuid,text,integer,jsonb,boolean,bigint) from service_role;
commit;
