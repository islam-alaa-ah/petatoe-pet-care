alter table petatoe_p0913.delta_checkpoint add column retry_nonce uuid,add column retry_at timestamptz;
create function petatoe_p0913.retry_recent_delta() returns text language plpgsql set search_path='' as $retry$
declare n uuid:=gen_random_uuid();ts text;token text;signature text;req bigint;
begin
 if not exists(select from public.daftra_background_job where singleton and managed and worker_ready and complete and state='complete' and last_result='ok')
 or exists(select from petatoe_p0913.controlled_live_scope where expires_at>now()) then return 'busy';end if;
 update petatoe_p0913.delta_checkpoint set retry_nonce=n,retry_at=clock_timestamp()
 where singleton and last_error is not null and (retry_at is null or retry_at<now()-interval '60 seconds');
 if not found then return 'idle';end if;
 select decrypted_secret into strict token from vault.decrypted_secrets where name='DAFTRA_BG_WORKER_TOKEN';
 ts:=floor(extract(epoch from clock_timestamp()))::bigint::text;
 signature:=encode(extensions.hmac(convert_to('delta:'||ts||':'||n::text,'UTF8'),convert_to(token,'UTF8'),'sha256'),'hex');
 select net.http_post(url:='https://sesvwcsekhdnqrmdhnbk.supabase.co/functions/v1/daftra-background-worker',body:=jsonb_build_object('action','delta'),headers:=jsonb_build_object('Content-Type','application/json','x-petatoe-worker-ts',ts,'x-petatoe-worker-nonce',n::text,'x-petatoe-worker-signature',signature),timeout_milliseconds:=45000) into req;
 return 'queued';
end $retry$;
revoke all on function petatoe_p0913.retry_recent_delta() from public,anon,authenticated,service_role;

create function public.daftra_p0933d_delta_retry(p_nonce uuid) returns uuid language plpgsql security definer set search_path='' as $claim$
declare rid uuid;
begin
 if auth.role() is distinct from 'service_role' then raise exception 'DENIED';end if;
 update petatoe_p0913.delta_checkpoint set retry_nonce=null where singleton and retry_nonce=p_nonce and retry_at>now()-interval '60 seconds' and last_error is not null;
 if not found then return null;end if;
 select r.id into rid from public.daftra_read_runs r join public.daftra_background_job j on j.cycle=r.cycle and j.owner_id=r.actor
 where r.state='completed' and r.result_code='ok' and j.complete and j.state='complete' and j.managed and j.worker_ready and r.finished_at>now()-interval '30 minutes'
 order by r.finished_at desc limit 1;
 return rid;
end $claim$;
revoke all on function public.daftra_p0933d_delta_retry(uuid) from public,anon,authenticated;
grant execute on function public.daftra_p0933d_delta_retry(uuid) to service_role;
create or replace function public.daftra_p0933d_delta(p_run uuid,p_generation bigint,p_result jsonb)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare s petatoe_p0913.delta_checkpoint%rowtype; t timestamptz:=clock_timestamp();
 ids jsonb; item jsonb; changes jsonb; b petatoe_p0913.linked_audit_baseline%rowtype;
