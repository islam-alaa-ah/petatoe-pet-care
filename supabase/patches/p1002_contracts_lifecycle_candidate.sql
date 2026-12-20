-- P10.02 lifecycle candidate: no payment dispatch, no direct cancellation of fiscal records.
begin;
create table public.p10_contract_changes(
 operation_id uuid primary key,
 contract_id uuid not null references public.customer_contracts(id) on delete restrict,
 actor_id uuid not null references auth.users(id),
 kind text not null check(kind in ('reschedule','extend','renewal_draft','due_plan','value_amended')),
 input jsonb not null, result jsonb not null, created_at timestamptz not null default now()
);
create table public.p10_contract_due_plan(
 contract_id uuid not null references public.customer_contracts(id) on delete restrict,
 ordinal integer not null check(ordinal>0),due_date date not null,
 amount numeric(14,2) not null check(amount>0),primary key(contract_id,ordinal)
);
create table public.p10_contract_renewals(
 draft_id uuid primary key references public.p10_contract_drafts(id) on delete restrict,
 previous_contract_id uuid not null references public.customer_contracts(id) on delete restrict
);
alter table public.p10_contract_changes enable row level security;
alter table public.p10_contract_due_plan enable row level security;
alter table public.p10_contract_renewals enable row level security;
revoke all on public.p10_contract_changes,public.p10_contract_due_plan,public.p10_contract_renewals from public,anon,authenticated;
-- A selected or started appointment must remain under the existing execution workflow.
create function public.p10_session_unstarted(p_request uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.installation_requests r where r.id=p_request and r.status in ('جديد','بانتظار الجدولة','مجدول','مسند','مؤجل')
 and r.selected_for_execution_at is null and r.on_route_at is null and r.map_opened_at is null and r.arrived_at is null and r.started_at is null and r.completed_at is null)
 and not exists(select 1 from public.installation_execution_visits v where v.installation_request_id=p_request and
 (v.status not in ('بانتظار الجدولة','مجدولة') or v.selected_for_execution_at is not null or v.on_route_at is not null or v.map_opened_at is not null or v.arrived_at is not null or v.started_at is not null or v.completed_at is not null))
 and not exists(select 1 from public.sales_invoices i where i.installation_request_id=p_request)
 and not exists(select 1 from public.installation_request_collection x where x.installation_request_id=p_request and (x.amount_collected>0 or nullif(trim(x.invoice_number),'') is not null))
$$;
revoke all on function public.p10_session_unstarted(uuid) from public,anon,authenticated;
create function public.p10_contract_detail(p_contract uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 perform public.p10_assert_admin();
 select jsonb_build_object('contract',jsonb_build_object('id',c.id,'number',c.contract_number,'name',c.contract_type,'customer_id',c.customer_id,'customer_name',cu.customer_name,'start',c.start_date,'end',c.end_date,'value',c.contract_value,'status',c.status,'notes',c.notes),
 'sessions',(select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'ordinal',s.ordinal,'request_id',r.id,'status',r.status,'date',r.scheduled_date,'time',r.scheduled_time,'team_id',r.installation_team_id,'agreed_value',s.agreed_value,'payment_kind',s.payment_kind,'unstarted',public.p10_session_unstarted(r.id),'snapshot',s.snapshot) order by s.ordinal),'[]'::jsonb) from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where s.contract_id=c.id),
 'invoices',(select coalesce(jsonb_agg(jsonb_build_object('number',i.invoice_number,'date',i.invoice_date,'amount',i.final_amount,'status',i.status,'request_id',i.installation_request_id) order by i.invoice_date,i.invoice_number),'[]'::jsonb) from public.sales_invoices i join public.p10_contract_sessions s on s.request_id=i.installation_request_id where s.contract_id=c.id),
 'due_plan',(select coalesce(jsonb_agg(jsonb_build_object('date',d.due_date,'amount',d.amount) order by d.ordinal),'[]'::jsonb) from public.p10_contract_due_plan d where d.contract_id=c.id),
 'changes',(select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) from (select ch.kind,ch.result,ch.created_at from public.p10_contract_changes ch where ch.contract_id=c.id order by ch.created_at desc limit 100)x),
 'previous_contract_id',(select r.previous_contract_id from public.p10_contract_renewals r join public.p10_contract_drafts d on d.id=r.draft_id where d.approved_contract_id=c.id),
 'financial_state','not_verified','receipt_total',null,'refund_total',null) into result
 from public.customer_contracts c join public.customers cu on cu.id=c.customer_id where c.id=p_contract and exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id);
 if result is null then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 return result;
