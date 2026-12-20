-- P10 only: synthetic, disposable PostgreSQL fixture. Never run on production.
create role anon nologin;
create role authenticated nologin;
create schema auth;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('p10.actor',true),'')::uuid$$;
create type public.app_role as enum ('super_admin','viewer');
create table public.user_profiles(id uuid primary key,is_active boolean not null,role public.app_role not null);
create function public.current_user_role() returns public.app_role language sql stable as $$select role from public.user_profiles where id=auth.uid()$$;
create function public.has_screen_permission(text,text) returns boolean language sql stable as $$select coalesce(public.current_user_role()='super_admin' or ($1='installationExecution' and $2='view' and current_setting('p10.allow_scoped_view',true)='yes') or ($1='contractsSessions' and $2='view' and current_setting('p10.allow_contract_calendar',true)='yes'),false)$$;
create table public.installation_neighborhoods(id uuid primary key,name text,is_active boolean);
create table public.customers(id uuid primary key,customer_name text,neighborhood_id uuid);
create table public.customer_contracts(id uuid primary key,contract_number text unique,customer_id uuid references public.customers,contract_type text,start_date date,end_date date,contract_value numeric,status text,notes text,created_by uuid,created_at timestamptz default now());
create table public.installation_service_types(id uuid primary key,name text,default_price numeric,is_active boolean);
create table public.appointment_cars(id uuid primary key,name text,is_active boolean);
create table public.installation_teams(id uuid primary key,name text,status text,appointment_car_id uuid references public.appointment_cars);
create table public.installation_requests(id uuid primary key,customer_id uuid references public.customers,final_amount numeric,amount_collected numeric,quotation_id uuid,representative_id uuid,scheduled_date date,scheduled_time time,installation_team_id uuid,status text default 'جديد',assigned_technician_name text);
create table public.installation_execution_visits(id uuid primary key,installation_request_id uuid references public.installation_requests,scheduled_date date,scheduled_time time,installation_team_id uuid references public.installation_teams,status text default 'مجدولة',technician_name text,unique(scheduled_date,scheduled_time,installation_team_id));
create function public.resolve_installation_request_representative(p_customer_id uuid,p_rep uuid) returns uuid language plpgsql as $$begin if not exists(select 1 from public.customers where id=p_customer_id) then raise exception 'FIXTURE_CUSTOMER';end if;return null;end$$;
create function public.installation_team_assignment_at(p_team_id uuid,p_date date) returns table(appointment_car_id uuid,groomer_name text) language sql as $$select t.appointment_car_id,'Test Groomer' from public.installation_teams t where t.id=p_team_id$$;
create function public.create_petatoe_appointment(p_customer_id uuid,p_contract_id uuid,p_rep uuid,p_area uuid,p_map text,p_notes text,p_services jsonb,p_discount numeric,p_discount_type text,p_discount_value numeric,p_animals jsonb,p_collection jsonb) returns table(id uuid,request_number text) language plpgsql as $$
declare v uuid:=gen_random_uuid();net numeric;
begin
 select sum((l->>'unit_price')::numeric*(l->>'quantity')::integer) into net from jsonb_array_elements(p_services) l;
 insert into public.installation_requests(id,customer_id,final_amount,amount_collected,quotation_id) values(v,p_customer_id,round(net+round(net*.15,2)-p_discount,2),(p_collection->>'amount_collected')::numeric,p_contract_id);
 return query select v,'FIXTURE-'||v::text;
