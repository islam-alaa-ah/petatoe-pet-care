-- P10.02 candidate. Apply only to disposable/staging DB until full ordinary appointment regression.
begin;
-- Existing active visit duplicates must be resolved through existing business flow, never deleted here.
do $$ begin
 if exists(select 1 from public.installation_execution_visits where scheduled_date is not null and scheduled_time is not null and installation_team_id is not null and status in ('بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد') group by scheduled_date,scheduled_time,installation_team_id having count(*)>1) then raise exception 'P10_EXISTING_SLOT_CONFLICT'; end if;
end $$;
create unique index p10_active_visit_team_slot_unique on public.installation_execution_visits(scheduled_date,scheduled_time,installation_team_id)
 where scheduled_date is not null and scheduled_time is not null and installation_team_id is not null and status in ('بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد');
create function public.p10_guard_shared_slot() returns trigger language plpgsql security definer set search_path='' as $$
declare rid uuid; sd date; st time; tid uuid; before_row jsonb; after_row jsonb; active boolean; old_active boolean; a jsonb; b jsonb; other record; g text; other_g text;
begin
 if not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) then return new;end if;
 after_row:=to_jsonb(new);
 if tg_table_name='installation_requests' then
  rid:=new.id;active:=coalesce(new.status,'') not in ('ملغي','ملغاة','مكتمل');
  if tg_op='UPDATE' then old_active:=coalesce(old.status,'') not in ('ملغي','ملغاة','مكتمل');end if;
 elsif tg_table_name='installation_execution_visits' then
  rid:=new.installation_request_id;active:=new.status in ('بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد');
  if tg_op='UPDATE' then old_active:=old.status in ('بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد');end if;
 else raise exception 'P10_UNEXPECTED_SLOT_TABLE';
 end if;
 sd:=new.scheduled_date;st:=new.scheduled_time;tid:=new.installation_team_id;
 if not active or sd is null or st is null or tid is null then return new;end if;
 if tg_op='UPDATE' and old_active and (old.scheduled_date,old.scheduled_time,old.installation_team_id) is not distinct from (sd,st,tid) then
  before_row:=to_jsonb(old);
  if coalesce(before_row->>'technician_name',before_row->>'assigned_technician_name','')=coalesce(after_row->>'technician_name',after_row->>'assigned_technician_name','') then return new;end if;
 end if;
 if current_setting('transaction_isolation')<>'read committed' then raise exception 'P10_SLOT_ISOLATION_HOLD' using errcode='40001';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_SLOT:'||sd::text||':'||st::text,0));
 select to_jsonb(x) into a from public.installation_team_assignment_at(tid,sd) x limit 1;
 if a is null or nullif(a->>'appointment_car_id','') is null then raise exception 'P10_SLOT_ASSIGNMENT_UNKNOWN';end if;
 g:=lower(regexp_replace(trim(coalesce(nullif(after_row->>'technician_name',''),nullif(after_row->>'assigned_technician_name',''),a->>'groomer_name','')),'\s+',' ','g'));
 for other in
  select r.id request_id,r.installation_team_id team,to_jsonb(r) data from public.installation_requests r
  where r.id<>rid and r.scheduled_date=sd and r.scheduled_time=st and r.installation_team_id is not null and coalesce(r.status,'') not in ('ملغي','ملغاة','مكتمل')
  union all
  select v.installation_request_id,v.installation_team_id,to_jsonb(v) from public.installation_execution_visits v
  where v.installation_request_id<>rid and v.scheduled_date=sd and v.scheduled_time=st and v.installation_team_id is not null and v.status in ('بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد')
 loop
  if other.team=tid then raise exception 'P10_SLOT_CONFLICT' using errcode='23505';end if;
  select to_jsonb(x) into b from public.installation_team_assignment_at(other.team,sd) x limit 1;
  if b is null or nullif(b->>'appointment_car_id','') is null then raise exception 'P10_OTHER_SLOT_ASSIGNMENT_UNKNOWN';end if;
  other_g:=lower(regexp_replace(trim(coalesce(nullif(other.data->>'technician_name',''),nullif(other.data->>'assigned_technician_name',''),b->>'groomer_name','')),'\s+',' ','g'));
  if a->>'appointment_car_id'=b->>'appointment_car_id'
   or (nullif(a->>'groomer_employee_id','') is not null and a->>'groomer_employee_id'=b->>'groomer_employee_id')
   or (g<>'' and g=other_g) then raise exception 'P10_SLOT_CONFLICT' using errcode='23505';end if;
 end loop;
 return new;
end $$;
revoke all on function public.p10_guard_shared_slot() from public,anon,authenticated;
create trigger p10_guard_request_slot before insert or update of scheduled_date,scheduled_time,installation_team_id,status,assigned_technician_name on public.installation_requests for each row execute function public.p10_guard_shared_slot();
create trigger p10_guard_visit_slot before insert or update of scheduled_date,scheduled_time,installation_team_id,status,technician_name on public.installation_execution_visits for each row execute function public.p10_guard_shared_slot();
commit;
