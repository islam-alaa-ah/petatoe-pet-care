-- Reuse the existing read-only dispatcher. No invoice execution or evidence grants.
set local lock_timeout='2s';
create function petatoe_p0913.arm_recent_sync() returns text
language plpgsql set search_path='' as $fn$
declare
 j public.daftra_background_job%rowtype;
 c public.daftra_read_cursor%rowtype;
 today date:=(statement_timestamp() at time zone 'Asia/Riyadh')::date;
 first_day date;
 worker bigint;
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
 -- created_from is date based. Include the last covered date to catch late arrivals.
 first_day:=least(j.window_to,(c.last_success at time zone 'Asia/Riyadh')::date);
 update public.daftra_read_cursor set scope='recent',cycle=cycle+1,next_page=1,complete=false,
 last_external_id=null,upstream_total=null,from_date=first_day,to_date=today where singleton returning * into c;
 update public.daftra_background_job set state='armed',window_from=first_day,window_to=today,
 scope=c.scope,cycle=c.cycle,next_page=1,last_external_id=null,complete=false,last_result=null,
 dispatch_nonce=null,dispatch_at=null,dispatch_request=null,rate_retries=0,next_attempt_at=null,
 revision=revision+1,updated_at=clock_timestamp() where singleton returning * into j;
 insert into public.daftra_background_job_audit(revision,actor,action,scope,cycle,next_page)
 values(j.revision,j.owner_id,'start_recent',j.scope,j.cycle,1);
 perform cron.alter_job(worker,active:=true);
 return 'armed';
end $fn$;
revoke all on function petatoe_p0913.arm_recent_sync() from public,anon,authenticated,service_role;
select cron.schedule('petatoe-daftra-recent-v1','7,37 * * * *','select petatoe_p0913.arm_recent_sync()');
