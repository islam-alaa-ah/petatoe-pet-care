-- P10.02 candidate: value amendments only for unstarted, locally unpaid contracts.
-- No refund, invoice, tax document or remote dispatch. Separate gate stays false.
begin;
create table public.p10_value_amend_gate(singleton boolean primary key default true check(singleton),ready boolean not null default false);
insert into public.p10_value_amend_gate values(true,false);
alter table public.p10_value_amend_gate enable row level security;
revoke all on public.p10_value_amend_gate from public,anon,authenticated,service_role;
create function public.p10_value_amend_eligible(p_contract uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.customer_contracts c where c.id=p_contract and c.status='نشط')
 and exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract)
 and not exists(select 1 from public.p10_contract_operational_holds h where h.contract_id=p_contract)
 and not exists(select 1 from public.p10_contract_receipt_evidence r where r.contract_id=p_contract)
 and not exists(select 1 from public.p10_contract_due_plan d where d.contract_id=p_contract)
 and not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract and
  (not public.p10_session_unstarted(s.request_id) or (select count(*) from public.installation_execution_visits v where v.installation_request_id=s.request_id)<>1
   or exists(select 1 from public.daftra_invoice_issue_requests q where q.request_id=s.request_id)
   or exists(select 1 from public.installation_collection_receipt_evidence e where e.request_id=s.request_id)
   or exists(select 1 from public.installation_execution_visit_services v where v.visit_id=s.initial_visit_id and coalesce(v.executed_quantity,0)<>0)))
$$;
revoke all on function public.p10_value_amend_eligible(uuid) from public,anon,authenticated,service_role;
create function public.p10_contract_value_amend_read(p_contract uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform public.p10_assert_admin();
 if not exists(select 1 from public.p10_contract_sessions where contract_id=p_contract) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 return jsonb_build_object('contract_id',p_contract,'eligible',public.p10_value_amend_eligible(p_contract),'ready',exists(select 1 from public.p10_value_amend_gate where singleton and ready) and exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) and exists(select 1 from public.p10_contract_operational_gate where singleton and ready));
