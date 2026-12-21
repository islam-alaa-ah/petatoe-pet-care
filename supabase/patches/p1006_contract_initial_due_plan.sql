-- Initial installments are planned dues, not money received. Legacy plans retain their prior edit semantics.
CREATE OR REPLACE FUNCTION public.p10_contract_approve(p_id uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.p10_contract_drafts%rowtype; receipts jsonb; item jsonb; r jsonb; cid uuid; receipt_ids jsonb:='[]'::jsonb; total numeric; cnt integer; plan jsonb; pm text; cv numeric; planned numeric:=0; due_date date; due_amount numeric; due_count integer:=0;
begin
 perform public.p10_assert_admin();
 select * into d from public.p10_contract_drafts where id=p_id and actor_id=auth.uid() for update;
 if not found then raise exception 'P10_DRAFT_NOT_FOUND';end if;
 receipts:=coalesce(d.payload->'initial_receipts','[]'::jsonb);
 if jsonb_typeof(receipts) is distinct from 'array' or jsonb_array_length(receipts)>20 then raise exception 'P10_INVALID_INITIAL_RECEIPTS';end if;
 if d.approved_contract_id is not null then
  select evidence into r from public.p10_contract_events where contract_id=d.approved_contract_id and event_type='approved' order by id limit 1;
  if r is null then raise exception 'P10_APPROVAL_EVIDENCE_MISSING';end if;
  return r||jsonb_build_object('contract_id',d.approved_contract_id,'state','approved','remote_payments_created',false);
 end if;
 if d.revision is distinct from p_revision then raise exception 'P10_STALE_DRAFT';end if;
 if jsonb_array_length(receipts)>0 and not exists(select 1 from public.p10_contract_capture_gate where singleton and evidence_capture_ready) then raise exception 'P10_CAPTURE_RELEASE_HOLD';end if;
 for item in select value from jsonb_array_elements(receipts) loop
  if jsonb_typeof(item) is distinct from 'object' or coalesce(item->>'id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'P10_INVALID_INITIAL_RECEIPT_ID';end if;
 end loop;
 if jsonb_array_length(receipts)<>(select count(distinct (x->>'id')::uuid) from jsonb_array_elements(receipts) x) then raise exception 'P10_DUPLICATE_INITIAL_RECEIPT';end if;
 r:=public.p10_contract_approve_booking_internal(p_id,p_revision);cid:=(r->>'contract_id')::uuid;
 for item in select value from jsonb_array_elements(receipts) loop
  perform public.p10_contract_financial_submit((item->>'id')::uuid,cid,'receipt_evidence',item-'id');
  receipt_ids:=receipt_ids||jsonb_build_array(item->>'id');
 end loop;
 select coalesce(sum(e.amount),0),count(*) into total,cnt from public.p10_contract_receipt_evidence e where e.contract_id=cid;
 if cnt<>jsonb_array_length(receipts) then raise exception 'P10_INITIAL_RECEIPT_READBACK';end if;
 -- Reference wizard: use canonical approved value and actual local receipt evidence.
 select contract_value into strict cv from public.customer_contracts where id=cid;
 if d.payload ? 'target_total' and (jsonb_typeof(d.payload->'target_total') is distinct from 'string' or coalesce(d.payload->>'target_total','') !~ '^[0-9]{1,10}([.][0-9]{1,2})?
 update public.p10_contract_events set evidence=evidence||jsonb_build_object('receipt_count',cnt,'receipt_ids',receipt_ids,'declared_received',total,'planned_due_count',due_count,'planned_due_total',planned,'remote_payments_created',false)
 where contract_id=cid and event_type='approved';
 return r||jsonb_build_object('receipt_count',cnt,'receipt_ids',receipt_ids,'declared_received',total,'planned_due_count',due_count,'planned_due_total',planned,'remote_payments_created',false);
end $function$
 or (d.payload->>'target_total')::numeric is distinct from cv) then raise exception 'P10_TARGET_TOTAL_MISMATCH';end if;
 pm:=d.payload->>'payment_mode';
 if d.payload ? 'payment_mode' and (pm is null or pm not in ('full','partial','installments','deferred')) then raise exception 'P10_PAYMENT_MODE_HOLD';end if;
 if (pm='full' and total<>cv) or (pm='partial' and (total<=0 or total>=cv)) or (pm='deferred' and total<>0) then raise exception 'P10_PAYMENT_MODE_MISMATCH';end if;
 plan:=coalesce(d.payload->'initial_due_plan','[]'::jsonb);
 if jsonb_typeof(plan) is distinct from 'array' or jsonb_array_length(plan)>120 then raise exception 'P10_INVALID_DUE_PLAN';end if;
 if jsonb_array_length(plan)>0 and pm is distinct from 'installments' then raise exception 'P10_DUE_PLAN_MODE_HOLD';end if;
 for item in select value from jsonb_array_elements(plan) loop
  if jsonb_typeof(item) is distinct from 'object' or coalesce(item->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}
 update public.p10_contract_events set evidence=evidence||jsonb_build_object('receipt_count',cnt,'receipt_ids',receipt_ids,'declared_received',total,'planned_due_count',due_count,'planned_due_total',planned,'remote_payments_created',false)
 where contract_id=cid and event_type='approved';
 return r||jsonb_build_object('receipt_count',cnt,'receipt_ids',receipt_ids,'declared_received',total,'planned_due_count',due_count,'planned_due_total',planned,'remote_payments_created',false);
end $function$
 or coalesce(item->>'amount','') !~ '^[0-9]{1,10}([.][0-9]{1,2})?
 update public.p10_contract_events set evidence=evidence||jsonb_build_object('receipt_count',cnt,'receipt_ids',receipt_ids,'declared_received',total,'planned_due_count',due_count,'planned_due_total',planned,'remote_payments_created',false)
 where contract_id=cid and event_type='approved';
 return r||jsonb_build_object('receipt_count',cnt,'receipt_ids',receipt_ids,'declared_received',total,'planned_due_count',due_count,'planned_due_total',planned,'remote_payments_created',false);
end $function$
 then raise exception 'P10_INVALID_DUE_ROW';end if;
  due_date:=(item->>'date')::date;due_amount:=(item->>'amount')::numeric;
  if due_date<(d.payload->>'start_date')::date or due_date>(d.payload->>'end_date')::date or due_amount<=0 then raise exception 'P10_INVALID_DUE_ROW';end if;
  planned:=planned+due_amount;due_count:=due_count+1;
 end loop;
 if pm='installments' and (due_count=0 or planned<>cv-total or planned<=0) then raise exception 'P10_DUE_TOTAL_MISMATCH';end if;
 if due_count>0 then
  insert into public.p10_contract_due_plan(contract_id,ordinal,due_date,amount)
  select cid,j.ordinality::integer,(j.value->>'date')::date,(j.value->>'amount')::numeric
  from jsonb_array_elements(plan) with ordinality as j(value,ordinality);
 end if;
 update public.p10_contract_events set evidence=evidence||jsonb_build_object('receipt_count',cnt,'receipt_ids',receipt_ids,'declared_received',total,'planned_due_count',due_count,'planned_due_total',planned,'remote_payments_created',false)
 where contract_id=cid and event_type='approved';
 return r||jsonb_build_object('receipt_count',cnt,'receipt_ids',receipt_ids,'declared_received',total,'planned_due_count',due_count,'planned_due_total',planned,'remote_payments_created',false);
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_change(p_op uuid, p_contract uuid, p_kind text, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  if n>0 and total<>case when exists(select 1 from public.p10_contract_drafts d0 where d0.approved_contract_id=c.id and d0.payload ? 'initial_due_plan') then greatest(c.contract_value-(select coalesce(sum(e.amount),0) from public.p10_contract_receipt_evidence e where e.contract_id=c.id),0) else c.contract_value end then raise exception 'P10_DUE_TOTAL_MISMATCH';end if;
  delete from public.p10_contract_due_plan where contract_id=c.id;
  insert into public.p10_contract_due_plan(contract_id,ordinal,due_date,amount)
  select c.id,j.ordinality::integer,(j.value->>'date')::date,(j.value->>'amount')::numeric
  from jsonb_array_elements(p_input->'rows') with ordinality as j(value,ordinality);
  result:=jsonb_build_object('state','due_plan_saved','count',n,'planned_total',total,'receipts_created',0);
 else raise exception 'P10_UNSUPPORTED_CHANGE';end if;
 insert into public.p10_contract_changes(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $function$;
