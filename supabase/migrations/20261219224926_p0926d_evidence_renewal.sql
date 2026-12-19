-- Signed, read-only evidence renewal. The scheduler never issues documents.
set local lock_timeout='2s';
create table petatoe_p0913.evidence_job(
 singleton boolean primary key default true check(singleton), enabled boolean not null default true,
 nonce uuid, sent_at timestamptz, revision bigint, generation bigint, result text, verified_at timestamptz, request_id bigint
);
alter table petatoe_p0913.evidence_job enable row level security;
revoke all on petatoe_p0913.evidence_job from public,anon,authenticated,service_role;
insert into petatoe_p0913.evidence_job(singleton) values(true);

create function petatoe_p0913.evidence_tick(p_probe boolean default false) returns text
language plpgsql set search_path='' as $$
declare j petatoe_p0913.evidence_job%rowtype; m petatoe_p0913.controlled_mode%rowtype;
 n uuid:=gen_random_uuid(); ts text; k text; sig text; rid bigint;
begin
 select * into strict j from petatoe_p0913.evidence_job where singleton for update;
 select * into strict m from petatoe_p0913.controlled_mode where singleton;
 if not j.enabled or not petatoe_p0913.controlled_mode_active(m.settings_revision)
 or exists(select from petatoe_p0913.activation where enabled)
 or exists(select from public.daftra_invoice_issue_requests where status='awaiting_issue')
 or exists(select from petatoe_p0913.controlled_live_scope where expires_at>now())
 or j.sent_at>now()-interval '2 minutes' then return 'idle';end if;
 if not p_probe and (not exists(select from public.installation_execution_visits where status='بانتظار التأكيد')
 or j.verified_at>now()-interval '8 minutes'
 or (j.result in ('CONFIG_HOLD','READ_HOLD','BASELINE_HOLD') and j.sent_at>now()-interval '15 minutes')) then return 'idle';end if;
 select decrypted_secret into strict k from vault.decrypted_secrets where name='DAFTRA_BG_WORKER_TOKEN';
 ts:=floor(extract(epoch from clock_timestamp()))::bigint::text;
 sig:=encode(extensions.hmac(convert_to('evidence:'||ts||':'||n,'UTF8'),convert_to(k,'UTF8'),'sha256'),'hex');
 select net.http_post(url:='https://sesvwcsekhdnqrmdhnbk.supabase.co/functions/v1/daftra-evidence',
 headers:=jsonb_build_object('Content-Type','application/json','x-signature',sig,'x-ts',ts,'x-nonce',n),
 body:='{}'::jsonb,timeout_milliseconds:=110000) into rid;
 update petatoe_p0913.evidence_job set sent_at=clock_timestamp(),nonce=n,request_id=rid,result='queued',
 revision=m.settings_revision,generation=m.generation where singleton;
 return 'queued';
end $$;
revoke all on function petatoe_p0913.evidence_tick(boolean) from public,anon,authenticated,service_role;
create function public.daftra_p0926_evidence(p_nonce uuid,p_action text,p_payload jsonb default null)
returns text language plpgsql security definer set search_path='' as $$
declare j petatoe_p0913.evidence_job%rowtype; b petatoe_p0913.linked_audit_baseline%rowtype;
 stores_in jsonb:=p_payload->'stores'; obs timestamptz; res jsonb;
begin
 select * into strict j from petatoe_p0913.evidence_job where singleton for update;
 if not j.enabled or p_nonce is null or j.nonce is distinct from p_nonce or j.sent_at<clock_timestamp()-interval '110 seconds' then return 'DENIED';end if;
 if p_action='claim' and j.result='queued' then
  update petatoe_p0913.evidence_job set result='reading' where singleton;return 'claimed';
 end if;
 if j.result<>'reading' then return 'DENIED';end if;
 if p_action in ('CONFIG_HOLD','READ_HOLD','BASELINE_HOLD') then
  update petatoe_p0913.evidence_job set nonce=null,result=p_action where singleton;return p_action;
 end if;
 if p_action is distinct from 'save' then return 'DENIED';end if;
 obs:=j.sent_at;
 select * into strict b from petatoe_p0913.linked_audit_baseline where branch_id=1 and staff_id=3 and role_id=4;
 if b.username_sha256 is distinct from (p_payload->>'identity') or b.settings_revision is distinct from j.revision
 or b.permissions is distinct from (p_payload->'permissions') and
 ((b.permissions @> (p_payload->'permissions') and b.permissions <@ (p_payload->'permissions')) is not true)
 or b.refunds is distinct from (p_payload->'refunds') or b.credits is distinct from (p_payload->'credits')
 or stores_in is null or not exists(select from (select * from petatoe_p0913.expanded_stock_admin_baseline
 order by observed_at desc limit 1) s where s.stores=stores_in and s.username_sha256=b.username_sha256 and s.observed_at<obs)
 then return 'BASELINE_HOLD';end if;
 res:=petatoe_p0913.refresh_admin_evidence(j.revision,j.generation,obs,b.username_sha256,p_payload->'permissions',p_payload->'refunds',p_payload->'credits');
 if res->>'status' is distinct from 'VERIFIED' then raise exception 'verification failed';end if;
 insert into petatoe_p0913.expanded_stock_admin_baseline(settings_revision,observed_at,expires_at,username_sha256,evidence_sha256,stores,source)
 values(j.revision,obs,obs+interval '15 minutes',b.username_sha256,
 encode(sha256(convert_to(jsonb_build_object('revision',j.revision,'identity',b.username_sha256,'stores',stores_in,'observedAt',obs)::text,'UTF8')),'hex'),stores_in,'independent_admin_connector');
 if petatoe_p0913.service_only_stock_expiry(j.revision) is distinct from obs+interval '15 minutes' then raise exception 'stock verification failed';end if;
 update petatoe_p0913.evidence_job set nonce=null,result='VERIFIED',verified_at=obs where singleton;
 return 'VERIFIED';
end $$;
revoke all on function public.daftra_p0926_evidence(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.daftra_p0926_evidence(uuid,text,jsonb) to service_role;
select cron.schedule('petatoe-daftra-evidence-v1','*/2 * * * *','select petatoe_p0913.evidence_tick()');
