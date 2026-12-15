-- P09.03A: read-only connection diagnostics + synthetic simulation queue. No external writes.
begin;
create table public.daftra_engine_operations (
 id uuid primary key default gen_random_uuid(),
 actor uuid not null,
 kind text not null check(kind in ('probe','simulation')),
 settings_revision bigint not null check(settings_revision>=0),
 state text not null check(state in ('queued','running','completed','failed','unknown')),
 result_code text not null check(result_code in ('queued','running','ok','not_configured','upstream_auth','upstream_rate','upstream_http','upstream_format','upstream_timeout','upstream_network','unknown','simulated')),
 created_at timestamptz not null default now(),
 finished_at timestamptz,
 check((kind='simulation' and state in ('queued','completed') and result_code in ('queued','simulated')) or (kind='probe' and state in ('running','completed','failed','unknown') and result_code not in ('queued','simulated')))
);
create unique index daftra_engine_sim_once on public.daftra_engine_operations(actor,settings_revision) where kind='simulation';
create index daftra_engine_created_idx on public.daftra_engine_operations(created_at desc);
create index daftra_engine_probe_idx on public.daftra_engine_operations(created_at desc) where kind='probe';
alter table public.daftra_engine_operations enable row level security;
revoke all on public.daftra_engine_operations from public,anon,authenticated;
-- Same permission authority as P09.02, no new role grants.
create function public.daftra_p09_engine_guard(p_edit boolean) returns void
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.has_screen_permission('daftraCenter','view'),false) or (p_edit and not coalesce(public.has_screen_permission('daftraCenter','edit'),false)) then
  raise exception 'DAFTRA_PERMISSION_DENIED' using errcode='42501';
 end if;
end; $$;
revoke all on function public.daftra_p09_engine_guard(boolean) from public,anon,authenticated;
create function public.daftra_p09_engine_list() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare s public.daftra_integration_settings%rowtype; rows jsonb;
begin
 perform public.daftra_p09_engine_guard(false);
 select * into strict s from public.daftra_integration_settings where singleton;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id),'[]'::jsonb) into rows from (
  select id,kind,settings_revision,case when kind='probe' and state='running' and created_at < now()-interval '2 minutes' then 'unknown' else state end as state,
  case when kind='probe' and state='running' and created_at < now()-interval '2 minutes' then 'unknown' else result_code end as result_code,
  created_at,finished_at,(actor=auth.uid()) as own
  from public.daftra_engine_operations order by created_at desc,id limit 30
 ) x;
 return jsonb_build_object('requested_mode',s.requested_mode,'revision',s.revision,'effective_mode','manual','live_ready',false,'operations',rows);
end; $$;
create function public.daftra_p09_sim_enqueue(p_expected_revision bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s public.daftra_integration_settings%rowtype; op public.daftra_engine_operations%rowtype;
begin
 perform public.daftra_p09_engine_guard(true);
 select * into strict s from public.daftra_integration_settings where singleton for update;
 if s.requested_mode <> 'simulation' or s.revision is distinct from p_expected_revision then raise exception 'DAFTRA_SIM_MODE_REQUIRED' using errcode='40001'; end if;
 insert into public.daftra_engine_operations(actor,kind,settings_revision,state,result_code)
 values(auth.uid(),'simulation',s.revision,'queued','queued') on conflict(actor,settings_revision) where kind='simulation' do nothing;
 select * into strict op from public.daftra_engine_operations where actor=auth.uid() and kind='simulation' and settings_revision=s.revision;
 return jsonb_build_object('id',op.id,'state',op.state,'result_code',op.result_code);
end; $$;
create function public.daftra_p09_sim_process(p_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s public.daftra_integration_settings%rowtype; op public.daftra_engine_operations%rowtype; gross numeric:=400.00; net numeric; tax numeric;
begin
 perform public.daftra_p09_engine_guard(true);
 select * into strict s from public.daftra_integration_settings where singleton for update;
 select * into op from public.daftra_engine_operations where id=p_id and kind='simulation' and actor=auth.uid() for update;
 if not found then raise exception 'DAFTRA_SIM_NOT_FOUND' using errcode='42501'; end if;
 if s.requested_mode <> 'simulation' or s.revision <> op.settings_revision then raise exception 'DAFTRA_SIM_MODE_REQUIRED' using errcode='40001'; end if;
 net:=round(gross/1.15,2); tax:=gross-net;
 if op.state='queued' then
  update public.daftra_engine_operations set state='completed',result_code='simulated',finished_at=now() where id=op.id;
 end if;
 return jsonb_build_object('id',op.id,'state','completed','gross',gross,'net',net,'tax',tax,'external_write',false);
end; $$;
create function public.daftra_p09_probe_reserve() returns uuid
language plpgsql security definer set search_path='' as $$
declare op_id uuid; rev bigint;
begin
 perform public.daftra_p09_engine_guard(true);
 perform pg_catalog.pg_advisory_xact_lock(90303,1);
 if exists(select 1 from public.daftra_engine_operations where kind='probe' and created_at>clock_timestamp()-interval '30 seconds') then raise exception 'DAFTRA_PROBE_COOLDOWN' using errcode='P0001'; end if;
 select revision into strict rev from public.daftra_integration_settings where singleton;
 insert into public.daftra_engine_operations(actor,kind,settings_revision,state,result_code) values(auth.uid(),'probe',rev,'running','running') returning id into op_id;
 return op_id;
end; $$;
-- Only the Edge Function's server role can report an external result.
create function public.daftra_p09_probe_finish(p_id uuid,p_code text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if p_code is null or p_code not in ('ok','not_configured','upstream_auth','upstream_rate','upstream_http','upstream_format','upstream_timeout','upstream_network') then raise exception 'DAFTRA_BAD_RESULT'; end if;
 update public.daftra_engine_operations set state=case when p_code='ok' then 'completed' else 'failed' end,result_code=p_code,finished_at=now() where id=p_id and kind='probe' and state='running';
 return found;
end; $$;
revoke all on function public.daftra_p09_engine_list(),public.daftra_p09_sim_enqueue(bigint),public.daftra_p09_sim_process(uuid),public.daftra_p09_probe_reserve(),public.daftra_p09_probe_finish(uuid,text) from public,anon,authenticated;
grant execute on function public.daftra_p09_engine_list(),public.daftra_p09_sim_enqueue(bigint),public.daftra_p09_sim_process(uuid),public.daftra_p09_probe_reserve() to authenticated;
grant execute on function public.daftra_p09_probe_finish(uuid,text) to service_role;
commit;
