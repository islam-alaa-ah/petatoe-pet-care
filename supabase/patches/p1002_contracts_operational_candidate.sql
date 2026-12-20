-- Candidate only: no production installation or financial dispatch.
begin;
create table public.p10_contract_operational_gate(singleton boolean primary key default true check(singleton),ready boolean not null default false);
insert into public.p10_contract_operational_gate(singleton) values(true);
create table public.p10_contract_operational_holds(
 contract_id uuid primary key references public.customer_contracts(id) on delete restrict,
 state text not null check(state in ('paused','cancelled')), reason text not null,
 actor_id uuid not null references auth.users(id),created_at timestamptz not null default now()
);
create table public.p10_contract_operational_commands(
 operation_id uuid primary key,contract_id uuid not null references public.customer_contracts(id),
 actor_id uuid not null references auth.users(id),kind text not null check(kind in ('execute_review','resume')),
 input jsonb not null,result jsonb not null,created_at timestamptz not null default now()
);
alter table public.p10_contract_operational_gate enable row level security;
alter table public.p10_contract_operational_holds enable row level security;
alter table public.p10_contract_operational_commands enable row level security;
revoke all on public.p10_contract_operational_gate,public.p10_contract_operational_holds,public.p10_contract_operational_commands from public,anon,authenticated;
create function public.p10_guard_held_appointment() returns trigger language plpgsql security definer set search_path='' as $$
declare rid uuid; prior_rid uuid;
begin
 if tg_table_name='installation_requests' then
  if tg_op='DELETE' then rid:=old.id;else rid:=new.id;end if;
 elsif tg_table_name='installation_execution_visits' then
  if tg_op='DELETE' then rid:=old.installation_request_id;else rid:=new.installation_request_id;end if;
  if tg_op='UPDATE' then prior_rid:=old.installation_request_id;end if;
 else raise exception 'P10_HOLD_UNKNOWN_TABLE';end if;
 if exists(select 1 from public.p10_contract_sessions s join public.p10_contract_operational_holds h on h.contract_id=s.contract_id where s.request_id in (rid,prior_rid)) then
  raise exception 'P10_CONTRACT_APPOINTMENT_HELD' using errcode='23514';
 end if;
 if tg_op='DELETE' then return old;end if;
 return new;
end $$;
revoke all on function public.p10_guard_held_appointment() from public,anon,authenticated;
create trigger p10_guard_held_request before update or delete on public.installation_requests for each row execute function public.p10_guard_held_appointment();
create trigger p10_guard_held_visit before insert or update or delete on public.installation_execution_visits for each row execute function public.p10_guard_held_appointment();
create function public.p10_contract_operational_read(p_contract uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 perform public.p10_assert_admin();
 if not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select jsonb_build_object('contract_id',p_contract,'ready',g.ready and exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready),'hold',coalesce((select h.state from public.p10_contract_operational_holds h where h.contract_id=p_contract),'none'),
 'all_unstarted',not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract and not public.p10_session_unstarted(s.request_id)),
 'has_declared_receipts',exists(select 1 from public.p10_contract_receipt_evidence r where r.contract_id=p_contract)) into result from public.p10_contract_operational_gate g where singleton;
 return result;