begin
 if auth.role() is distinct from 'service_role' or not exists(
 select from public.daftra_read_runs r join public.daftra_background_job j on j.cycle=r.cycle and j.owner_id=r.actor
 where r.id=p_run and r.state='completed' and r.result_code='ok' and r.finished_at>t-interval '30 minutes'
 and j.singleton and j.complete and j.state='complete' and j.managed and j.worker_ready and public.daftra_p09_bg_owner_allowed(j.owner_id))
 then raise exception 'DELTA_DENIED' using errcode='42501';end if;
 select * into strict s from petatoe_p0913.delta_checkpoint where singleton for update;
 if s.last_run=p_run then return jsonb_build_object('done',true);end if;
 if p_result is null then
  select coalesce(jsonb_agg(d.external_id::text),'[]') into ids from
   (select a.external_id from public.daftra_read_documents a left join petatoe_p0913.delta_invoices i using(external_id)
   where a.document_type='0' order by i.checked_at nulls first,a.external_id desc limit 8) d;
  return jsonb_build_object('generation',s.generation,'linked',s.linked,'marks',s.marks,'pending',s.pending,'rotate',ids);
 end if;
 if s.generation is distinct from p_generation then raise exception 'DELTA_STALE';end if;
 if p_result ? 'error' then
  update petatoe_p0913.delta_checkpoint set attempted_at=t,last_error=case when p_result->>'error' ~ '^[a-zA-Z_0-9]{1,64}$' then p_result->>'error' else 'failed' end where singleton;
  return jsonb_build_object('done',false);
 end if;
 if (p_result#>>'{linked,complete}'='true' and p_result#>>'{linked,branchId}'='1'
 and jsonb_array_length(p_result#>'{linked,rows}') between 1 and 200
 and jsonb_array_length(p_result->'invoices') between 0 and 220
 and jsonb_array_length(p_result->'pending')<=1000
 and jsonb_typeof(p_result->'missing')='array' and jsonb_typeof(p_result->'reviews')='array'
 and p_result#>>'{marks,invoices}'>=coalesce(s.marks->>'invoices','')
 and p_result#>>'{marks,payments}'>=coalesce(s.marks->>'payments','')) is not true then raise exception 'DELTA_INVALID';end if;
 select coalesce(jsonb_agg(x->>'id'),'[]') into changes from jsonb_array_elements(p_result->'invoices') x
 left join petatoe_p0913.delta_invoices d on d.external_id=(x->>'id')::bigint where d.snapshot is distinct from x or d.review_required;
 insert into petatoe_p0913.delta_invoices as d(external_id,snapshot,checked_at,changed_at,review_required)
 select (x->>'id')::bigint,x,t,t,x->>'deleted' is not null or coalesce(x->>'cancelled','0') not in ('0','false')
 from jsonb_array_elements(p_result->'invoices') x
 on conflict(external_id) do update set snapshot=excluded.snapshot,checked_at=t,review_required=excluded.review_required,
 changed_at=case when d.snapshot is distinct from excluded.snapshot then t else d.changed_at end;
 insert into petatoe_p0913.delta_invoices(external_id,checked_at,changed_at,review_required)
 select x::bigint,t,t,true from jsonb_array_elements_text(p_result->'missing') x
 on conflict(external_id) do update set checked_at=t,review_required=true;
 insert into petatoe_p0913.delta_history(generation,run_id,changes,missing,invoice_changes)
 values(s.generation+1,p_run,p_result->'changes',p_result->'missing',changes);
 -- An independent branch read is not a dispatch grant. The signed evidence
 -- worker must still observe precisely the same new unmanaged links.
 select * into strict b from petatoe_p0913.linked_audit_baseline where branch_id=1 and staff_id=3 and role_id=4;
 for item in select value from jsonb_array_elements(p_result->'reviews') loop
  if exists(select from jsonb_array_elements(b.refunds||b.credits) old where old->>0=item#>>'{document,0}') then continue;end if;
  insert into petatoe_p0913.external_document_review as a(document,revision,generation,previous_observation,valid_until,original_gross,document_gross,review_source)
  select item->'document',j.revision,j.generation,b.observed_at,t+interval '25 minutes',d.gross,(item->>'gross')::numeric,'independent_readback'
  from petatoe_p0913.evidence_job j join public.daftra_read_documents d on d.external_id::text=item#>>'{document,8}'
  join petatoe_p0913.delta_invoices di on di.external_id=d.external_id and di.checked_at=t and not di.review_required
  where j.enabled and j.revision=b.settings_revision and d.currency='SAR' and d.document_type='0'
  and di.snapshot->>'client'=item#>>'{document,1}' and di.snapshot->>'draft'='0'
  and di.snapshot->>'no'=d.document_no and (di.snapshot->>'gross')::numeric=d.gross
  and (item->>'gross')::numeric between 0.01 and d.gross
  and (item#>>'{document,4}'='5' or (di.snapshot->>'refund')::numeric>=(item->>'gross')::numeric)
  and exists(select from jsonb_array_elements(p_result#>'{linked,rows}') z
    where z->>'id'=item#>>'{document,0}' and z->>'clientId'=item#>>'{document,1}' and z->>'parentId'=d.external_id::text
    and z->>'type'=item#>>'{document,4}' and z->>'draft'='0' and z->>'gross'=item->>'gross')
  and not exists(select from public.daftra_p0906_operation_ledger l where l.remote_id=d.external_id)
  on conflict(previous_observation,document) do update set reviewed_at=t,valid_until=excluded.valid_until
   where a.consumed_at is null and a.review_source='independent_readback' and a.document_gross=excluded.document_gross and a.original_gross=excluded.original_gross;
 end loop;
 update petatoe_p0913.delta_checkpoint set generation=s.generation+1,committed_at=t,last_run=p_run,linked=p_result->'linked',
 marks=p_result->'marks',pending=p_result->'pending',last_error=null,attempted_at=t where singleton;
 return jsonb_build_object('done',true);
end $fn$;
revoke all on function public.daftra_p0933d_delta(uuid,bigint,jsonb) from public,anon,authenticated;
grant execute on function public.daftra_p0933d_delta(uuid,bigint,jsonb) to service_role;