end $$;
revoke all on function public.p10_contract_detail(uuid) from public,anon;
grant execute on function public.p10_contract_detail(uuid) to authenticated;
create function public.p10_contract_change(p_op uuid,p_contract uuid,p_kind text,p_input jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c public.customer_contracts%rowtype; prior public.p10_contract_changes%rowtype; s public.p10_contract_sessions%rowtype;
 a record; v uuid; sd date; st time; team uuid; car uuid; result jsonb; d date; l jsonb; n integer:=0; total numeric:=0; amount numeric; base jsonb; plans jsonb;
begin
 perform public.p10_assert_admin();
 if p_op is null or p_contract is null or p_input is null or jsonb_typeof(p_input)<>'object' or octet_length(p_input::text)>262144 then raise exception 'P10_INVALID_CHANGE';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_CHANGE:'||p_op::text,0));
 select * into prior from public.p10_contract_changes where operation_id=p_op;
 if found then
  if prior.actor_id<>auth.uid() or prior.contract_id<>p_contract or prior.kind<>p_kind or prior.input<>p_input then raise exception 'P10_CHANGE_REPLAY_CONFLICT';end if;
  return prior.result;
 end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or not exists(select 1 from public.p10_contract_sessions where contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 if p_kind='reschedule' then
  if not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) then raise exception 'P10_BOOKING_RELEASE_HOLD';end if;
  if c.status<>'نشط' or not public.has_screen_permission('installationSchedule','edit') then raise exception 'P10_CHANGE_NOT_ALLOWED';end if;
  select * into s from public.p10_contract_sessions where contract_id=c.id and id=(p_input->>'session_id')::uuid for update;
  if not found then raise exception 'P10_SESSION_NOT_FOUND';end if;
  perform 1 from public.installation_requests where id=s.request_id for update;
  perform 1 from public.installation_execution_visits where installation_request_id=s.request_id order by id for update;
  if not public.p10_session_unstarted(s.request_id) or (select count(*) from public.installation_execution_visits where installation_request_id=s.request_id)<>1 then raise exception 'P10_SESSION_STARTED_OR_COMPLEX';end if;
  sd:=(p_input->>'date')::date;st:=(p_input->>'time')::time;team:=(p_input->>'team_id')::uuid;car:=(p_input->>'car_id')::uuid;
  if sd is null or sd<c.start_date or sd>c.end_date or st is null or st not in (time '12:00',time '14:00',time '16:00',time '18:00',time '20:00',time '22:00') or team is null or car is null then raise exception 'P10_INVALID_SLOT';end if;
  select * into a from public.installation_team_assignment_at(team,sd);
  if not found or a.appointment_car_id is distinct from car or nullif(trim(a.groomer_name),'') is null then raise exception 'P10_ASSIGNMENT_CHANGED';end if;
  perform pg_advisory_xact_lock(hashtextextended('P10_SLOT:'||sd::text||':'||st::text,0));
  v:=public.schedule_installation_request_visit(s.request_id,sd,st,team,a.groomer_name,'P10 contract reschedule');
  if v is distinct from s.initial_visit_id or not exists(select 1 from public.installation_execution_visits x where x.id=v and x.scheduled_date=sd and x.scheduled_time=st and x.installation_team_id=team) then raise exception 'P10_RESCHEDULE_READBACK';end if;
  -- Retain original agreed snapshot; current schedule follows canonical appointment.
  result:=jsonb_build_object('state','rescheduled','request_id',s.request_id,'visit_id',v,'date',sd,'time',st,'team_id',team,'car_id',car);
 elsif p_kind='extend' then
  if c.status<>'نشط' then raise exception 'P10_CHANGE_NOT_ALLOWED';end if;
  d:=(p_input->>'end_date')::date;
  if d is null or d<=c.end_date or d>c.start_date+3660 then raise exception 'P10_INVALID_EXTENSION';end if;
  update public.customer_contracts set end_date=d,updated_at=now() where id=c.id;
  result:=jsonb_build_object('state','extended','old_end',c.end_date,'end_date',d);
 elsif p_kind='renewal_draft' then
  if c.status not in ('نشط','منتهي') then raise exception 'P10_CHANGE_NOT_ALLOWED';end if;
  d:=(p_input->>'start_date')::date;
  if d is null or d<=c.end_date then raise exception 'P10_RENEWAL_START';end if;
  select payload into base from public.p10_contract_drafts where approved_contract_id=c.id;
  if base is null then raise exception 'P10_ORIGINAL_SNAPSHOT_MISSING';end if;
  -- Copy agreed sessions only; clear bookings, collections and identifiers.
  select jsonb_agg(jsonb_build_object('date',d,'time','12:00','team_id','','car_id','','duration',ss.snapshot->'duration','discount',ss.snapshot->'discount','services',ss.snapshot->'services','animals',coalesce(ss.snapshot->'animals','[]'::jsonb)) order by ss.ordinal)
  into plans from public.p10_contract_sessions ss where ss.contract_id=c.id;
  base:=jsonb_build_object('name',c.contract_type,'customer_id',c.customer_id,'neighborhood_id',base->'neighborhood_id','map_url',base->'map_url','notes','','start_date',d,'end_date',d+(c.end_date-c.start_date),'sessions',plans,'expected_total',to_char(c.contract_value,'FM999999999999990.00'),'renewal_of',c.id);
  insert into public.p10_contract_drafts(id,actor_id,customer_id,payload) values(p_op,auth.uid(),c.customer_id,base);
  insert into public.p10_contract_renewals(draft_id,previous_contract_id) values(p_op,c.id);
  result:=jsonb_build_object('state','renewal_draft','draft_id',p_op,'previous_contract_id',c.id,'bookings_created',0);
 elsif p_kind='due_plan' then
  if c.status<>'نشط' or jsonb_typeof(p_input->'rows') is distinct from 'array' or jsonb_array_length(p_input->'rows')>120 then raise exception 'P10_INVALID_DUE_PLAN';end if;
  for l in select value from jsonb_array_elements(p_input->'rows') loop
   d:=(l->>'date')::date;amount:=(l->>'amount')::numeric;
   if d is null or d<c.start_date or d>c.end_date or amount is null or amount<=0 or amount<>round(amount,2) then raise exception 'P10_INVALID_DUE_ROW';end if;
   total:=total+amount;n:=n+1;
  end loop;
  if n>0 and total<>c.contract_value then raise exception 'P10_DUE_TOTAL_MISMATCH';end if;
  delete from public.p10_contract_due_plan where contract_id=c.id;
  insert into public.p10_contract_due_plan(contract_id,ordinal,due_date,amount)
  select c.id,j.ordinality::integer,(j.value->>'date')::date,(j.value->>'amount')::numeric
  from jsonb_array_elements(p_input->'rows') with ordinality as j(value,ordinality);
  result:=jsonb_build_object('state','due_plan_saved','count',n,'planned_total',total,'receipts_created',0);
 else raise exception 'P10_UNSUPPORTED_CHANGE';end if;
 insert into public.p10_contract_changes(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $$;
revoke all on function public.p10_contract_change(uuid,uuid,text,jsonb) from public,anon;
grant execute on function public.p10_contract_change(uuid,uuid,text,jsonb) to authenticated;
commit;
