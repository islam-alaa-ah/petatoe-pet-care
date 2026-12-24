-- BI-03C4: periodic full read using existing worker, plus transparent cache coverage.
DO $guard$ BEGIN IF md5(pg_get_functiondef('petatoe_p0913.arm_recent_sync()'::regprocedure)) IS DISTINCT FROM '331ae07802cc805a80861fed239eaba8' THEN RAISE EXCEPTION 'BI03C4 baseline changed'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION petatoe_p0913.arm_recent_sync()
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
 j public.daftra_background_job%rowtype;
 c public.daftra_read_cursor%rowtype;
 today date:=(statement_timestamp() at time zone 'Asia/Riyadh')::date;
 first_day date;
 worker bigint;
 full_due boolean;
begin
 if not pg_try_advisory_xact_lock(90303,2) then return 'busy';end if;
 select * into strict j from public.daftra_background_job where singleton for update;
 if j.state is distinct from 'complete' or j.last_result is distinct from 'ok'
 or (j.managed and j.continuous and j.complete and j.worker_ready) is not true
 or j.active_run is not null or j.window_to is null or j.window_to>today
 or j.updated_at>statement_timestamp()-interval '25 minutes' then return 'idle';end if;
 select * into strict c from public.daftra_read_cursor where singleton for update;
 if (c.scope,c.cycle,c.next_page,c.last_external_id,c.complete) is distinct from
 (j.scope,j.cycle,j.next_page,j.last_external_id,true) or c.last_success is null
 or exists(select from public.daftra_read_runs where state in ('running','unknown'))
 or exists(select from public.daftra_invoice_issue_requests where status='awaiting_issue')
 or exists(select from petatoe_p0913.controlled_live_scope where expires_at>statement_timestamp())
 then return 'busy';end if;
 if not exists(select from public.daftra_integration_settings where singleton and requested_mode='manual')
 or public.daftra_p09_bg_owner_allowed(j.owner_id) is not true
 or (select count(*) from vault.decrypted_secrets where name='DAFTRA_BG_WORKER_TOKEN' and decrypted_secret ~ '^[0-9a-f]{64}$')<>1
 then return 'blocked';end if;
 select jobid into strict worker from cron.job where jobname='petatoe-daftra-background-v1';
 -- Reuse the existing serialized worker and its safety gates; full scan is read-only.
 -- A full attempt once per seven days, not an additional cron or concurrent scan.
 select coalesce(max(created_at),'-infinity'::timestamptz)<=statement_timestamp()-interval '7 days'
 into full_due from public.daftra_background_job_audit where action='start_full';
 first_day:=least(j.window_to,(c.last_success at time zone 'Asia/Riyadh')::date);
 update public.daftra_read_cursor set scope=case when full_due then 'full' else 'recent' end,cycle=cycle+1,next_page=1,complete=false,
 last_external_id=null,upstream_total=null,from_date=case when not full_due then first_day end,to_date=case when not full_due then today end where singleton returning * into c;
 update public.daftra_background_job set state='armed',window_from=case when not full_due then first_day end,window_to=case when full_due then today-1 else today end,
 scope=c.scope,cycle=c.cycle,next_page=1,last_external_id=null,complete=false,last_result=null,
 dispatch_nonce=null,dispatch_at=null,dispatch_request=null,rate_retries=0,next_attempt_at=null,
 revision=revision+1,updated_at=clock_timestamp() where singleton returning * into j;
 insert into public.daftra_background_job_audit(revision,actor,action,scope,cycle,next_page)
 values(j.revision,j.owner_id,case when full_due then 'start_full' else 'start_recent' end,j.scope,j.cycle,1);
 perform cron.alter_job(worker,active:=true);
 return 'armed';
end $function$
;
CREATE FUNCTION petatoe_bi_private.archive_coverage(p_year integer) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $fn$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') OR public.has_screen_permission('daftraCenter','view') IS DISTINCT FROM true OR public.has_screen_permission('salesInvoices','view') IS DISTINCT FROM true OR public.has_screen_permission('installationCompletion','view') IS DISTINCT FROM true THEN RAISE EXCEPTION 'BI_RECON_DENIED' USING ERRCODE='42501'; END IF;
 IF p_year IS NULL OR p_year NOT BETWEEN 2025 AND 2100 THEN RAISE EXCEPTION 'BI_ARCHIVE_INVALID' USING ERRCODE='22023'; END IF;
 WITH monthly AS (SELECT extract(month from document_date)::integer m,count(*) n FROM public.daftra_read_documents WHERE document_type='0' AND currency='SAR' AND document_date>=make_date(p_year,1,1) AND document_date<make_date(p_year+1,1,1) GROUP BY 1),
 last_full AS (SELECT cycle,created_at FROM public.daftra_background_job_audit WHERE action='start_full' ORDER BY created_at DESC,revision DESC LIMIT 1),
 full_stats AS (SELECT f.cycle,f.created_at,count(r.id) FILTER(WHERE r.state='completed') pages,coalesce(sum(r.fetched) FILTER(WHERE r.state='completed'),0) fetched,count(r.id) FILTER(WHERE r.state IN ('failed','unknown')) failures,max(r.finished_at) last_finished FROM last_full f LEFT JOIN public.daftra_read_runs r ON r.cycle=f.cycle AND r.scope='full' GROUP BY f.cycle,f.created_at)
 SELECT jsonb_build_object('version',1,'year',p_year,'account','petatoecare','branch',1,'asOf',statement_timestamp(),'fullCoverageProven',false,
 'months',(SELECT jsonb_agg(jsonb_build_object('month',m,'cached',coalesce(n,0)) ORDER BY m) FROM generate_series(1,12) g(m) LEFT JOIN monthly USING(m)),
 'lastFull',(SELECT to_jsonb(full_stats) FROM full_stats),
 'cursor',(SELECT jsonb_build_object('scope',scope,'complete',complete,'lastSuccess',last_success,'from',from_date,'through',to_date,'cycle',cycle) FROM public.daftra_read_cursor WHERE singleton)) INTO result;
 RETURN result;
END $fn$;
REVOKE ALL ON FUNCTION petatoe_bi_private.archive_coverage(integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION petatoe_bi_private.archive_coverage(integer) TO authenticated;
CREATE FUNCTION public.daftra_bi_archive_coverage_v1(p_year integer) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $fn$ SELECT petatoe_bi_private.archive_coverage(p_year) $fn$;
REVOKE ALL ON FUNCTION public.daftra_bi_archive_coverage_v1(integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_bi_archive_coverage_v1(integer) TO authenticated;