end$$;
create function public.schedule_installation_request_visit(p_request_id uuid,p_scheduled_date date,p_scheduled_time time,p_team_id uuid,p_technician_name text,p_assignment_notes text) returns uuid language plpgsql as $$
declare v uuid:=gen_random_uuid();begin insert into public.installation_execution_visits(id,installation_request_id,scheduled_date,scheduled_time,installation_team_id,technician_name) values(v,p_request_id,p_scheduled_date,p_scheduled_time,p_team_id,p_technician_name);update public.installation_requests set scheduled_date=p_scheduled_date,scheduled_time=p_scheduled_time,installation_team_id=p_team_id,status='مسند',assigned_technician_name=p_technician_name where id=p_request_id;return v;end$$;
insert into auth.users values('10000000-0000-4000-8000-000000000001'),('10000000-0000-4000-8000-000000000002');
insert into public.user_profiles values('10000000-0000-4000-8000-000000000001',true,'super_admin'),('10000000-0000-4000-8000-000000000002',true,'viewer');
insert into public.installation_neighborhoods values('20000000-0000-4000-8000-000000000001','Fixture area',true);
insert into public.customers values('30000000-0000-4000-8000-000000000001','Fixture customer','20000000-0000-4000-8000-000000000001');
insert into public.installation_service_types values('40000000-0000-4000-8000-000000000001','Fixture service',100,true);
insert into public.appointment_cars values('50000000-0000-4000-8000-000000000001','Fixture car',true);
insert into public.installation_teams values('60000000-0000-4000-8000-000000000001','Fixture team','متاحة','50000000-0000-4000-8000-000000000001');

alter table public.installation_requests add column selected_for_execution_at timestamptz,add column on_route_at timestamptz,add column map_opened_at timestamptz,add column arrived_at timestamptz,add column started_at timestamptz,add column completed_at timestamptz;
alter table public.installation_execution_visits add column selected_for_execution_at timestamptz,add column on_route_at timestamptz,add column map_opened_at timestamptz,add column arrived_at timestamptz,add column started_at timestamptz,add column completed_at timestamptz;
alter table public.customer_contracts add column updated_at timestamptz default now();
create table public.sales_invoices(id uuid primary key default gen_random_uuid(),installation_request_id uuid,invoice_number text,invoice_date date,final_amount numeric,status text);
create table public.installation_request_collection(installation_request_id uuid primary key,amount_collected numeric,invoice_number text);
-- Model canonical reschedule reusing an existing visit.
create or replace function public.schedule_installation_request_visit(p_request_id uuid,p_scheduled_date date,p_scheduled_time time,p_team_id uuid,p_technician_name text,p_assignment_notes text) returns uuid language plpgsql as $$
declare v uuid;
begin
 select id into v from public.installation_execution_visits where installation_request_id=p_request_id limit 1;
 if v is null then v:=gen_random_uuid();insert into public.installation_execution_visits(id,installation_request_id,scheduled_date,scheduled_time,installation_team_id,technician_name) values(v,p_request_id,p_scheduled_date,p_scheduled_time,p_team_id,p_technician_name);
 else update public.installation_execution_visits set scheduled_date=p_scheduled_date,scheduled_time=p_scheduled_time,installation_team_id=p_team_id,technician_name=p_technician_name where id=v;end if;
 update public.installation_requests set scheduled_date=p_scheduled_date,scheduled_time=p_scheduled_time,installation_team_id=p_team_id,status='مسند',assigned_technician_name=p_technician_name where id=p_request_id;return v;
end $$;

create function public.can_access_installation_request_scope(uuid,uuid) returns boolean language sql stable as $$select public.current_user_role()='super_admin' or ($2 is not null and $2::text=current_setting('p10.allowed_team',true))$$;

-- P10 isolated fixture, not production data.
create role service_role nologin;
create table public.daftra_customer_links(crm_id uuid primary key references public.customers(id),daftra_id bigint not null unique,branch_id integer not null);

-- P10 candidate fixture additions (isolated, no production rows).
alter table public.installation_request_collection add column payment_method text,add column collection_reference text,add column collection_status text default 'غير محصل',add column collected_at timestamptz;
alter table public.sales_invoices add column is_without_invoice boolean default false;
create table public.installation_collection_events(event_id bigint generated always as identity primary key,request_id uuid,old_amount numeric,new_amount numeric,new_method text);
create table public.installation_collection_receipt_evidence(event_id bigint primary key,request_id uuid,amount numeric);
create table public.daftra_invoice_issue_requests(id uuid primary key default gen_random_uuid(),request_id uuid,anchor_visit_id uuid,visit_ids uuid[],snapshot jsonb,status text default 'awaiting_issue');

