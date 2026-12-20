-- P10.02 candidate patch ONLY. Do not apply to production before P10.03.
-- Initial implementation restricted to active super_admin; future scope grants explicitly reviewed.
begin;
create table public.p10_contract_drafts (
 id uuid primary key default gen_random_uuid(),
 actor_id uuid not null references auth.users(id) on delete restrict,
 customer_id uuid not null references public.customers(id) on delete restrict,
 payload jsonb not null check(jsonb_typeof(payload)='object'),
 revision bigint not null default 1 check(revision>0),
 approved_contract_id uuid unique references public.customer_contracts(id) on delete restrict,
 updated_at timestamptz not null default now()
);
create table public.p10_contract_sessions (
 id uuid primary key default gen_random_uuid(),
 contract_id uuid not null references public.customer_contracts(id) on delete restrict,
 ordinal integer not null check(ordinal>0),
 request_id uuid not null unique references public.installation_requests(id) on delete restrict,
 initial_visit_id uuid not null unique references public.installation_execution_visits(id) on delete restrict,
 scheduled_date date not null,
 scheduled_time time not null,
 team_id uuid not null references public.installation_teams(id),
 car_id uuid not null references public.appointment_cars(id),
 duration_minutes integer not null check(duration_minutes between 1 and 120),
 agreed_value numeric(14,2) not null check(agreed_value>=0),
 payment_kind text not null default 'credit' check(payment_kind='credit'),
 snapshot jsonb not null,
 unique(contract_id,ordinal)
);
create table public.p10_contract_events (
 id bigint generated always as identity primary key,
 contract_id uuid not null references public.customer_contracts(id) on delete restrict,
 actor_id uuid not null references auth.users(id) on delete restrict,
 event_type text not null check(event_type in ('approved')),
 evidence jsonb not null,
 created_at timestamptz not null default now()
);
create table public.p10_contract_release_gate (
 singleton boolean primary key default true check(singleton),
 booking_ready boolean not null default false,
 financial_ready boolean not null default false,
 check(not financial_ready)
);
insert into public.p10_contract_release_gate(singleton) values(true);
alter table public.p10_contract_drafts enable row level security;
alter table public.p10_contract_sessions enable row level security;
alter table public.p10_contract_events enable row level security;
alter table public.p10_contract_release_gate enable row level security;
revoke all on public.p10_contract_drafts,public.p10_contract_sessions,public.p10_contract_events,public.p10_contract_release_gate from public,anon,authenticated;
-- No browser/table grants. All exposed RPCs check authenticated active super_admin and use fixed search_path.
create function public.p10_assert_admin() returns void language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles p where p.id=auth.uid() and p.is_active=true)
 or public.current_user_role() is distinct from 'super_admin'::public.app_role then
   raise exception 'P10_PERMISSION_DENIED' using errcode='42501';
 end if;