end $$;
revoke all on function public.p10_contract_operational_read(uuid) from public,anon,authenticated;
grant execute on function public.p10_contract_operational_read(uuid) to authenticated;
create function public.p10_contract_operational_submit(p_op uuid,p_contract uuid,p_kind text,p_input jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c public.customer_contracts%rowtype; prior public.p10_contract_operational_commands%rowtype;
 rev public.p10_contract_settlement_reviews%rowtype; hold_state text; result jsonb; detail_now jsonb; affected integer;
begin
 perform public.p10_assert_admin();
 if p_op is null or p_contract is null or p_kind is null or p_kind not in ('execute_review','resume') or p_input is null or jsonb_typeof(p_input)<>'object' then raise exception 'P10_INVALID_OPERATION';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_OPERATIONAL:'||p_op::text,0));
 select * into prior from public.p10_contract_operational_commands where operation_id=p_op;
 if found then
  if prior.actor_id<>auth.uid() or prior.contract_id<>p_contract or prior.kind<>p_kind or prior.input<>p_input then raise exception 'P10_OPERATIONAL_REPLAY_CONFLICT';end if;
  return prior.result;
 end if;
 if not exists(select 1 from public.p10_contract_operational_gate where singleton and ready) or not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) then raise exception 'P10_OPERATIONAL_RELEASE_HOLD';end if;
 if public.has_screen_permission('installationSchedule','edit') is distinct from true then raise exception 'P10_PERMISSION_DENIED' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or c.status<>'نشط' or not exists(select 1 from public.p10_contract_sessions where contract_id=c.id) then raise exception 'P10_CONTRACT_STATE_HOLD';end if;
 perform 1 from public.installation_requests r join public.p10_contract_sessions s on s.request_id=r.id where s.contract_id=c.id order by r.id for update of r;
 perform 1 from public.installation_execution_visits v join public.p10_contract_sessions s on s.request_id=v.installation_request_id where s.contract_id=c.id order by v.id for update of v;
 select h.state into hold_state from public.p10_contract_operational_holds h where h.contract_id=c.id for update;
 if p_kind='resume' then
  if p_input<>'{}'::jsonb or hold_state is distinct from 'paused' then raise exception 'P10_NOT_PAUSED';end if;
  if exists(select 1 from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where s.contract_id=c.id and (r.scheduled_date is null or (r.scheduled_date+r.scheduled_time)<=(now() at time zone 'Asia/Riyadh'))) then raise exception 'P10_PAUSED_SLOTS_EXPIRED_REVIEW_REQUIRED';end if;
  delete from public.p10_contract_operational_holds where contract_id=c.id;
  result:=jsonb_build_object('state','resumed','appointments_changed',false,'refund_created',false);
 else
  if p_input-'review_id'<>'{}'::jsonb or hold_state is not null then raise exception 'P10_OPERATIONAL_INPUT_OR_HOLD';end if;
  select * into rev from public.p10_contract_settlement_reviews x where x.id=(p_input->>'review_id')::uuid and x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null for update;
  if not found or rev.kind not in ('pause','cancel') then raise exception 'P10_REVIEW_NOT_EXECUTABLE';end if;
  if exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id and (not public.p10_session_unstarted(s.request_id) or (select count(*) from public.installation_execution_visits v where v.installation_request_id=s.request_id)<>1)) then raise exception 'P10_PROTECTED_SESSIONS_REVIEW_REQUIRED';end if;
  detail_now:=public.p10_contract_detail(c.id);
  if detail_now->'sessions' is distinct from rev.snapshot->'sessions' or detail_now->'contract' is distinct from rev.snapshot->'contract' or detail_now->'invoices' is distinct from rev.snapshot->'invoices' or detail_now->'due_plan' is distinct from rev.snapshot->'due_plan' then raise exception 'P10_REVIEW_SNAPSHOT_STALE';end if;
  if rev.kind='cancel' then
   if exists(select 1 from public.p10_contract_receipt_evidence r where r.contract_id=c.id) or jsonb_array_length(detail_now->'invoices')<>0 then raise exception 'P10_FINANCIAL_SETTLEMENT_REQUIRED';end if;
   update public.installation_execution_visits v set status='ملغاة' from public.p10_contract_sessions s where s.contract_id=c.id and s.request_id=v.installation_request_id;
   update public.installation_requests r set status='ملغي' from public.p10_contract_sessions s where s.contract_id=c.id and s.request_id=r.id;
   update public.customer_contracts set status='ملغي',updated_at=now() where id=c.id;
   if exists(select 1 from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id join public.installation_execution_visits v on v.id=s.initial_visit_id where s.contract_id=c.id and (r.status<>'ملغي' or v.status<>'ملغاة')) then raise exception 'P10_CANCEL_READBACK';end if;
   hold_state:='cancelled';
  else hold_state:='paused';end if;
  insert into public.p10_contract_operational_holds(contract_id,state,reason,actor_id) values(c.id,hold_state,rev.reason,auth.uid());
  update public.p10_contract_settlement_reviews set resolved_at=now(),resolved_by=auth.uid(),resolution=hold_state where id=rev.id;
  select count(*) into affected from public.p10_contract_sessions s where s.contract_id=c.id;
  result:=jsonb_build_object('state',hold_state,'session_count',affected,'appointments_changed',hold_state='cancelled','reservations_retained',hold_state='paused','refund_created',false);
 end if;
 insert into public.p10_contract_operational_commands(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $$;
revoke all on function public.p10_contract_operational_submit(uuid,uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.p10_contract_operational_submit(uuid,uuid,text,jsonb) to authenticated;
commit;