-- Synthetic P09 later-collection port and ledger, not production implementation.
create schema petatoe_p0913;
create table petatoe_p0913.later_collection_receipts(id uuid primary key default gen_random_uuid(),issue uuid not null references public.daftra_invoice_issue_requests(id),amount numeric);
create function public.daftra_p0928_later_collection_port(p_actor uuid,p_issue uuid,p_revision bigint,p_action text,p_payload jsonb default null) returns jsonb language plpgsql security definer set search_path='' as $$begin if p_action='claim' then insert into petatoe_p0913.later_collection_receipts(issue,amount) values(p_issue,1);end if;return jsonb_build_object('canSend',true,'action',p_action);end$$;
revoke all on function public.daftra_p0928_later_collection_port(uuid,uuid,bigint,text,jsonb) from public,anon,authenticated;
grant execute on function public.daftra_p0928_later_collection_port(uuid,uuid,bigint,text,jsonb) to service_role;

create table public.app_screens(screen_key text primary key,screen_name text,group_name text,display_order integer,is_active boolean,created_at timestamptz default now());
create table public.role_screen_permissions(role public.app_role,screen_key text references public.app_screens,can_view boolean default false,primary key(role,screen_key));

-- Synthetic shape for canonical animal and service-update tests, not production data.
alter table public.installation_requests add column neighborhood_id uuid,add column customer_map_url text,add column notes text,add column priority text default 'عادية',add column customer_order_number text,add column installation_address text;
create table public.installation_request_animals(id uuid primary key default gen_random_uuid(),installation_request_id uuid references public.installation_requests(id) on delete cascade,pet_name text,pet_type text,breed text,pet_size text,quantity integer,display_order integer);
create table public.installation_request_services(id uuid primary key default gen_random_uuid(),installation_request_id uuid references public.installation_requests(id) on delete cascade,service_type_id uuid references public.installation_service_types(id),quantity integer,unit_price numeric);
create table public.installation_execution_visit_services(id uuid primary key default gen_random_uuid(),visit_id uuid references public.installation_execution_visits(id) on delete cascade,request_service_id uuid references public.installation_request_services(id) on delete cascade,scheduled_quantity numeric,executed_quantity numeric);
create or replace function public.create_petatoe_appointment(p_customer_id uuid,p_contract_id uuid,p_rep uuid,p_area uuid,p_map text,p_notes text,p_services jsonb,p_discount numeric,p_discount_type text,p_discount_value numeric,p_animals jsonb,p_collection jsonb) returns table(id uuid,request_number text) language plpgsql as $$
declare v uuid:=gen_random_uuid();net numeric;
begin
 select sum((l->>'unit_price')::numeric*(l->>'quantity')::integer) into net from jsonb_array_elements(p_services) l;
 insert into public.installation_requests(id,customer_id,final_amount,amount_collected,quotation_id,neighborhood_id,customer_map_url,notes,installation_address) values(v,p_customer_id,round(net+round(net*.15,2)-p_discount,2),(p_collection->>'amount_collected')::numeric,p_contract_id,p_area,p_map,p_notes,(select n.name from public.installation_neighborhoods n where n.id=p_area));
 insert into public.installation_request_animals(installation_request_id,pet_name,pet_type,breed,pet_size,quantity,display_order) select v,x.value->>'pet_name',x.value->>'pet_type',x.value->>'breed',x.value->>'pet_size',(x.value->>'quantity')::integer,x.ordinality from jsonb_array_elements(coalesce(p_animals,'[]')) with ordinality x;
 insert into public.installation_request_services(installation_request_id,service_type_id,quantity,unit_price) select v,(x->>'service_type_id')::uuid,(x->>'quantity')::integer,(x->>'unit_price')::numeric from jsonb_array_elements(p_services) x;
 return query select v,'FIXTURE-'||v::text;