end $$;
revoke all on function public.p10_assert_admin() from public,anon,authenticated;
create function public.p10_contract_save_draft(p_id uuid,p_revision bigint,p_payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.p10_contract_drafts%rowtype; cid uuid;
begin
 perform public.p10_assert_admin();
 if p_id is null or p_payload is null or jsonb_typeof(p_payload)<>'object' or octet_length(p_payload::text)>262144 then raise exception 'P10_INVALID_DRAFT'; end if;
 cid:=(p_payload->>'customer_id')::uuid;
 if cid is null or not exists(select 1 from public.customers c where c.id=cid) then raise exception 'P10_CUSTOMER_REQUIRED'; end if;
 perform public.resolve_installation_request_representative(cid,null);
 if p_payload ? 'receipts' or p_payload ? 'amount_collected' then raise exception 'P10_FINANCIAL_WRITES_DISABLED'; end if;
 select * into d from public.p10_contract_drafts where id=p_id for update;
 if found then
   if d.actor_id<>auth.uid() or d.approved_contract_id is not null then raise exception 'P10_DRAFT_NOT_EDITABLE'; end if;
   if d.payload=p_payload then return jsonb_build_object('id',d.id,'revision',d.revision,'state','draft'); end if;
   if d.revision is distinct from p_revision then raise exception 'P10_STALE_DRAFT'; end if;
   update public.p10_contract_drafts set payload=p_payload,customer_id=cid,revision=revision+1,updated_at=now() where id=p_id returning * into d;
 else
   if coalesce(p_revision,0)<>0 then raise exception 'P10_STALE_DRAFT'; end if;
   insert into public.p10_contract_drafts(id,actor_id,customer_id,payload) values(p_id,auth.uid(),cid,p_payload) returning * into d;
 end if;
 return jsonb_build_object('id',d.id,'revision',d.revision,'state','draft');
end $$;
revoke all on function public.p10_contract_save_draft(uuid,bigint,jsonb) from public,anon;
grant execute on function public.p10_contract_save_draft(uuid,bigint,jsonb) to authenticated;
create function public.p10_contract_workspace() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 perform public.p10_assert_admin();
 select jsonb_build_object(
 'booking_ready',g.booking_ready,'financial_ready',g.financial_ready,
 'drafts',coalesce((select jsonb_agg(to_jsonb(d) order by d.updated_at desc) from (select id,customer_id,revision,payload,approved_contract_id,updated_at from public.p10_contract_drafts where actor_id=auth.uid() order by updated_at desc limit 200) d),'[]'::jsonb),
 'contracts',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from (select c.id,c.contract_number,c.customer_id,c.contract_type,c.start_date,c.end_date,c.contract_value,c.status,c.created_at,(select count(*) from public.p10_contract_sessions s where s.contract_id=c.id) session_count from public.customer_contracts c where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) order by c.created_at desc limit 200) c),'[]'::jsonb)
 ) into result from public.p10_contract_release_gate g where singleton;
 return result;
end $$;
revoke all on function public.p10_contract_workspace() from public,anon;
grant execute on function public.p10_contract_workspace() to authenticated;
create function public.p10_contract_catalog() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform public.p10_assert_admin();
 return jsonb_build_object(
 'customers',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.customer_name,'neighborhood_id',c.neighborhood_id) order by c.customer_name) from public.customers c),'[]'::jsonb),
 'neighborhoods',coalesce((select jsonb_agg(jsonb_build_object('id',n.id,'name',n.name) order by n.name) from public.installation_neighborhoods n where n.is_active),'[]'::jsonb),
 'services',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'default_price',s.default_price) order by s.name) from public.installation_service_types s where s.is_active),'[]'::jsonb),
 'teams',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'car_id',t.appointment_car_id,'car_name',a.name) order by t.name) from public.installation_teams t join public.appointment_cars a on a.id=t.appointment_car_id where t.status not in ('غير نشطة','إجازة') and a.is_active),'[]'::jsonb));
end $$;
revoke all on function public.p10_contract_catalog() from public,anon;
grant execute on function public.p10_contract_catalog() to authenticated;
-- Candidate atomic booking path. Release gate intentionally FALSE and no public setter.
-- Must not be enabled until common normal/contract scheduling guard and credit execution regression pass.
-- Canonical appointment animal shape. Optional list; never silently drop an invalid row.
create function public.p10_normalize_animals(p_animals jsonb) returns jsonb language plpgsql immutable set search_path='' as $$
declare a jsonb; result jsonb:='[]'::jsonb; nm text; typ text; breed text; sz text; q integer;
begin
 if p_animals is null then return result;end if;
 if jsonb_typeof(p_animals) is distinct from 'array' or jsonb_array_length(p_animals)>100 then raise exception 'P10_INVALID_ANIMALS';end if;
 for a in select value from jsonb_array_elements(p_animals) loop
  if jsonb_typeof(a) is distinct from 'object' or a-'pet_name'-'pet_type'-'breed'-'pet_size'-'quantity'<>'{}'::jsonb
   or coalesce(a->>'quantity','') !~ '^[1-9][0-9]{0,2}$'
   or exists(select 1 from jsonb_each(a) e where e.key<>'quantity' and jsonb_typeof(e.value) not in ('string','null'))
   then raise exception 'P10_INVALID_ANIMAL_ROW';end if;
  nm:=trim(coalesce(a->>'pet_name',''));typ:=trim(coalesce(a->>'pet_type',''));breed:=nullif(trim(coalesce(a->>'breed','')),'');sz:=nullif(trim(coalesce(a->>'pet_size','')),'');q:=(a->>'quantity')::integer;
  if (nm='' and typ='') or length(nm)>120 or length(typ)>80 or length(breed)>120 or length(sz)>80 then raise exception 'P10_INVALID_ANIMAL_ROW';end if;
  result:=result||jsonb_build_array(jsonb_build_object('pet_name',nm,'pet_type',typ,'breed',breed,'pet_size',sz,'quantity',q));
 end loop;
 return result;