end $$;
revoke all on function public.p10_contract_value_amend_read(uuid) from public,anon,authenticated,service_role;
grant execute on function public.p10_contract_value_amend_read(uuid) to authenticated;
create function public.p10_contract_value_amend(p_op uuid,p_contract uuid,p_input jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare prior public.p10_contract_changes%rowtype;c public.customer_contracts%rowtype;rev public.p10_contract_settlement_reviews%rowtype;
 s public.p10_contract_sessions%rowtype;req public.installation_requests%rowtype;item jsonb;l jsonb;rows jsonb;animals jsonb;services jsonb;actual jsonb;detail_now jsonb;seen uuid[]:='{}';sid uuid;net numeric;discount numeric;amount numeric;gross_requested numeric;total numeric;old_value numeric;updated record;changes jsonb:='[]'::jsonb;result jsonb;
begin
 perform public.p10_assert_admin();
 if public.has_screen_permission('contractsSettlements','edit') is distinct from true or public.has_screen_permission('installationRequests','edit') is distinct from true then raise exception 'P10_AMEND_DENIED' using errcode='42501';end if;
 if p_op is null or p_contract is null or jsonb_typeof(p_input) is distinct from 'object' or octet_length(p_input::text)>262144 or p_input-'review_id'-'rows'-'expected_total'<>'{}'::jsonb then raise exception 'P10_VALUE_AMEND_INPUT';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_VALUE_AMEND:'||p_op::text,0));
 select * into prior from public.p10_contract_changes where operation_id=p_op;
 if found then
  if prior.actor_id<>auth.uid() or prior.contract_id<>p_contract or prior.kind<>'value_amended' or prior.input<>p_input then raise exception 'P10_AMEND_REPLAY_CONFLICT';end if;
  return prior.result;
 end if;
 if not exists(select 1 from public.p10_value_amend_gate where singleton and ready) or not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) or not exists(select 1 from public.p10_contract_operational_gate where singleton and ready) then raise exception 'P10_VALUE_AMEND_RELEASE_HOLD';end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 perform 1 from public.installation_requests r join public.p10_contract_sessions cs on cs.request_id=r.id where cs.contract_id=c.id order by r.id for update of r;
 perform 1 from public.installation_execution_visits v join public.p10_contract_sessions cs on cs.request_id=v.installation_request_id where cs.contract_id=c.id order by v.id for update of v;
 if not public.p10_value_amend_eligible(c.id) then raise exception 'P10_VALUE_AMEND_FINANCIAL_OR_EXECUTION_REVIEW';end if;
 select * into rev from public.p10_contract_settlement_reviews where id=(p_input->>'review_id')::uuid and contract_id=c.id and kind='amend' and withdrawn_at is null and resolved_at is null for update;
 if not found then raise exception 'P10_AMEND_REVIEW_REQUIRED';end if;
 detail_now:=public.p10_contract_detail(c.id);
 if detail_now->'sessions' is distinct from rev.snapshot->'sessions' or detail_now->'contract' is distinct from rev.snapshot->'contract' or detail_now->'invoices' is distinct from rev.snapshot->'invoices' or detail_now->'due_plan' is distinct from rev.snapshot->'due_plan' then raise exception 'P10_REVIEW_SNAPSHOT_STALE';end if;
 rows:=p_input->'rows';old_value:=c.contract_value;
 if jsonb_typeof(rows) is distinct from 'array' or jsonb_array_length(rows) not between 1 and 60 or coalesce(p_input->>'expected_total','') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception 'P10_VALUE_AMEND_INPUT';end if;
 for item in select value from jsonb_array_elements(rows) loop
  if jsonb_typeof(item) is distinct from 'object' or item-'session_id'-'services'-'discount'-'animals'-'expected_total'<>'{}'::jsonb then raise exception 'P10_VALUE_AMEND_INPUT';end if;
  sid:=(item->>'session_id')::uuid;
  if sid is null or sid=any(seen) then raise exception 'P10_AMEND_DUPLICATE_SESSION';end if;seen:=array_append(seen,sid);
  select * into s from public.p10_contract_sessions where id=sid and contract_id=c.id for update;
  if not found then raise exception 'P10_SESSION_NOT_FOUND';end if;
  select * into strict req from public.installation_requests where id=s.request_id;
  if req.customer_id is distinct from c.customer_id or req.quotation_id is not null or req.priority is distinct from 'عادية' or req.customer_order_number is not null or req.final_amount is distinct from s.agreed_value or not exists(select 1 from public.installation_neighborhoods n where n.id=req.neighborhood_id and n.is_active and n.name=req.installation_address) then raise exception 'P10_APPOINTMENT_BASELINE_CHANGED';end if;
  if not public.p10_session_unstarted(s.request_id) then raise exception 'P10_SESSION_STARTED_OR_COMPLEX';end if;
  services:=item->'services';animals:=public.p10_normalize_animals(item->'animals');
  if jsonb_typeof(services) is distinct from 'array' or jsonb_array_length(services) not between 1 and 100 or coalesce(item->>'discount','') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or coalesce(item->>'expected_total','') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then raise exception 'P10_VALUE_AMEND_INPUT';end if;
  net:=0;gross_requested:=0;
  for l in select value from jsonb_array_elements(services) loop
   if jsonb_typeof(l) is distinct from 'object' or l-'service_type_id'-'quantity'-'unit_price'-'gross_price'<>'{}'::jsonb or not exists(select 1 from public.installation_service_types x where x.id=(l->>'service_type_id')::uuid and x.is_active)
    or coalesce(l->>'quantity','') !~ '^[1-9][0-9]{0,4}$' or (l->>'quantity')::numeric>10000 or coalesce(l->>'unit_price','') !~ '^[0-9]{1,8}(\.[0-9]{1,2})?$' or (l->>'unit_price')::numeric>10000000 then raise exception 'P10_INVALID_PRICE_OR_QUANTITY';end if;
   if l ? 'gross_price' and (coalesce(l->>'gross_price','') !~ '^[0-9]{1,8}(\.[0-9]{1,4})?$' or round((l->>'gross_price')::numeric*(l->>'quantity')::integer,2)<>round((l->>'unit_price')::numeric*1.15*(l->>'quantity')::integer,2)) then raise exception 'P10_GROSS_PRICE_MISMATCH';end if;
   net:=net+(l->>'unit_price')::numeric*(l->>'quantity')::integer;
   gross_requested:=gross_requested+coalesce((l->>'gross_price')::numeric,(l->>'unit_price')::numeric*1.15)*(l->>'quantity')::integer;
  end loop;
  if (select count(*) from jsonb_array_elements(services))<>(select count(distinct (x->>'service_type_id')::uuid) from jsonb_array_elements(services) x) or round(gross_requested,2)<>net+round(net*.15,2) then raise exception 'P10_VALUE_SERVICE_TOTAL_MISMATCH';end if;
  discount:=(item->>'discount')::numeric;amount:=net+round(net*.15,2)-discount;
  if amount<0 or amount is distinct from (item->>'expected_total')::numeric then raise exception 'P10_VALUE_SESSION_TOTAL_MISMATCH';end if;
  -- Canonical engine rebuilds request service allocations; preserve request and initial visit.
  select * into strict updated from public.update_petatoe_appointment(req.id,req.customer_id,null::uuid,req.representative_id,req.neighborhood_id,req.customer_map_url,req.notes,services,discount,'amount',discount,animals,jsonb_build_object('amount_collected',0,'collection_status','غير محصل'));
  if updated.id is distinct from req.id or not exists(select 1 from public.installation_requests r where r.id=req.id and r.final_amount=amount and r.customer_id=req.customer_id and r.representative_id is not distinct from req.representative_id and r.quotation_id is null and r.scheduled_date is not distinct from req.scheduled_date and r.scheduled_time is not distinct from req.scheduled_time and r.installation_team_id is not distinct from req.installation_team_id and r.status=req.status) or not exists(select 1 from public.installation_execution_visits v where v.id=s.initial_visit_id and v.installation_request_id=req.id and v.scheduled_date=s.scheduled_date and v.scheduled_time=s.scheduled_time and v.installation_team_id=s.team_id) or public.p10_read_appointment_animals(req.id) is distinct from animals then raise exception 'P10_VALUE_AMEND_READBACK';end if;
  select coalesce(jsonb_agg(jsonb_build_object('service_type_id',rs.service_type_id,'quantity',rs.quantity,'unit_price',rs.unit_price) order by rs.service_type_id),'[]'::jsonb) into actual from public.installation_request_services rs where rs.installation_request_id=req.id;
  if actual is distinct from (select jsonb_agg(jsonb_build_object('service_type_id',(x->>'service_type_id')::uuid,'quantity',(x->>'quantity')::integer,'unit_price',(x->>'unit_price')::numeric) order by (x->>'service_type_id')::uuid) from jsonb_array_elements(services) x) or exists(select 1 from public.installation_request_services rs where rs.installation_request_id=req.id and (select coalesce(sum(v.scheduled_quantity),0) from public.installation_execution_visit_services v where v.visit_id=s.initial_visit_id and v.request_service_id=rs.id and coalesce(v.executed_quantity,0)=0)<>rs.quantity) then raise exception 'P10_VALUE_ALLOCATION_READBACK';end if;
  update public.p10_contract_sessions set agreed_value=amount,snapshot=snapshot||jsonb_build_object('services',services,'animals',animals,'discount',discount,'expected_total',amount) where id=s.id;
  changes:=changes||jsonb_build_array(jsonb_build_object('session_id',s.id,'old_snapshot',s.snapshot,'old_value',s.agreed_value,'new_value',amount,'request_id',req.id,'visit_id',s.initial_visit_id));
 end loop;
 select sum(agreed_value) into total from public.p10_contract_sessions where contract_id=c.id;
 if total is distinct from (p_input->>'expected_total')::numeric then raise exception 'P10_CONTRACT_TOTAL_MISMATCH';end if;
 update public.customer_contracts set contract_value=total,updated_at=now() where id=c.id;
 update public.p10_contract_settlement_reviews set resolved_at=now(),resolved_by=auth.uid(),resolution='value_amended' where id=rev.id;
 result:=jsonb_build_object('state','value_amended','old_value',old_value,'new_value',total,'changes',changes,'remote_writes',false,'refund_created',false);
 insert into public.p10_contract_changes(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),'value_amended',p_input,result);
 return result;
end $$;
revoke all on function public.p10_contract_value_amend(uuid,uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.p10_contract_value_amend(uuid,uuid,jsonb) to authenticated;
commit;