end $$;
create function public.update_petatoe_appointment(p_request_id uuid,p_customer_id uuid,p_contract_id uuid,p_rep uuid,p_area uuid,p_map text,p_notes text,p_services jsonb,p_discount numeric,p_discount_type text,p_discount_value numeric,p_animals jsonb,p_collection jsonb) returns table(id uuid,request_number text) language plpgsql as $$
declare net numeric;
begin
 select sum((l->>'unit_price')::numeric*(l->>'quantity')::integer) into net from jsonb_array_elements(p_services) l;
 update public.installation_requests r set final_amount=round(net+round(net*.15,2)-p_discount,2) where r.id=p_request_id;
 delete from public.installation_request_animals where installation_request_id=p_request_id;
 insert into public.installation_request_animals(installation_request_id,pet_name,pet_type,breed,pet_size,quantity,display_order) select p_request_id,x.value->>'pet_name',x.value->>'pet_type',x.value->>'breed',x.value->>'pet_size',(x.value->>'quantity')::integer,x.ordinality from jsonb_array_elements(p_animals) with ordinality x;
 delete from public.installation_request_services where installation_request_id=p_request_id;
 insert into public.installation_request_services(installation_request_id,service_type_id,quantity,unit_price) select p_request_id,(x->>'service_type_id')::uuid,(x->>'quantity')::integer,(x->>'unit_price')::numeric from jsonb_array_elements(p_services) x;
 insert into public.installation_execution_visit_services(visit_id,request_service_id,scheduled_quantity) select v.id,s.id,s.quantity from public.installation_execution_visits v join public.installation_request_services s on s.installation_request_id=v.installation_request_id where v.installation_request_id=p_request_id;
 return query select p_request_id,'FIXTURE-'||p_request_id::text;
end $$;

-- Synthetic P09 builder and proven-known-doc port for description regression; not production functions.
create table public.daftra_p0906_operation_ledger(id uuid primary key default gen_random_uuid(),remote_id bigint,state text,plan jsonb);
create function petatoe_p0913.build_collection_plan(p_issue uuid,p_request uuid,p_visit uuid,p_visits uuid[],s jsonb,p_hash text) returns jsonb language plpgsql stable set search_path='' as $$
begin
 return jsonb_build_object('requestId',p_request,'anchorVisitId',p_visit,'issueRequestId',p_issue,'snapshotSha256',p_hash,'intent',jsonb_build_object('roundingContract','EXPANDED_COLLECTION_V4','reference','PETATOE-'||repeat('a',64),'gross',s->>'gross','collected',s->>'collected','outstanding',s->>'outstanding'),'paymentEvents',s->'paymentEvents');
end $$;
revoke all on function petatoe_p0913.build_collection_plan(uuid,uuid,uuid,uuid[],jsonb,text) from public,anon,authenticated,service_role;
create function public.daftra_p0930_known_customer_documents(p_actor uuid,p_issue uuid,p_revision bigint) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from public.user_profiles x where x.id=p_actor and x.is_active and x.role='super_admin') then raise exception 'P0930_DENIED' using errcode='42501';end if;
 return jsonb_build_object('invoices',coalesce((select jsonb_agg(jsonb_build_object('id',l.remote_id::text,'reference',l.plan#>>'{intent,reference}')) from public.daftra_p0906_operation_ledger l where l.state='complete'),'[]'::jsonb),'payments','[]'::jsonb);
end $$;
revoke all on function public.daftra_p0930_known_customer_documents(uuid,uuid,bigint) from public,anon,authenticated,service_role;
grant execute on function public.daftra_p0930_known_customer_documents(uuid,uuid,bigint) to service_role;
