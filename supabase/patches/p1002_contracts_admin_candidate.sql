-- P10.02 administration candidate. Disposable/staging only until release.
begin;
create table public.p10_contract_templates(
 id uuid primary key,name text not null check(length(name) between 1 and 180),
 duration_days integer not null check(duration_days between 1 and 3660),
 revision bigint not null default 1 check(revision>0),sessions jsonb not null,
 archived boolean not null default false,actor_id uuid not null references auth.users(id),updated_at timestamptz not null default now()
);
create table public.p10_contract_template_versions(
 template_id uuid not null references public.p10_contract_templates(id) on delete restrict,
 revision bigint not null,evidence jsonb not null,actor_id uuid not null references auth.users(id),
 created_at timestamptz not null default now(),primary key(template_id,revision)
);
alter table public.p10_contract_templates enable row level security;
alter table public.p10_contract_template_versions enable row level security;
revoke all on public.p10_contract_templates,public.p10_contract_template_versions from public,anon,authenticated;
create function public.p10_contract_template_save(p_id uuid,p_revision bigint,p_name text,p_days integer,p_sessions jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t public.p10_contract_templates%rowtype;s jsonb;l jsonb;clean jsonb:='[]'::jsonb;lines jsonb;n integer;net numeric;discount numeric;
begin
 perform public.p10_assert_admin();
 if p_id is null or p_name is null or length(trim(p_name)) not between 1 and 180 or p_days is null or p_days not between 1 and 3660 or jsonb_typeof(p_sessions) is distinct from 'array' or jsonb_array_length(p_sessions) not between 1 and 120 or octet_length(p_sessions::text)>262144 then raise exception 'P10_INVALID_TEMPLATE';end if;
 for s in select value from jsonb_array_elements(p_sessions) loop
  n:=(s->>'duration')::integer;discount:=(s->>'discount')::numeric;net:=0;lines:='[]'::jsonb;
  if n is null or n not between 1 and 120 or discount is null or discount<0 or discount<>round(discount,2) or jsonb_typeof(s->'services') is distinct from 'array' or jsonb_array_length(s->'services') not between 1 and 100 then raise exception 'P10_INVALID_TEMPLATE_SESSION';end if;
  for l in select value from jsonb_array_elements(s->'services') loop
   if not exists(select 1 from public.installation_service_types where id=(l->>'service_type_id')::uuid and is_active)
    or (l->>'quantity')::numeric is null or (l->>'quantity')::numeric not between 1 and 10000 or (l->>'quantity')::numeric<>trunc((l->>'quantity')::numeric)
    or (l->>'unit_price')::numeric is null or (l->>'unit_price')::numeric not between 0 and 10000000 or (l->>'unit_price')::numeric<>round((l->>'unit_price')::numeric,2)
    or exists(select 1 from jsonb_array_elements(lines) a where a->>'service_type_id'=l->>'service_type_id') then raise exception 'P10_INVALID_TEMPLATE_SERVICE';end if;
   net:=net+(l->>'unit_price')::numeric*(l->>'quantity')::numeric;
   lines:=lines||jsonb_build_array(jsonb_build_object('service_type_id',(l->>'service_type_id')::uuid,'quantity',(l->>'quantity')::integer,'unit_price',to_char((l->>'unit_price')::numeric,'FM999999999999990.00')));
  end loop;
  if discount>net+round(net*.15,2) then raise exception 'P10_INVALID_TEMPLATE_DISCOUNT';end if;
  clean:=clean||jsonb_build_array(jsonb_build_object('duration',n,'discount',to_char(discount,'FM999999999999990.00'),'services',lines));
 end loop;
 -- Explicit allowlist excludes customer data, pets, payments and bookings.
 select * into t from public.p10_contract_templates where id=p_id for update;
 if found then
  if t.archived then raise exception 'P10_TEMPLATE_ARCHIVED';end if;
  if t.name=trim(p_name) and t.duration_days=p_days and t.sessions=clean then return to_jsonb(t);end if;
  if t.revision is distinct from p_revision then raise exception 'P10_TEMPLATE_STALE';end if;
  update public.p10_contract_templates set name=trim(p_name),duration_days=p_days,sessions=clean,revision=revision+1,updated_at=now(),actor_id=auth.uid() where id=p_id returning * into t;
 else
  if coalesce(p_revision,0)<>0 then raise exception 'P10_TEMPLATE_STALE';end if;
  insert into public.p10_contract_templates(id,name,duration_days,sessions,actor_id) values(p_id,trim(p_name),p_days,clean,auth.uid()) returning * into t;
 end if;
 insert into public.p10_contract_template_versions(template_id,revision,evidence,actor_id) values(t.id,t.revision,to_jsonb(t),auth.uid());
 return to_jsonb(t);
end $$;
revoke all on function public.p10_contract_template_save(uuid,bigint,text,integer,jsonb) from public,anon;
grant execute on function public.p10_contract_template_save(uuid,bigint,text,integer,jsonb) to authenticated;
create function public.p10_contract_template_archive(p_id uuid,p_revision bigint) returns jsonb language plpgsql security definer set search_path='' as $$
declare t public.p10_contract_templates%rowtype;
begin
 perform public.p10_assert_admin();select * into t from public.p10_contract_templates where id=p_id for update;
 if not found then raise exception 'P10_TEMPLATE_MISSING';end if;
 if t.archived then return to_jsonb(t);end if;
 if t.revision is distinct from p_revision then raise exception 'P10_TEMPLATE_STALE';end if;
 update public.p10_contract_templates set archived=true,revision=revision+1,actor_id=auth.uid(),updated_at=now() where id=p_id returning * into t;
 insert into public.p10_contract_template_versions(template_id,revision,evidence,actor_id) values(t.id,t.revision,to_jsonb(t),auth.uid());return to_jsonb(t);
end $$;
revoke all on function public.p10_contract_template_archive(uuid,bigint) from public,anon;
grant execute on function public.p10_contract_template_archive(uuid,bigint) to authenticated;
create function public.p10_contract_admin_read() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform public.p10_assert_admin();
 return jsonb_build_object(
 'templates',coalesce((select jsonb_agg(to_jsonb(t) order by t.updated_at desc) from (select * from public.p10_contract_templates order by updated_at desc limit 200) t),'[]'::jsonb),
 'sessions',coalesce((select jsonb_agg(to_jsonb(x) order by x.scheduled_date,x.scheduled_time,x.ordinal) from
 (select s.id,s.contract_id,c.contract_number,s.ordinal,s.request_id,r.status as request_status,s.agreed_value,s.payment_kind,
 r.scheduled_date,r.scheduled_time,r.installation_team_id as team_id,
 (select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'status',v.status,'date',v.scheduled_date,'time',v.scheduled_time) order by v.scheduled_date,v.scheduled_time),'[]'::jsonb) from public.installation_execution_visits v where v.installation_request_id=s.request_id) as visits
 from public.p10_contract_sessions s join public.customer_contracts c on c.id=s.contract_id join public.installation_requests r on r.id=s.request_id order by r.scheduled_date desc nulls last,r.scheduled_time desc nulls last limit 1000) x),'[]'::jsonb),
 'counts',jsonb_build_object('contracts',(select count(*) from public.customer_contracts c where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id)),
 'sessions',(select count(*) from public.p10_contract_sessions),
 'completed',(select count(*) from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where r.status='مكتمل'),
 'contracted_value',(select coalesce(sum(c.contract_value),0) from public.customer_contracts c where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id))));
end $$;
revoke all on function public.p10_contract_admin_read() from public,anon;
grant execute on function public.p10_contract_admin_read() to authenticated;
commit;