end $$;
revoke all on function public.p10_normalize_animals(jsonb) from public,anon,authenticated,service_role;
create function public.p10_read_appointment_animals(p_request uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('pet_name',coalesce(a.pet_name,''),'pet_type',coalesce(a.pet_type,''),'breed',a.breed,'pet_size',a.pet_size,'quantity',a.quantity) order by a.display_order,a.id),'[]'::jsonb) from public.installation_request_animals a where a.installation_request_id=p_request
$$;
revoke all on function public.p10_read_appointment_animals(uuid) from public,anon,authenticated,service_role;
create function public.p10_contract_approve(p_id uuid,p_revision bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.p10_contract_drafts%rowtype; p jsonb; s jsonb; a record; q record; c uuid; v uuid; n integer:=0; total numeric(14,2):=0; amount numeric; sd date; st time; tid uuid; car uuid; duration integer; first_date date; last_date date; ids jsonb:='[]'::jsonb;
begin
 perform public.p10_assert_admin();
 select * into d from public.p10_contract_drafts where id=p_id and actor_id=auth.uid() for update;
 if not found then raise exception 'P10_DRAFT_NOT_FOUND'; end if;
 if d.approved_contract_id is not null then
   return jsonb_build_object('contract_id',d.approved_contract_id,'session_count',(select count(*) from public.p10_contract_sessions where contract_id=d.approved_contract_id),'state','approved');
 end if;
 if not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) or to_regprocedure('public.p10_guard_shared_slot()') is null then raise exception 'P10_BOOKING_RELEASE_HOLD'; end if;
 if d.revision is distinct from p_revision then raise exception 'P10_STALE_DRAFT'; end if;
 if not public.has_screen_permission('installationRequestNew','add') or not public.has_screen_permission('installationSchedule','edit') then raise exception 'P10_PERMISSION_DENIED'; end if;
 p:=d.payload; first_date:=(p->>'start_date')::date;last_date:=(p->>'end_date')::date;
 if first_date is null or last_date is null or first_date>last_date or nullif(trim(p->>'name'),'') is null or length(p->>'name')>180
 or jsonb_typeof(p->'sessions') is distinct from 'array' or jsonb_array_length(p->'sessions') not between 1 and 120 then raise exception 'P10_INVALID_PLAN'; end if;
 -- Serializes approval; acquire slot locks in deterministic order before creating any appointment.
 perform pg_advisory_xact_lock(71002,1);
 perform pg_advisory_xact_lock(hashtextextended('P10_SLOT:'||x.sd::text||':'||x.st::text,0)) from (select distinct (l->>'date')::date sd,(l->>'time')::time st from jsonb_array_elements(p->'sessions') l order by 1,2) x;
 c:=gen_random_uuid();
 insert into public.customer_contracts(id,contract_number,customer_id,contract_type,start_date,end_date,contract_value,status,notes,created_by)
 values(c,'CTR-'||to_char(first_date,'YYYY')||'-'||upper(replace(c::text,'-','')),d.customer_id,p->>'name',first_date,last_date,0,'نشط',p->>'notes',auth.uid());
 for s in select value from jsonb_array_elements(p->'sessions') loop
   s:=jsonb_set(s,'{animals}',public.p10_normalize_animals(s->'animals'),true);
   n:=n+1;sd:=(s->>'date')::date;st:=(s->>'time')::time;tid:=(s->>'team_id')::uuid;car:=(s->>'car_id')::uuid;duration:=(s->>'duration')::integer;
   if sd is null or sd<first_date or sd>last_date or st is null or st not in (time '12:00',time '14:00',time '16:00',time '18:00',time '20:00',time '22:00') or duration is null or duration not between 1 and 120 or tid is null or car is null then raise exception 'P10_INVALID_SLOT'; end if;
   if not exists(select 1 from public.installation_teams t join public.appointment_cars ac on ac.id=car where t.id=tid and t.status not in ('إجازة','غير نشطة') and ac.is_active) then raise exception 'P10_UNIT_UNAVAILABLE'; end if;
   select * into a from public.installation_team_assignment_at(tid,sd);
   if not found or a.appointment_car_id is distinct from car or nullif(trim(a.groomer_name),'') is null then raise exception 'P10_ASSIGNMENT_CHANGED'; end if;
   if exists(select 1 from public.p10_contract_sessions x where x.contract_id=c and x.scheduled_date=sd and x.scheduled_time=st and (x.team_id=tid or x.car_id=car)) then raise exception 'P10_DUPLICATE_SLOT'; end if;
   if jsonb_typeof(s->'services') is distinct from 'array' or jsonb_array_length(s->'services') not between 1 and 100 then raise exception 'P10_INVALID_SERVICES'; end if;
   if exists(select 1 from jsonb_array_elements(s->'services') l where (l->>'unit_price')::numeric is null or (l->>'unit_price')::numeric<0 or (l->>'unit_price')::numeric<>round((l->>'unit_price')::numeric,2) or (l->>'quantity')::numeric is null or (l->>'quantity')::numeric not between 1 and 10000 or (l->>'quantity')::numeric<>trunc((l->>'quantity')::numeric) or nullif(l->>'service_type_id','') is null) then raise exception 'P10_INVALID_PRICE_OR_QUANTITY'; end if;
   if (select count(*) from jsonb_array_elements(s->'services'))<>(select count(distinct (l->>'service_type_id')::uuid) from jsonb_array_elements(s->'services') l) then raise exception 'P10_DUPLICATE_SERVICE'; end if;
   if (s->>'discount')::numeric is null or (s->>'discount')::numeric<0 or (s->>'expected_total')::numeric is null then raise exception 'P10_INVALID_TOTAL'; end if;
   select * into strict q from public.create_petatoe_appointment(d.customer_id,null::uuid,null::uuid,(p->>'neighborhood_id')::uuid,p->>'map_url',p->>'notes',s->'services',(s->>'discount')::numeric,'amount',(s->>'discount')::numeric,coalesce(s->'animals','[]'::jsonb),jsonb_build_object('amount_collected',0,'collection_status','غير محصل'));
   if public.p10_read_appointment_animals(q.id) is distinct from s->'animals' then raise exception 'P10_ANIMAL_READBACK';end if;
   select final_amount into strict amount from public.installation_requests where id=q.id;
   if amount is distinct from (s->>'expected_total')::numeric then raise exception 'P10_CANONICAL_TOTAL_MISMATCH'; end if;
   v:=public.schedule_installation_request_visit(q.id,sd,st,tid,a.groomer_name,'P10 contract session');
   if v is null or not exists(select 1 from public.installation_execution_visits ev where ev.id=v and ev.installation_request_id=q.id and ev.scheduled_date=sd and ev.scheduled_time=st and ev.installation_team_id=tid) then raise exception 'P10_BOOKING_READBACK'; end if;
   insert into public.p10_contract_sessions(contract_id,ordinal,request_id,initial_visit_id,scheduled_date,scheduled_time,team_id,car_id,duration_minutes,agreed_value,snapshot) values(c,n,q.id,v,sd,st,tid,car,duration,amount,s);
   ids:=ids||jsonb_build_array(jsonb_build_object('request_id',q.id,'visit_id',v,'ordinal',n));total:=total+amount;
 end loop;
 if total is distinct from (p->>'expected_total')::numeric then raise exception 'P10_CONTRACT_TOTAL_MISMATCH'; end if;
 update public.customer_contracts set contract_value=total where id=c;
 update public.p10_contract_drafts set approved_contract_id=c,revision=revision+1,updated_at=now() where id=d.id;
 insert into public.p10_contract_events(contract_id,actor_id,event_type,evidence) values(c,auth.uid(),'approved',jsonb_build_object('session_count',n,'links',ids,'receipt_count',0));
 return jsonb_build_object('contract_id',c,'session_count',n,'links',ids,'state','approved','receipt_count',0);
end $$;
revoke all on function public.p10_contract_approve(uuid,bigint) from public,anon;
grant execute on function public.p10_contract_approve(uuid,bigint) to authenticated;
commit;
