-- P09.32D: local contract permission scope, no remote dispatch change.
DO $check$ BEGIN
IF replace(pg_get_functiondef('public.p10_account_refund_draft(uuid,text,uuid,numeric,text,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $base0$CREATE OR REPLACE FUNCTION public.p10_account_refund_draft(p_contract uuid, p_action text, p_review uuid DEFAULT NULL::uuid, p_amount numeric DEFAULT NULL::numeric, p_method text DEFAULT NULL::text, p_treasury_label text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; op petatoe_p10_refund.operations%rowtype; r public.p10_receipt_routes%rowtype; dt date; reply jsonb; v_status text;
begin
 perform public.p10_assert_admin();
 if not coalesce(public.has_screen_permission('contractsSettlements',case when p_action='status' then 'view' else 'edit' end),false) then raise exception 'P10_REFUND_SCREEN_DENIED' using errcode='42501';end if;
 if p_action is null or p_action not in ('status','register','withdraw') or p_contract is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found then raise exception 'P10_REFUND_CONTRACT_HOLD';end if;
 if p_action='status' then
  if p_review is not null or p_amount is not null or p_method is not null or p_treasury_label is not null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  select * into op from petatoe_p10_refund.operations where contract_id=c.id and state='review_hold';
  if not found then
   select o.* into op from petatoe_p10_refund.operations o join public.p10_contract_settlement_reviews s on s.id=o.review_id where o.contract_id=c.id and o.state='review_withdrawn' and s.withdrawn_at is null and s.resolved_at is null order by o.withdrawn_at desc limit 1;
   if found then return jsonb_build_object('contractId',c.id,'state','review_withdrawn','reviewId',op.review_id,'operationId',op.operation_id,'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);end if;
   return jsonb_build_object('contractId',c.id,'state','not_registered','dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
  end if;
 else
  if p_review is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  -- Match existing lock order: settlement review and contract, then customer lock.
  perform 1 from public.p10_contract_settlement_reviews s join public.customer_contracts cc on cc.id=s.contract_id where s.id=p_review and cc.id=c.id for share of s,cc;
  if not found then raise exception 'P10_REFUND_REVIEW_HOLD';end if;
  perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||c.customer_id::text,0));
  select * into op from petatoe_p10_refund.operations where review_id=p_review for update;
  if p_action='withdraw' then
   if p_amount is not null or p_method is not null or p_treasury_label is not null or op.operation_id is null or op.contract_id<>c.id or op.customer_id<>c.customer_id then raise exception 'P10_REFUND_WITHDRAW_HOLD';end if;
   if exists(select 1 from petatoe_p10_refund.observations x where x.operation_id=op.operation_id) then raise exception 'P10_REFUND_OBSERVED_DOCUMENT_REVIEW_REQUIRED';end if;
   if op.state='review_hold' then
    update petatoe_p10_refund.operations set state='review_withdrawn',withdrawn_at=clock_timestamp(),withdrawn_by=auth.uid() where operation_id=op.operation_id and state='review_hold' returning * into op;
   end if;
   return jsonb_build_object('contractId',c.id,'state','review_withdrawn','reviewId',op.review_id,'operationId',op.operation_id,'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
  end if;
  if c.status not in ('نشط','منتهي','ملغي') or p_amount is null or p_amount<=0 or p_amount>999999999999.99 or p_amount<>round(p_amount,2) or p_method is null or p_treasury_label is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  select * into r from public.p10_receipt_routes where approved and branch_id=1 and method=p_method and treasury_label=p_treasury_label for share;
  if not found then raise exception 'P10_REFUND_ROUTE_HOLD';end if;
  -- The settlement review ID is the stable operation ID. Retried requests use original date.
  dt:=coalesce(op.refund_date,(now() at time zone 'Asia/Riyadh')::date);
  reply:=petatoe_p10_refund.reserve_review(auth.uid(),p_review,p_review,p_amount,r.treasury_id,dt);
  select * into strict op from petatoe_p10_refund.operations where operation_id=p_review;
 end if;
 v_status:=case when exists(select 1 from public.p10_contract_settlement_reviews s where s.id=op.review_id and s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend')) then 'review_hold' else 'stale_review' end;
 return jsonb_build_object('contractId',c.id,'state',v_status,'reviewId',op.review_id,'operationId',op.operation_id,'amount',to_char(op.amount,'FM999999999999990.00'),'currency','SAR','date',op.refund_date,'documentObserved',exists(select 1 from petatoe_p10_refund.observations x where x.operation_id=op.operation_id),'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
end $function$
$base0$ THEN RAISE EXCEPTION 'P0932D_BASELINE_0'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_approve(uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base1$CREATE OR REPLACE FUNCTION public.p10_contract_approve(p_id uuid, p_revision bigint)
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
 select contract_value into strict cv from public.customer_contracts where id=cid;
 if d.payload ? 'target_total' then
  if jsonb_typeof(d.payload->'target_total') is distinct from 'string' or coalesce(d.payload->>'target_total','') !~ '^[0-9]{1,10}([.][0-9]{1,2})?$' then raise exception 'P10_TARGET_TOTAL_MISMATCH';end if;
  if (d.payload->>'target_total')::numeric is distinct from cv then raise exception 'P10_TARGET_TOTAL_MISMATCH';end if;
 end if;
 pm:=d.payload->>'payment_mode';
 if d.payload ? 'payment_mode' and (pm is null or pm not in ('full','partial','installments','deferred')) then raise exception 'P10_PAYMENT_MODE_HOLD';end if;
 if (pm='full' and total<>cv) or (pm='partial' and (total<=0 or total>=cv)) or (pm='deferred' and total<>0) then raise exception 'P10_PAYMENT_MODE_MISMATCH';end if;
 plan:=coalesce(d.payload->'initial_due_plan','[]'::jsonb);
 if jsonb_typeof(plan) is distinct from 'array' then raise exception 'P10_INVALID_DUE_PLAN';end if;
 if jsonb_array_length(plan)>120 then raise exception 'P10_INVALID_DUE_PLAN';end if;
 if jsonb_array_length(plan)>0 and pm is distinct from 'installments' then raise exception 'P10_DUE_PLAN_MODE_HOLD';end if;
 for item in select value from jsonb_array_elements(plan) loop
  if jsonb_typeof(item) is distinct from 'object' or coalesce(item->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or coalesce(item->>'amount','') !~ '^[0-9]{1,10}([.][0-9]{1,2})?$' then raise exception 'P10_INVALID_DUE_ROW';end if;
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
end $function$
$base1$ THEN RAISE EXCEPTION 'P0932D_BASELINE_1'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_approve_booking_internal(uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $base2$CREATE OR REPLACE FUNCTION public.p10_contract_approve_booking_internal(p_id uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$
$base2$ THEN RAISE EXCEPTION 'P0932D_BASELINE_2'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_change(uuid,uuid,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base3$CREATE OR REPLACE FUNCTION public.p10_contract_change(p_op uuid, p_contract uuid, p_kind text, p_input jsonb)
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
  if n>0 and total<>(case when exists(select 1 from public.p10_contract_drafts d0 where d0.approved_contract_id=c.id and d0.payload ? 'initial_due_plan') then greatest(c.contract_value-(select coalesce(sum(e.amount),0) from public.p10_contract_receipt_evidence e where e.contract_id=c.id),0) else c.contract_value end) then raise exception 'P10_DUE_TOTAL_MISMATCH';end if;
  delete from public.p10_contract_due_plan where contract_id=c.id;
  insert into public.p10_contract_due_plan(contract_id,ordinal,due_date,amount)
  select c.id,j.ordinality::integer,(j.value->>'date')::date,(j.value->>'amount')::numeric
  from jsonb_array_elements(p_input->'rows') with ordinality as j(value,ordinality);
  result:=jsonb_build_object('state','due_plan_saved','count',n,'planned_total',total,'receipts_created',0);
 else raise exception 'P10_UNSUPPORTED_CHANGE';end if;
 insert into public.p10_contract_changes(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $function$
$base3$ THEN RAISE EXCEPTION 'P0932D_BASELINE_3'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_detail(uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base4$CREATE OR REPLACE FUNCTION public.p10_contract_detail(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$
$base4$ THEN RAISE EXCEPTION 'P0932D_BASELINE_4'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_financial_read(uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base5$CREATE OR REPLACE FUNCTION public.p10_contract_financial_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; declared numeric; result jsonb;
begin
 perform public.p10_assert_admin();
 select * into c from public.customer_contracts where id=p_contract;
 if not found or not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
 select jsonb_build_object(
 'contract_id',c.id,'capture_ready',g.evidence_capture_ready,'dispatch_ready',false,
 'declared_received',declared,'remaining_against_declarations',greatest(c.contract_value-declared,0),
 'remote_verified_received',null,'allocated_total',null,'refund_due',null,
 'receipts',coalesce((select jsonb_agg(to_jsonb(x) order by x.received_date,x.recorded_at,x.id) from (select id,amount,received_date,currency,method,reference,treasury_label,note,recorded_at,remote_state from public.p10_contract_receipt_evidence where contract_id=c.id) x),'[]'::jsonb),
 'reviews',coalesce((select jsonb_agg(to_jsonb(y) order by y.created_at desc) from (select id,kind,reason,snapshot,created_at,withdrawn_at,resolved_at,resolution from public.p10_contract_settlement_reviews where contract_id=c.id order by created_at desc limit 100) y),'[]'::jsonb)
 ) into result from public.p10_contract_capture_gate g where singleton;
 return result;
end $function$
$base5$ THEN RAISE EXCEPTION 'P0932D_BASELINE_5'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_financial_submit(uuid,uuid,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base6$CREATE OR REPLACE FUNCTION public.p10_contract_financial_submit(p_op uuid, p_contract uuid, p_kind text, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; old_op public.p10_contract_finance_commands%rowtype;
 amt numeric; received date; method_key text; ref text; treasury text; memo text; review_kind text; why text; review_id uuid;
 declared numeric; snapshot jsonb; result jsonb;
begin
 perform public.p10_assert_admin();
 if p_op is null or p_contract is null or p_input is null or jsonb_typeof(p_input)<>'object' or octet_length(p_input::text)>16000
 or p_kind is null or p_kind not in ('receipt_evidence','settlement_review','withdraw_review') then raise exception 'P10_INVALID_FINANCE_COMMAND';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_FINANCE:'||p_op::text,0));
 select * into old_op from public.p10_contract_finance_commands where operation_id=p_op;
 if found then
  if old_op.actor_id<>auth.uid() or old_op.contract_id<>p_contract or old_op.kind<>p_kind or old_op.input<>p_input then raise exception 'P10_FINANCE_REPLAY_CONFLICT';end if;
  return old_op.result;
 end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 if p_kind='receipt_evidence' then
  if not exists(select 1 from public.p10_contract_capture_gate where singleton and evidence_capture_ready) then raise exception 'P10_CAPTURE_RELEASE_HOLD';end if;
  if c.status not in ('نشط','منتهي') then raise exception 'P10_RECEIPT_CONTRACT_STATE';end if;
  if p_input-'amount'-'received_date'-'method'-'reference'-'treasury_label'-'note'-'actual_received'<>'{}'::jsonb or p_input->'actual_received' is distinct from 'true'::jsonb then raise exception 'P10_ACTUAL_RECEIPT_REQUIRED';end if;
  if coalesce(p_input->>'amount','') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or coalesce(p_input->>'received_date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'P10_INVALID_RECEIPT';end if;
  amt:=(p_input->>'amount')::numeric;received:=(p_input->>'received_date')::date;method_key:=p_input->>'method';
  ref:=trim(coalesce(p_input->>'reference',''));treasury:=trim(coalesce(p_input->>'treasury_label',''));memo:=trim(coalesce(p_input->>'note',''));
  if amt<=0 or received>(now() at time zone 'Asia/Riyadh')::date or received<'2000-01-01'::date or method_key is null or method_key not in ('cash','bank','card','online','cheque') or length(ref) not between 1 and 160 or length(treasury) not between 1 and 120 or length(memo)>1000 then raise exception 'P10_INVALID_RECEIPT';end if;
  if exists(select 1 from public.p10_contract_settlement_reviews x where x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
  if declared+amt>c.contract_value then raise exception 'P10_RECEIPT_EXCEEDS_CONTRACT';end if;
  if exists(select 1 from public.p10_contract_receipt_evidence r where r.method=method_key and lower(trim(r.reference))=lower(ref)) then raise exception 'P10_RECEIPT_REFERENCE_EXISTS';end if;
  insert into public.p10_contract_receipt_evidence(id,contract_id,customer_id,actor_id,amount,received_date,method,reference,treasury_label,note)
  values(p_op,c.id,c.customer_id,auth.uid(),amt,received,method_key,ref,treasury,memo);
  result:=jsonb_build_object('state','receipt_evidence_saved','receipt_id',p_op,'remote_state','not_dispatched','declared_received',declared+amt,'remote_payment_created',false);
 elsif p_kind='settlement_review' then
  if c.status<>'نشط' then raise exception 'P10_REVIEW_CONTRACT_STATE';end if;
  review_kind:=p_input->>'kind';why:=trim(coalesce(p_input->>'reason',''));
  if p_input-'kind'-'reason'<>'{}'::jsonb or review_kind is null or review_kind not in ('pause','cancel','amend') or length(why) not between 1 and 1000 then raise exception 'P10_INVALID_REVIEW';end if;
  if exists(select 1 from public.p10_contract_settlement_reviews x where x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  -- Snapshot is a review artifact, not a financial balance or authorisation to cancel.
  snapshot:=public.p10_contract_detail(c.id);
  select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
  snapshot:=jsonb_build_object('contract',snapshot->'contract','sessions',snapshot->'sessions','invoices',snapshot->'invoices','due_plan',snapshot->'due_plan','declared_received',declared,'remote_verified_received',null,'refund_due',null,'execution_authorized',false);
  insert into public.p10_contract_settlement_reviews(id,contract_id,actor_id,kind,reason,snapshot) values(p_op,c.id,auth.uid(),review_kind,why,snapshot);
  result:=jsonb_build_object('state','review_saved','review_id',p_op,'appointments_changed',false,'refund_created',false);
 else
  if p_input-'review_id'<>'{}'::jsonb then raise exception 'P10_INVALID_REVIEW';end if;
  review_id:=(p_input->>'review_id')::uuid;
  update public.p10_contract_settlement_reviews x set withdrawn_at=now(),withdrawn_by=auth.uid() where x.id=review_id and x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null;
  if not found then raise exception 'P10_OPEN_REVIEW_NOT_FOUND';end if;
  result:=jsonb_build_object('state','review_withdrawn','review_id',review_id,'appointments_changed',false,'refund_created',false);
 end if;
 insert into public.p10_contract_finance_commands(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $function$
$base6$ THEN RAISE EXCEPTION 'P0932D_BASELINE_6'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_operational_read(uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base7$CREATE OR REPLACE FUNCTION public.p10_contract_operational_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 perform public.p10_assert_admin();
 if not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select jsonb_build_object('contract_id',p_contract,'ready',g.ready and exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready),'hold',coalesce((select h.state from public.p10_contract_operational_holds h where h.contract_id=p_contract),'none'),
 'all_unstarted',not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract and not public.p10_session_unstarted(s.request_id)),
 'has_declared_receipts',exists(select 1 from public.p10_contract_receipt_evidence r where r.contract_id=p_contract),
 'eligible_future_count',cardinality(public.p10_future_hold_requests(p_contract)),
 'held_session_count',coalesce((select cardinality(h.request_ids) from public.p10_contract_operational_holds h where h.contract_id=p_contract),0),
 'settlement_pending',exists(select 1 from public.p10_contract_operational_holds h join public.p10_contract_settlement_reviews x on x.id=h.pending_review_id where h.contract_id=p_contract and x.withdrawn_at is null and x.resolved_at is null)) into result from public.p10_contract_operational_gate g where singleton;
 return result;
end $function$
$base7$ THEN RAISE EXCEPTION 'P0932D_BASELINE_7'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_operational_submit(uuid,uuid,text,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base8$CREATE OR REPLACE FUNCTION public.p10_contract_operational_submit(p_op uuid, p_contract uuid, p_kind text, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; prior public.p10_contract_operational_commands%rowtype;
 rev public.p10_contract_settlement_reviews%rowtype; hold_state text; result jsonb; detail_now jsonb; affected integer; held_ids uuid[]; pending_review uuid;
begin
 perform public.p10_assert_admin();
 if p_op is null or p_contract is null or p_kind is null or p_kind not in ('execute_review','resume','hold_for_settlement') or p_input is null or jsonb_typeof(p_input)<>'object' then raise exception 'P10_INVALID_OPERATION';end if;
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
 select h.state,h.request_ids,h.pending_review_id into hold_state,held_ids,pending_review from public.p10_contract_operational_holds h where h.contract_id=c.id for update;
 if p_kind='resume' then
  if p_input<>'{}'::jsonb or hold_state is distinct from 'paused' then raise exception 'P10_NOT_PAUSED';end if;
  if pending_review is not null and exists(select 1 from public.p10_contract_settlement_reviews x where x.id=pending_review and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  if exists(select 1 from public.installation_requests r where r.id=any(held_ids) and (r.scheduled_date is null or r.scheduled_time is null or (r.scheduled_date+r.scheduled_time)<=(now() at time zone 'Asia/Riyadh'))) then raise exception 'P10_PAUSED_SLOTS_EXPIRED_REVIEW_REQUIRED';end if;
  delete from public.p10_contract_operational_holds where contract_id=c.id;
  result:=jsonb_build_object('state','resumed','appointments_changed',false,'refund_created',false);
 else
  if p_input-'review_id'<>'{}'::jsonb or hold_state is not null then raise exception 'P10_OPERATIONAL_INPUT_OR_HOLD';end if;
  select * into rev from public.p10_contract_settlement_reviews x where x.id=(p_input->>'review_id')::uuid and x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null for update;
  if not found or rev.kind not in ('pause','cancel') or (p_kind='hold_for_settlement' and rev.kind<>'cancel') then raise exception 'P10_REVIEW_NOT_EXECUTABLE';end if;
  detail_now:=public.p10_contract_detail(c.id);
  if detail_now->'sessions' is distinct from rev.snapshot->'sessions' or detail_now->'contract' is distinct from rev.snapshot->'contract' or detail_now->'invoices' is distinct from rev.snapshot->'invoices' or detail_now->'due_plan' is distinct from rev.snapshot->'due_plan' then raise exception 'P10_REVIEW_SNAPSHOT_STALE';end if;
  if rev.kind='cancel' and p_kind='execute_review' then
   if exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id and (not public.p10_session_unstarted(s.request_id) or (select count(*) from public.installation_execution_visits v where v.installation_request_id=s.request_id)<>1 or exists(select 1 from public.daftra_invoice_issue_requests q where q.request_id=s.request_id))) then raise exception 'P10_PROTECTED_SESSIONS_REVIEW_REQUIRED';end if;
   select array_agg(s.request_id order by s.request_id) into held_ids from public.p10_contract_sessions s where s.contract_id=c.id;
   if exists(select 1 from public.p10_contract_receipt_evidence r where r.contract_id=c.id) or jsonb_array_length(detail_now->'invoices')<>0 then raise exception 'P10_FINANCIAL_SETTLEMENT_REQUIRED';end if;
   update public.installation_execution_visits v set status='ملغاة' from public.p10_contract_sessions s where s.contract_id=c.id and s.request_id=v.installation_request_id;
   update public.installation_requests r set status='ملغي' from public.p10_contract_sessions s where s.contract_id=c.id and s.request_id=r.id;
   update public.customer_contracts set status='ملغي',updated_at=now() where id=c.id;
   if exists(select 1 from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id join public.installation_execution_visits v on v.id=s.initial_visit_id where s.contract_id=c.id and (r.status<>'ملغي' or v.status<>'ملغاة')) then raise exception 'P10_CANCEL_READBACK';end if;
   hold_state:='cancelled';
  else
   hold_state:='paused';held_ids:=public.p10_future_hold_requests(c.id);
   if cardinality(held_ids)=0 then raise exception 'P10_NO_ELIGIBLE_FUTURE_SESSIONS';end if;
   if p_kind='hold_for_settlement' then pending_review:=rev.id;end if;
  end if;
  insert into public.p10_contract_operational_holds(contract_id,state,reason,actor_id,request_ids,pending_review_id) values(c.id,hold_state,rev.reason,auth.uid(),held_ids,pending_review);
  if pending_review is null then update public.p10_contract_settlement_reviews set resolved_at=now(),resolved_by=auth.uid(),resolution=hold_state where id=rev.id;end if;
  affected:=cardinality(held_ids);
  result:=jsonb_build_object('state',hold_state,'session_count',affected,'settlement_pending',pending_review is not null,'appointments_changed',hold_state='cancelled','reservations_retained',hold_state='paused','refund_created',false);
 end if;
 insert into public.p10_contract_operational_commands(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $function$
$base8$ THEN RAISE EXCEPTION 'P0932D_BASELINE_8'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_save_draft(uuid,bigint,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base9$CREATE OR REPLACE FUNCTION public.p10_contract_save_draft(p_id uuid, p_revision bigint, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$
$base9$ THEN RAISE EXCEPTION 'P0932D_BASELINE_9'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_schedule_amend(uuid,uuid,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base10$CREATE OR REPLACE FUNCTION public.p10_contract_schedule_amend(p_op uuid, p_contract uuid, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare prior public.p10_contract_schedule_amendments%rowtype; c public.customer_contracts%rowtype; rev public.p10_contract_settlement_reviews%rowtype; detail_now jsonb; item jsonb; rows jsonb; result jsonb; child jsonb; changed jsonb:='[]'::jsonb; seen uuid[]:='{}'; sid uuid;
begin
 perform public.p10_assert_admin();
 if public.has_screen_permission('contractsSettlements','edit') is distinct from true or public.has_screen_permission('installationSchedule','edit') is distinct from true then raise exception 'P10_AMEND_DENIED' using errcode='42501';end if;
 if p_op is null or p_contract is null or jsonb_typeof(p_input) is distinct from 'object' or octet_length(p_input::text)>64000 or p_input-'review_id'-'rows'<>'{}'::jsonb then raise exception 'P10_AMEND_INPUT';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_AMEND:'||p_op::text,0));
 select * into prior from public.p10_contract_schedule_amendments where operation_id=p_op;
 if found then
  if prior.actor_id<>auth.uid() or prior.contract_id<>p_contract or prior.input<>p_input then raise exception 'P10_AMEND_REPLAY_CONFLICT';end if;
  return prior.result;
 end if;
 if not exists(select 1 from public.p10_contract_operational_gate where singleton and ready) or not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) then raise exception 'P10_OPERATIONAL_RELEASE_HOLD';end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or c.status<>'نشط' or exists(select 1 from public.p10_contract_operational_holds where contract_id=c.id) then raise exception 'P10_CONTRACT_STATE_HOLD';end if;
 select * into rev from public.p10_contract_settlement_reviews where id=(p_input->>'review_id')::uuid and contract_id=c.id and kind='amend' and withdrawn_at is null and resolved_at is null for update;
 if not found then raise exception 'P10_AMEND_REVIEW_REQUIRED';end if;
 rows:=p_input->'rows';
 if jsonb_typeof(rows) is distinct from 'array' or jsonb_array_length(rows) not between 1 and 60 then raise exception 'P10_AMEND_INPUT';end if;
 perform 1 from public.installation_requests r join public.p10_contract_sessions s on s.request_id=r.id where s.contract_id=c.id order by r.id for update of r;
 perform 1 from public.installation_execution_visits v join public.p10_contract_sessions s on s.request_id=v.installation_request_id where s.contract_id=c.id order by v.id for update of v;
 detail_now:=public.p10_contract_detail(c.id);
 if detail_now->'sessions' is distinct from rev.snapshot->'sessions' or detail_now->'contract' is distinct from rev.snapshot->'contract' or detail_now->'invoices' is distinct from rev.snapshot->'invoices' or detail_now->'due_plan' is distinct from rev.snapshot->'due_plan' then raise exception 'P10_REVIEW_SNAPSHOT_STALE';end if;
 for item in select value from jsonb_array_elements(rows) loop
  if jsonb_typeof(item) is distinct from 'object' or item-'session_id'-'date'-'time'-'team_id'-'car_id'<>'{}'::jsonb then raise exception 'P10_AMEND_INPUT';end if;
  sid:=(item->>'session_id')::uuid;
  if sid is null or sid=any(seen) then raise exception 'P10_AMEND_DUPLICATE_SESSION';end if;
  seen:=array_append(seen,sid);
  child:=public.p10_contract_change(gen_random_uuid(),c.id,'reschedule',item);
  if child->>'state' is distinct from 'rescheduled' then raise exception 'P10_AMEND_READBACK';end if;
  changed:=changed||jsonb_build_array(child);
 end loop;
 update public.p10_contract_settlement_reviews set resolved_at=now(),resolved_by=auth.uid(),resolution='schedule_amended' where id=rev.id;
 result:=jsonb_build_object('state','schedule_amended','session_count',cardinality(seen),'changes',changed,'financial_changes',false);
 insert into public.p10_contract_schedule_amendments(operation_id,contract_id,review_id,actor_id,input,result) values(p_op,c.id,rev.id,auth.uid(),p_input,result);
 return result;
end $function$
$base10$ THEN RAISE EXCEPTION 'P0932D_BASELINE_10'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_settlement_evidence(uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base11$CREATE OR REPLACE FUNCTION public.p10_contract_settlement_evidence(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; result jsonb; eligible uuid[]; declared numeric; verified numeric; unknown_amount numeric; unsent numeric; remote_link boolean;
begin
 perform public.p10_assert_admin();
 if public.has_screen_permission('contractsSettlements','view') is distinct from true then raise exception 'P10_SETTLEMENT_EVIDENCE_DENIED' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract and exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract);
 if not found then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 eligible:=public.p10_future_hold_requests(p_contract);
 select coalesce(sum(e.amount),0),coalesce(sum(e.amount) filter(where d.state='verified'),0),coalesce(sum(e.amount) filter(where d.state='sent_unknown'),0),coalesce(sum(e.amount) filter(where d.receipt_id is null),0)
 into declared,verified,unknown_amount,unsent from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.contract_id=c.id;
 select count(*)=1 into remote_link from public.daftra_customer_links l where l.crm_id=c.customer_id and l.branch_id=1 and l.daftra_id>0;
 with sessions as (
 select s.id,s.request_id,s.ordinal,s.agreed_value,r.status,
 case when s.request_id=any(eligible) then 'eligible_future' when exists(select 1 from public.sales_invoices i where i.installation_request_id=s.request_id) then 'invoice_history' when exists(select 1 from public.daftra_invoice_issue_requests q where q.request_id=s.request_id) then 'issuance_history' else 'protected_other' end as category
 from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where s.contract_id=c.id
 ), totals as (
 select coalesce(sum(agreed_value),0) agreed,coalesce(sum(agreed_value) filter(where category='eligible_future'),0) future,coalesce(sum(agreed_value) filter(where category<>'eligible_future'),0) protected,count(*) filter(where category='eligible_future') future_count from sessions
 )
 select jsonb_build_object('contract_id',c.id,'as_of',now(),'contract_value',c.contract_value,'session_total',totals.agreed,'session_total_matches',totals.agreed=c.contract_value,
 'future_agreed_value',totals.future,'protected_agreed_value',totals.protected,'future_count',totals.future_count,
 'declared_received',declared,'previously_matched_received',verified,'unknown_dispatch_amount',unknown_amount,'unsent_amount',unsent,
 'linked_customer',remote_link,'financial_state','review_required','refund_due',null,'allocation_allowed',false,'refund_allowed',false,
 'sessions',(select coalesce(jsonb_agg(to_jsonb(s) order by s.ordinal),'[]'::jsonb) from sessions s),
 'invoice_history_count',(select count(*) from public.sales_invoices i join sessions s on s.request_id=i.installation_request_id),
 'issue_history_count',(select count(*) from public.daftra_invoice_issue_requests q join sessions s on s.request_id=q.request_id))
 into result from totals;
 return result;
end $function$
$base11$ THEN RAISE EXCEPTION 'P0932D_BASELINE_11'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_value_amend(uuid,uuid,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base12$CREATE OR REPLACE FUNCTION public.p10_contract_value_amend(p_op uuid, p_contract uuid, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$
$base12$ THEN RAISE EXCEPTION 'P0932D_BASELINE_12'; END IF;
IF replace(pg_get_functiondef('public.p10_contract_value_amend_read(uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base13$CREATE OR REPLACE FUNCTION public.p10_contract_value_amend_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform public.p10_assert_admin();
 if not exists(select 1 from public.p10_contract_sessions where contract_id=p_contract) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 return jsonb_build_object('contract_id',p_contract,'eligible',public.p10_value_amend_eligible(p_contract),'ready',exists(select 1 from public.p10_value_amend_gate where singleton and ready) and exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) and exists(select 1 from public.p10_contract_operational_gate where singleton and ready));
end $function$
$base13$ THEN RAISE EXCEPTION 'P0932D_BASELINE_13'; END IF;
IF replace(pg_get_functiondef('public.p10_receipt_dispatch_read(uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base14$CREATE OR REPLACE FUNCTION public.p10_receipt_dispatch_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 perform public.p10_assert_admin();
 if not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select jsonb_build_object('contract_id',p_contract,'ready',exists(select 1 from public.p10_receipt_dispatch_gate where singleton and ready) and exists(select 1 from public.p10_contract_release_gate where singleton and financial_ready),
 'verified_total',coalesce(sum(e.amount) filter(where d.state='verified'),0),
 'receipts',coalesce(jsonb_agg(jsonb_build_object('id',e.id,'state',coalesce(d.state,'not_dispatched'),'remote_id',d.remote_id) order by e.id),'[]'::jsonb))
 into result from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.contract_id=p_contract;
 return result;
end $function$
$base14$ THEN RAISE EXCEPTION 'P0932D_BASELINE_14'; END IF;
END $check$;
CREATE FUNCTION petatoe_p0913.contract_permission_p0932d(p_screen text,p_action text) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.actor_screen_p0932c(auth.uid(),p_screen,'view') AND petatoe_p0913.actor_screen_p0932c(auth.uid(),p_screen,p_action)
 $f$;
CREATE FUNCTION petatoe_p0913.contract_customer_scope_p0932d(p_customer uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.customers c JOIN public.user_profiles u ON u.id=auth.uid() AND u.is_active WHERE c.id=p_customer AND
 (u.role='super_admin' OR (public.can_access_representative(c.representative_id) IS TRUE AND
 CASE WHEN coalesce(c.representative_id,u.representative_id) IS NULL THEN public.can_access_unassigned_appointment()
 ELSE public.can_access_installation_representative(coalesce(c.representative_id,u.representative_id)) END IS TRUE)))
 $f$;
CREATE FUNCTION petatoe_p0913.contract_scope_p0932d(p_contract uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.customer_contracts c WHERE c.id=p_contract AND petatoe_p0913.contract_customer_scope_p0932d(c.customer_id) AND
 (public.current_user_role()='super_admin' OR
 (EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) AND NOT EXISTS(
 SELECT 1 FROM public.p10_contract_sessions s WHERE s.contract_id=c.id AND petatoe_p0913.actor_visit_scope_p0932c(auth.uid(),s.request_id,ARRAY(SELECT v.id FROM public.installation_execution_visits v WHERE v.installation_request_id=s.request_id)) IS NOT TRUE))))
 $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.contract_permission_p0932d(text,text),petatoe_p0913.contract_customer_scope_p0932d(uuid),petatoe_p0913.contract_scope_p0932d(uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.p10_contract_scoped_context_p0932d(p_screen text) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE w jsonb; b jsonb; a jsonb; show_drafts boolean; show_customers boolean; show_teams boolean; show_routes boolean;
BEGIN
 IF p_screen IS NULL OR p_screen NOT IN ('contractsNew','contractsList','contractsReceipts','contractsRenewals','contractsSettlements','contractsTemplates','contractsSettings') OR petatoe_p0913.contract_permission_p0932d(p_screen,'view') IS NOT TRUE THEN RAISE EXCEPTION 'P0932D_SCREEN_DENIED' USING ERRCODE='42501'; END IF;
 show_drafts:=p_screen IN ('contractsNew','contractsList','contractsRenewals') AND petatoe_p0913.contract_permission_p0932d('contractsNew','view');
 show_customers:=p_screen='contractsNew' AND (petatoe_p0913.contract_permission_p0932d('contractsNew','add') OR petatoe_p0913.contract_permission_p0932d('contractsNew','edit'));
 show_teams:=p_screen IN ('contractsNew','contractsList','contractsSettlements') AND (petatoe_p0913.contract_permission_p0932d(p_screen,'add') OR petatoe_p0913.contract_permission_p0932d(p_screen,'edit'));
 show_routes:=p_screen IN ('contractsNew','contractsReceipts','contractsSettlements') AND petatoe_p0913.contract_permission_p0932d('contractsReceipts','view');
 SELECT jsonb_build_object('booking_ready',g.booking_ready,'financial_ready',g.financial_ready,
 'drafts',coalesce((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.updated_at DESC) FROM (SELECT id,customer_id,revision,payload,approved_contract_id,updated_at FROM public.p10_contract_drafts WHERE show_drafts AND actor_id=auth.uid() AND petatoe_p0913.contract_customer_scope_p0932d(customer_id) ORDER BY updated_at DESC LIMIT 200)d),'[]'::jsonb),
 'contracts',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.created_at DESC) FROM (SELECT c.id,c.contract_number,c.customer_id,c.contract_type,c.start_date,c.end_date,c.contract_value,c.status,c.created_at,(SELECT count(*) FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) session_count FROM public.customer_contracts c WHERE p_screen IN ('contractsList','contractsReceipts','contractsRenewals','contractsSettlements') AND petatoe_p0913.contract_scope_p0932d(c.id) AND EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) ORDER BY c.created_at DESC LIMIT 200)c),'[]'::jsonb)) INTO w FROM public.p10_contract_release_gate g WHERE singleton;
 SELECT jsonb_build_object(
 'customers',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.customer_name,'neighborhood_id',c.neighborhood_id) ORDER BY c.customer_name) FROM public.customers c WHERE show_customers AND petatoe_p0913.contract_customer_scope_p0932d(c.id)),'[]'::jsonb),
 'neighborhoods',coalesce((SELECT jsonb_agg(jsonb_build_object('id',n.id,'name',n.name) ORDER BY n.name) FROM public.installation_neighborhoods n WHERE n.is_active AND show_customers),'[]'::jsonb),
 'services',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'default_price',s.default_price) ORDER BY s.name) FROM public.installation_service_types s WHERE s.is_active AND p_screen IN ('contractsNew','contractsTemplates','contractsSettlements')),'[]'::jsonb),
 'receipt_routes',coalesce((SELECT jsonb_agg(jsonb_build_object('method',r.method,'treasury_label',r.treasury_label) ORDER BY r.method) FROM public.p10_receipt_routes r WHERE r.approved AND r.branch_id=1 AND show_routes),'[]'::jsonb),
 'teams',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'car_id',t.appointment_car_id,'car_name',a.name) ORDER BY t.name) FROM public.installation_teams t JOIN public.appointment_cars a ON a.id=t.appointment_car_id WHERE show_teams AND t.status NOT IN ('غير نشطة','إجازة') AND a.is_active AND (public.current_user_role()<>'viewer' OR public.can_access_installation_team(t.id))),'[]'::jsonb)) INTO b;
 SELECT jsonb_build_object('templates',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.updated_at DESC) FROM (SELECT id,name,duration_days,revision,sessions,archived,updated_at FROM public.p10_contract_templates WHERE NOT archived AND p_screen IN ('contractsNew','contractsTemplates') AND petatoe_p0913.contract_permission_p0932d('contractsTemplates','view') ORDER BY updated_at DESC LIMIT 200)t),'[]'::jsonb),'sessions','[]'::jsonb,'counts',jsonb_build_object('contracts',0,'sessions',0,'completed',0,'contracted_value',0)) INTO a;
 RETURN jsonb_build_object('workspace',w,'catalog',b,'admin',a);
END $f$;
REVOKE ALL ON FUNCTION public.p10_contract_scoped_context_p0932d(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.p10_contract_scoped_context_p0932d(text) TO authenticated;
CREATE OR REPLACE FUNCTION public.p10_contract_save_draft(p_id uuid, p_revision bigint, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.p10_contract_drafts%rowtype; cid uuid;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsNew','add') OR petatoe_p0913.contract_permission_p0932d('contractsNew','edit')) is not true then raise exception 'P0932D_DRAFT_DENIED' using errcode='42501';end if;
 if p_id is null or p_payload is null or jsonb_typeof(p_payload)<>'object' or octet_length(p_payload::text)>262144 then raise exception 'P10_INVALID_DRAFT'; end if;
 cid:=(p_payload->>'customer_id')::uuid;
 if cid is null or not exists(select 1 from public.customers c where c.id=cid) then raise exception 'P10_CUSTOMER_REQUIRED'; end if;
 if (petatoe_p0913.contract_customer_scope_p0932d(cid)) is not true then raise exception 'P0932D_CUSTOMER_SCOPE' using errcode='42501';end if;
 perform public.resolve_installation_request_representative(cid,null);
 if p_payload ? 'receipts' or p_payload ? 'amount_collected' then raise exception 'P10_FINANCIAL_WRITES_DISABLED'; end if;
 select * into d from public.p10_contract_drafts where id=p_id for update;
 if found then
 if (petatoe_p0913.contract_permission_p0932d('contractsNew','edit')) is not true then raise exception 'P0932D_DRAFT_EDIT' using errcode='42501';end if;
 if (petatoe_p0913.contract_customer_scope_p0932d(d.customer_id)) is not true then raise exception 'P0932D_CUSTOMER_SCOPE' using errcode='42501';end if;
   if d.actor_id<>auth.uid() or d.approved_contract_id is not null then raise exception 'P10_DRAFT_NOT_EDITABLE'; end if;
   if d.payload=p_payload then return jsonb_build_object('id',d.id,'revision',d.revision,'state','draft'); end if;
   if d.revision is distinct from p_revision then raise exception 'P10_STALE_DRAFT'; end if;
   update public.p10_contract_drafts set payload=p_payload,customer_id=cid,revision=revision+1,updated_at=now() where id=p_id returning * into d;
 else
 if (petatoe_p0913.contract_permission_p0932d('contractsNew','add')) is not true then raise exception 'P0932D_DRAFT_ADD' using errcode='42501';end if;
   if coalesce(p_revision,0)<>0 then raise exception 'P10_STALE_DRAFT'; end if;
   insert into public.p10_contract_drafts(id,actor_id,customer_id,payload) values(p_id,auth.uid(),cid,p_payload) returning * into d;
 end if;
 return jsonb_build_object('id',d.id,'revision',d.revision,'state','draft');
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_approve(p_id uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.p10_contract_drafts%rowtype; receipts jsonb; item jsonb; r jsonb; cid uuid; receipt_ids jsonb:='[]'::jsonb; total numeric; cnt integer; plan jsonb; pm text; cv numeric; planned numeric:=0; due_date date; due_amount numeric; due_count integer:=0;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsNew','add')) is not true then raise exception 'P0932D_APPROVE_DENIED' using errcode='42501';end if;
 select * into d from public.p10_contract_drafts where id=p_id and actor_id=auth.uid() for update;
 if not found then raise exception 'P10_DRAFT_NOT_FOUND';end if;
 receipts:=coalesce(d.payload->'initial_receipts','[]'::jsonb);
 if jsonb_typeof(receipts) is distinct from 'array' or jsonb_array_length(receipts)>20 then raise exception 'P10_INVALID_INITIAL_RECEIPTS';end if;
 if (petatoe_p0913.contract_customer_scope_p0932d(d.customer_id)) is not true then raise exception 'P0932D_CUSTOMER_SCOPE' using errcode='42501';end if;
 if d.approved_contract_id is not null then
 if (petatoe_p0913.contract_scope_p0932d(d.approved_contract_id)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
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
 select contract_value into strict cv from public.customer_contracts where id=cid;
 if d.payload ? 'target_total' then
  if jsonb_typeof(d.payload->'target_total') is distinct from 'string' or coalesce(d.payload->>'target_total','') !~ '^[0-9]{1,10}([.][0-9]{1,2})?$' then raise exception 'P10_TARGET_TOTAL_MISMATCH';end if;
  if (d.payload->>'target_total')::numeric is distinct from cv then raise exception 'P10_TARGET_TOTAL_MISMATCH';end if;
 end if;
 pm:=d.payload->>'payment_mode';
 if d.payload ? 'payment_mode' and (pm is null or pm not in ('full','partial','installments','deferred')) then raise exception 'P10_PAYMENT_MODE_HOLD';end if;
 if (pm='full' and total<>cv) or (pm='partial' and (total<=0 or total>=cv)) or (pm='deferred' and total<>0) then raise exception 'P10_PAYMENT_MODE_MISMATCH';end if;
 plan:=coalesce(d.payload->'initial_due_plan','[]'::jsonb);
 if jsonb_typeof(plan) is distinct from 'array' then raise exception 'P10_INVALID_DUE_PLAN';end if;
 if jsonb_array_length(plan)>120 then raise exception 'P10_INVALID_DUE_PLAN';end if;
 if jsonb_array_length(plan)>0 and pm is distinct from 'installments' then raise exception 'P10_DUE_PLAN_MODE_HOLD';end if;
 for item in select value from jsonb_array_elements(plan) loop
  if jsonb_typeof(item) is distinct from 'object' or coalesce(item->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or coalesce(item->>'amount','') !~ '^[0-9]{1,10}([.][0-9]{1,2})?$' then raise exception 'P10_INVALID_DUE_ROW';end if;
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
CREATE OR REPLACE FUNCTION public.p10_contract_approve_booking_internal(p_id uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.p10_contract_drafts%rowtype; p jsonb; s jsonb; a record; q record; c uuid; v uuid; n integer:=0; total numeric(14,2):=0; amount numeric; sd date; st time; tid uuid; car uuid; duration integer; first_date date; last_date date; ids jsonb:='[]'::jsonb;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsNew','add')) is not true then raise exception 'P0932D_APPROVE_DENIED' using errcode='42501';end if;
 select * into d from public.p10_contract_drafts where id=p_id and actor_id=auth.uid() for update;
 if not found then raise exception 'P10_DRAFT_NOT_FOUND'; end if;
 if (petatoe_p0913.contract_customer_scope_p0932d(d.customer_id)) is not true then raise exception 'P0932D_CUSTOMER_SCOPE' using errcode='42501';end if;
 if d.approved_contract_id is not null then
 if (petatoe_p0913.contract_scope_p0932d(d.approved_contract_id)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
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
 if (petatoe_p0913.contract_scope_p0932d(c)) is not true then raise exception 'P0932D_BOOKED_SCOPE' using errcode='42501';end if;
 if total is distinct from (p->>'expected_total')::numeric then raise exception 'P10_CONTRACT_TOTAL_MISMATCH'; end if;
 update public.customer_contracts set contract_value=total where id=c;
 update public.p10_contract_drafts set approved_contract_id=c,revision=revision+1,updated_at=now() where id=d.id;
 insert into public.p10_contract_events(contract_id,actor_id,event_type,evidence) values(c,auth.uid(),'approved',jsonb_build_object('session_count',n,'links',ids,'receipt_count',0));
 return jsonb_build_object('contract_id',c,'session_count',n,'links',ids,'state','approved','receipt_count',0);
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_detail(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsList','view') OR petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsRenewals','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_DETAIL_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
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
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_financial_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; declared numeric; result jsonb;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_FINANCE_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found or not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
 select jsonb_build_object(
 'contract_id',c.id,'capture_ready',g.evidence_capture_ready,'dispatch_ready',false,
 'declared_received',declared,'remaining_against_declarations',greatest(c.contract_value-declared,0),
 'remote_verified_received',null,'allocated_total',null,'refund_due',null,
 'receipts',coalesce((select jsonb_agg(to_jsonb(x) order by x.received_date,x.recorded_at,x.id) from (select id,amount,received_date,currency,method,reference,treasury_label,note,recorded_at,remote_state from public.p10_contract_receipt_evidence where contract_id=c.id) x),'[]'::jsonb),
 'reviews',coalesce((select jsonb_agg(to_jsonb(y) order by y.created_at desc) from (select id,kind,reason,snapshot,created_at,withdrawn_at,resolved_at,resolution from public.p10_contract_settlement_reviews where contract_id=c.id order by created_at desc limit 100) y),'[]'::jsonb)
 ) into result from public.p10_contract_capture_gate g where singleton;
 return result;
end $function$;
CREATE OR REPLACE FUNCTION public.p10_receipt_dispatch_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_FINANCE_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select jsonb_build_object('contract_id',p_contract,'ready',exists(select 1 from public.p10_receipt_dispatch_gate where singleton and ready) and exists(select 1 from public.p10_contract_release_gate where singleton and financial_ready),
 'verified_total',coalesce(sum(e.amount) filter(where d.state='verified'),0),
 'receipts',coalesce(jsonb_agg(jsonb_build_object('id',e.id,'state',coalesce(d.state,'not_dispatched'),'remote_id',d.remote_id) order by e.id),'[]'::jsonb))
 into result from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.contract_id=p_contract;
 return result;
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_operational_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_SETTLEMENT_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select jsonb_build_object('contract_id',p_contract,'ready',g.ready and exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready),'hold',coalesce((select h.state from public.p10_contract_operational_holds h where h.contract_id=p_contract),'none'),
 'all_unstarted',not exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract and not public.p10_session_unstarted(s.request_id)),
 'has_declared_receipts',exists(select 1 from public.p10_contract_receipt_evidence r where r.contract_id=p_contract),
 'eligible_future_count',cardinality(public.p10_future_hold_requests(p_contract)),
 'held_session_count',coalesce((select cardinality(h.request_ids) from public.p10_contract_operational_holds h where h.contract_id=p_contract),0),
 'settlement_pending',exists(select 1 from public.p10_contract_operational_holds h join public.p10_contract_settlement_reviews x on x.id=h.pending_review_id where h.contract_id=p_contract and x.withdrawn_at is null and x.resolved_at is null)) into result from public.p10_contract_operational_gate g where singleton;
 return result;
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_value_amend_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_SETTLEMENT_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if not exists(select 1 from public.p10_contract_sessions where contract_id=p_contract) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 return jsonb_build_object('contract_id',p_contract,'eligible',public.p10_value_amend_eligible(p_contract),'ready',exists(select 1 from public.p10_value_amend_gate where singleton and ready) and exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) and exists(select 1 from public.p10_contract_operational_gate where singleton and ready));
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_settlement_evidence(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; result jsonb; eligible uuid[]; declared numeric; verified numeric; unknown_amount numeric; unsent numeric; remote_link boolean;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_SETTLEMENT_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if public.has_screen_permission('contractsSettlements','view') is distinct from true then raise exception 'P10_SETTLEMENT_EVIDENCE_DENIED' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract and exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract);
 if not found then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 eligible:=public.p10_future_hold_requests(p_contract);
 select coalesce(sum(e.amount),0),coalesce(sum(e.amount) filter(where d.state='verified'),0),coalesce(sum(e.amount) filter(where d.state='sent_unknown'),0),coalesce(sum(e.amount) filter(where d.receipt_id is null),0)
 into declared,verified,unknown_amount,unsent from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.contract_id=c.id;
 select count(*)=1 into remote_link from public.daftra_customer_links l where l.crm_id=c.customer_id and l.branch_id=1 and l.daftra_id>0;
 with sessions as (
 select s.id,s.request_id,s.ordinal,s.agreed_value,r.status,
 case when s.request_id=any(eligible) then 'eligible_future' when exists(select 1 from public.sales_invoices i where i.installation_request_id=s.request_id) then 'invoice_history' when exists(select 1 from public.daftra_invoice_issue_requests q where q.request_id=s.request_id) then 'issuance_history' else 'protected_other' end as category
 from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where s.contract_id=c.id
 ), totals as (
 select coalesce(sum(agreed_value),0) agreed,coalesce(sum(agreed_value) filter(where category='eligible_future'),0) future,coalesce(sum(agreed_value) filter(where category<>'eligible_future'),0) protected,count(*) filter(where category='eligible_future') future_count from sessions
 )
 select jsonb_build_object('contract_id',c.id,'as_of',now(),'contract_value',c.contract_value,'session_total',totals.agreed,'session_total_matches',totals.agreed=c.contract_value,
 'future_agreed_value',totals.future,'protected_agreed_value',totals.protected,'future_count',totals.future_count,
 'declared_received',declared,'previously_matched_received',verified,'unknown_dispatch_amount',unknown_amount,'unsent_amount',unsent,
 'linked_customer',remote_link,'financial_state','review_required','refund_due',null,'allocation_allowed',false,'refund_allowed',false,
 'sessions',(select coalesce(jsonb_agg(to_jsonb(s) order by s.ordinal),'[]'::jsonb) from sessions s),
 'invoice_history_count',(select count(*) from public.sales_invoices i join sessions s on s.request_id=i.installation_request_id),
 'issue_history_count',(select count(*) from public.daftra_invoice_issue_requests q join sessions s on s.request_id=q.request_id))
 into result from totals;
 return result;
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
 if (CASE p_kind WHEN 'reschedule' THEN petatoe_p0913.contract_permission_p0932d('contractsList','edit') WHEN 'extend' THEN petatoe_p0913.contract_permission_p0932d('contractsRenewals','edit') WHEN 'renewal_draft' THEN petatoe_p0913.contract_permission_p0932d('contractsRenewals','add') AND petatoe_p0913.contract_permission_p0932d('contractsNew','add') WHEN 'due_plan' THEN petatoe_p0913.contract_permission_p0932d('contractsReceipts','edit') ELSE false END) is not true then raise exception 'P0932D_CHANGE_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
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
  if n>0 and total<>(case when exists(select 1 from public.p10_contract_drafts d0 where d0.approved_contract_id=c.id and d0.payload ? 'initial_due_plan') then greatest(c.contract_value-(select coalesce(sum(e.amount),0) from public.p10_contract_receipt_evidence e where e.contract_id=c.id),0) else c.contract_value end) then raise exception 'P10_DUE_TOTAL_MISMATCH';end if;
  delete from public.p10_contract_due_plan where contract_id=c.id;
  insert into public.p10_contract_due_plan(contract_id,ordinal,due_date,amount)
  select c.id,j.ordinality::integer,(j.value->>'date')::date,(j.value->>'amount')::numeric
  from jsonb_array_elements(p_input->'rows') with ordinality as j(value,ordinality);
  result:=jsonb_build_object('state','due_plan_saved','count',n,'planned_total',total,'receipts_created',0);
 else raise exception 'P10_UNSUPPORTED_CHANGE';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 insert into public.p10_contract_changes(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_financial_submit(p_op uuid, p_contract uuid, p_kind text, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; old_op public.p10_contract_finance_commands%rowtype;
 amt numeric; received date; method_key text; ref text; treasury text; memo text; review_kind text; why text; review_id uuid;
 declared numeric; snapshot jsonb; result jsonb;
begin
 if (CASE p_kind WHEN 'receipt_evidence' THEN petatoe_p0913.contract_permission_p0932d('contractsReceipts','add') WHEN 'settlement_review' THEN petatoe_p0913.contract_permission_p0932d('contractsSettlements','add') WHEN 'withdraw_review' THEN petatoe_p0913.contract_permission_p0932d('contractsSettlements','edit') ELSE false END) is not true then raise exception 'P0932D_FINANCE_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if p_op is null or p_contract is null or p_input is null or jsonb_typeof(p_input)<>'object' or octet_length(p_input::text)>16000
 or p_kind is null or p_kind not in ('receipt_evidence','settlement_review','withdraw_review') then raise exception 'P10_INVALID_FINANCE_COMMAND';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_FINANCE:'||p_op::text,0));
 select * into old_op from public.p10_contract_finance_commands where operation_id=p_op;
 if found then
  if old_op.actor_id<>auth.uid() or old_op.contract_id<>p_contract or old_op.kind<>p_kind or old_op.input<>p_input then raise exception 'P10_FINANCE_REPLAY_CONFLICT';end if;
  return old_op.result;
 end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 if p_kind='receipt_evidence' then
  if not exists(select 1 from public.p10_contract_capture_gate where singleton and evidence_capture_ready) then raise exception 'P10_CAPTURE_RELEASE_HOLD';end if;
  if c.status not in ('نشط','منتهي') then raise exception 'P10_RECEIPT_CONTRACT_STATE';end if;
  if p_input-'amount'-'received_date'-'method'-'reference'-'treasury_label'-'note'-'actual_received'<>'{}'::jsonb or p_input->'actual_received' is distinct from 'true'::jsonb then raise exception 'P10_ACTUAL_RECEIPT_REQUIRED';end if;
  if coalesce(p_input->>'amount','') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or coalesce(p_input->>'received_date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'P10_INVALID_RECEIPT';end if;
  amt:=(p_input->>'amount')::numeric;received:=(p_input->>'received_date')::date;method_key:=p_input->>'method';
  ref:=trim(coalesce(p_input->>'reference',''));treasury:=trim(coalesce(p_input->>'treasury_label',''));memo:=trim(coalesce(p_input->>'note',''));
  if amt<=0 or received>(now() at time zone 'Asia/Riyadh')::date or received<'2000-01-01'::date or method_key is null or method_key not in ('cash','bank','card','online','cheque') or length(ref) not between 1 and 160 or length(treasury) not between 1 and 120 or length(memo)>1000 then raise exception 'P10_INVALID_RECEIPT';end if;
  if exists(select 1 from public.p10_contract_settlement_reviews x where x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
  if declared+amt>c.contract_value then raise exception 'P10_RECEIPT_EXCEEDS_CONTRACT';end if;
  if exists(select 1 from public.p10_contract_receipt_evidence r where r.method=method_key and lower(trim(r.reference))=lower(ref)) then raise exception 'P10_RECEIPT_REFERENCE_EXISTS';end if;
  insert into public.p10_contract_receipt_evidence(id,contract_id,customer_id,actor_id,amount,received_date,method,reference,treasury_label,note)
  values(p_op,c.id,c.customer_id,auth.uid(),amt,received,method_key,ref,treasury,memo);
  result:=jsonb_build_object('state','receipt_evidence_saved','receipt_id',p_op,'remote_state','not_dispatched','declared_received',declared+amt,'remote_payment_created',false);
 elsif p_kind='settlement_review' then
  if c.status<>'نشط' then raise exception 'P10_REVIEW_CONTRACT_STATE';end if;
  review_kind:=p_input->>'kind';why:=trim(coalesce(p_input->>'reason',''));
  if p_input-'kind'-'reason'<>'{}'::jsonb or review_kind is null or review_kind not in ('pause','cancel','amend') or length(why) not between 1 and 1000 then raise exception 'P10_INVALID_REVIEW';end if;
  if exists(select 1 from public.p10_contract_settlement_reviews x where x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  -- Snapshot is a review artifact, not a financial balance or authorisation to cancel.
  snapshot:=public.p10_contract_detail(c.id);
  select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
  snapshot:=jsonb_build_object('contract',snapshot->'contract','sessions',snapshot->'sessions','invoices',snapshot->'invoices','due_plan',snapshot->'due_plan','declared_received',declared,'remote_verified_received',null,'refund_due',null,'execution_authorized',false);
  insert into public.p10_contract_settlement_reviews(id,contract_id,actor_id,kind,reason,snapshot) values(p_op,c.id,auth.uid(),review_kind,why,snapshot);
  result:=jsonb_build_object('state','review_saved','review_id',p_op,'appointments_changed',false,'refund_created',false);
 else
  if p_input-'review_id'<>'{}'::jsonb then raise exception 'P10_INVALID_REVIEW';end if;
  review_id:=(p_input->>'review_id')::uuid;
  update public.p10_contract_settlement_reviews x set withdrawn_at=now(),withdrawn_by=auth.uid() where x.id=review_id and x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null;
  if not found then raise exception 'P10_OPEN_REVIEW_NOT_FOUND';end if;
  result:=jsonb_build_object('state','review_withdrawn','review_id',review_id,'appointments_changed',false,'refund_created',false);
 end if;
 insert into public.p10_contract_finance_commands(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_operational_submit(p_op uuid, p_contract uuid, p_kind text, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; prior public.p10_contract_operational_commands%rowtype;
 rev public.p10_contract_settlement_reviews%rowtype; hold_state text; result jsonb; detail_now jsonb; affected integer; held_ids uuid[]; pending_review uuid;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','edit')) is not true then raise exception 'P0932D_SETTLEMENT_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if p_op is null or p_contract is null or p_kind is null or p_kind not in ('execute_review','resume','hold_for_settlement') or p_input is null or jsonb_typeof(p_input)<>'object' then raise exception 'P10_INVALID_OPERATION';end if;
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
 select h.state,h.request_ids,h.pending_review_id into hold_state,held_ids,pending_review from public.p10_contract_operational_holds h where h.contract_id=c.id for update;
 if p_kind='resume' then
  if p_input<>'{}'::jsonb or hold_state is distinct from 'paused' then raise exception 'P10_NOT_PAUSED';end if;
  if pending_review is not null and exists(select 1 from public.p10_contract_settlement_reviews x where x.id=pending_review and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  if exists(select 1 from public.installation_requests r where r.id=any(held_ids) and (r.scheduled_date is null or r.scheduled_time is null or (r.scheduled_date+r.scheduled_time)<=(now() at time zone 'Asia/Riyadh'))) then raise exception 'P10_PAUSED_SLOTS_EXPIRED_REVIEW_REQUIRED';end if;
  delete from public.p10_contract_operational_holds where contract_id=c.id;
  result:=jsonb_build_object('state','resumed','appointments_changed',false,'refund_created',false);
 else
  if p_input-'review_id'<>'{}'::jsonb or hold_state is not null then raise exception 'P10_OPERATIONAL_INPUT_OR_HOLD';end if;
  select * into rev from public.p10_contract_settlement_reviews x where x.id=(p_input->>'review_id')::uuid and x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null for update;
  if not found or rev.kind not in ('pause','cancel') or (p_kind='hold_for_settlement' and rev.kind<>'cancel') then raise exception 'P10_REVIEW_NOT_EXECUTABLE';end if;
  detail_now:=public.p10_contract_detail(c.id);
  if detail_now->'sessions' is distinct from rev.snapshot->'sessions' or detail_now->'contract' is distinct from rev.snapshot->'contract' or detail_now->'invoices' is distinct from rev.snapshot->'invoices' or detail_now->'due_plan' is distinct from rev.snapshot->'due_plan' then raise exception 'P10_REVIEW_SNAPSHOT_STALE';end if;
  if rev.kind='cancel' and p_kind='execute_review' then
   if exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id and (not public.p10_session_unstarted(s.request_id) or (select count(*) from public.installation_execution_visits v where v.installation_request_id=s.request_id)<>1 or exists(select 1 from public.daftra_invoice_issue_requests q where q.request_id=s.request_id))) then raise exception 'P10_PROTECTED_SESSIONS_REVIEW_REQUIRED';end if;
   select array_agg(s.request_id order by s.request_id) into held_ids from public.p10_contract_sessions s where s.contract_id=c.id;
   if exists(select 1 from public.p10_contract_receipt_evidence r where r.contract_id=c.id) or jsonb_array_length(detail_now->'invoices')<>0 then raise exception 'P10_FINANCIAL_SETTLEMENT_REQUIRED';end if;
   update public.installation_execution_visits v set status='ملغاة' from public.p10_contract_sessions s where s.contract_id=c.id and s.request_id=v.installation_request_id;
   update public.installation_requests r set status='ملغي' from public.p10_contract_sessions s where s.contract_id=c.id and s.request_id=r.id;
   update public.customer_contracts set status='ملغي',updated_at=now() where id=c.id;
   if exists(select 1 from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id join public.installation_execution_visits v on v.id=s.initial_visit_id where s.contract_id=c.id and (r.status<>'ملغي' or v.status<>'ملغاة')) then raise exception 'P10_CANCEL_READBACK';end if;
   hold_state:='cancelled';
  else
   hold_state:='paused';held_ids:=public.p10_future_hold_requests(c.id);
   if cardinality(held_ids)=0 then raise exception 'P10_NO_ELIGIBLE_FUTURE_SESSIONS';end if;
   if p_kind='hold_for_settlement' then pending_review:=rev.id;end if;
  end if;
  insert into public.p10_contract_operational_holds(contract_id,state,reason,actor_id,request_ids,pending_review_id) values(c.id,hold_state,rev.reason,auth.uid(),held_ids,pending_review);
  if pending_review is null then update public.p10_contract_settlement_reviews set resolved_at=now(),resolved_by=auth.uid(),resolution=hold_state where id=rev.id;end if;
  affected:=cardinality(held_ids);
  result:=jsonb_build_object('state',hold_state,'session_count',affected,'settlement_pending',pending_review is not null,'appointments_changed',hold_state='cancelled','reservations_retained',hold_state='paused','refund_created',false);
 end if;
 insert into public.p10_contract_operational_commands(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_schedule_amend(p_op uuid, p_contract uuid, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare prior public.p10_contract_schedule_amendments%rowtype; c public.customer_contracts%rowtype; rev public.p10_contract_settlement_reviews%rowtype; detail_now jsonb; item jsonb; rows jsonb; result jsonb; child jsonb; changed jsonb:='[]'::jsonb; seen uuid[]:='{}'; sid uuid;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','edit')) is not true then raise exception 'P0932D_SETTLEMENT_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 if public.has_screen_permission('contractsSettlements','edit') is distinct from true or public.has_screen_permission('installationSchedule','edit') is distinct from true then raise exception 'P10_AMEND_DENIED' using errcode='42501';end if;
 if p_op is null or p_contract is null or jsonb_typeof(p_input) is distinct from 'object' or octet_length(p_input::text)>64000 or p_input-'review_id'-'rows'<>'{}'::jsonb then raise exception 'P10_AMEND_INPUT';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_AMEND:'||p_op::text,0));
 select * into prior from public.p10_contract_schedule_amendments where operation_id=p_op;
 if found then
  if prior.actor_id<>auth.uid() or prior.contract_id<>p_contract or prior.input<>p_input then raise exception 'P10_AMEND_REPLAY_CONFLICT';end if;
  return prior.result;
 end if;
 if not exists(select 1 from public.p10_contract_operational_gate where singleton and ready) or not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) then raise exception 'P10_OPERATIONAL_RELEASE_HOLD';end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or c.status<>'نشط' or exists(select 1 from public.p10_contract_operational_holds where contract_id=c.id) then raise exception 'P10_CONTRACT_STATE_HOLD';end if;
 select * into rev from public.p10_contract_settlement_reviews where id=(p_input->>'review_id')::uuid and contract_id=c.id and kind='amend' and withdrawn_at is null and resolved_at is null for update;
 if not found then raise exception 'P10_AMEND_REVIEW_REQUIRED';end if;
 rows:=p_input->'rows';
 if jsonb_typeof(rows) is distinct from 'array' or jsonb_array_length(rows) not between 1 and 60 then raise exception 'P10_AMEND_INPUT';end if;
 perform 1 from public.installation_requests r join public.p10_contract_sessions s on s.request_id=r.id where s.contract_id=c.id order by r.id for update of r;
 perform 1 from public.installation_execution_visits v join public.p10_contract_sessions s on s.request_id=v.installation_request_id where s.contract_id=c.id order by v.id for update of v;
 detail_now:=public.p10_contract_detail(c.id);
 if detail_now->'sessions' is distinct from rev.snapshot->'sessions' or detail_now->'contract' is distinct from rev.snapshot->'contract' or detail_now->'invoices' is distinct from rev.snapshot->'invoices' or detail_now->'due_plan' is distinct from rev.snapshot->'due_plan' then raise exception 'P10_REVIEW_SNAPSHOT_STALE';end if;
 for item in select value from jsonb_array_elements(rows) loop
  if jsonb_typeof(item) is distinct from 'object' or item-'session_id'-'date'-'time'-'team_id'-'car_id'<>'{}'::jsonb then raise exception 'P10_AMEND_INPUT';end if;
  sid:=(item->>'session_id')::uuid;
  if sid is null or sid=any(seen) then raise exception 'P10_AMEND_DUPLICATE_SESSION';end if;
  seen:=array_append(seen,sid);
  child:=public.p10_contract_change(gen_random_uuid(),c.id,'reschedule',item);
  if child->>'state' is distinct from 'rescheduled' then raise exception 'P10_AMEND_READBACK';end if;
  changed:=changed||jsonb_build_array(child);
 end loop;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 update public.p10_contract_settlement_reviews set resolved_at=now(),resolved_by=auth.uid(),resolution='schedule_amended' where id=rev.id;
 result:=jsonb_build_object('state','schedule_amended','session_count',cardinality(seen),'changes',changed,'financial_changes',false);
 insert into public.p10_contract_schedule_amendments(operation_id,contract_id,review_id,actor_id,input,result) values(p_op,c.id,rev.id,auth.uid(),p_input,result);
 return result;
end $function$;
CREATE OR REPLACE FUNCTION public.p10_contract_value_amend(p_op uuid, p_contract uuid, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare prior public.p10_contract_changes%rowtype;c public.customer_contracts%rowtype;rev public.p10_contract_settlement_reviews%rowtype;
 s public.p10_contract_sessions%rowtype;req public.installation_requests%rowtype;item jsonb;l jsonb;rows jsonb;animals jsonb;services jsonb;actual jsonb;detail_now jsonb;seen uuid[]:='{}';sid uuid;net numeric;discount numeric;amount numeric;gross_requested numeric;total numeric;old_value numeric;updated record;changes jsonb:='[]'::jsonb;result jsonb;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','edit')) is not true then raise exception 'P0932D_SETTLEMENT_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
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
end $function$;
CREATE OR REPLACE FUNCTION public.p10_account_refund_draft(p_contract uuid, p_action text, p_review uuid DEFAULT NULL::uuid, p_amount numeric DEFAULT NULL::numeric, p_method text DEFAULT NULL::text, p_treasury_label text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; op petatoe_p10_refund.operations%rowtype; r public.p10_receipt_routes%rowtype; dt date; reply jsonb; v_status text;
begin
 if p_action='status' then
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_SETTLEMENT_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 else perform public.p10_assert_admin();end if;
 if not coalesce(public.has_screen_permission('contractsSettlements',case when p_action='status' then 'view' else 'edit' end),false) then raise exception 'P10_REFUND_SCREEN_DENIED' using errcode='42501';end if;
 if p_action is null or p_action not in ('status','register','withdraw') or p_contract is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found then raise exception 'P10_REFUND_CONTRACT_HOLD';end if;
 if p_action='status' then
  if p_review is not null or p_amount is not null or p_method is not null or p_treasury_label is not null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  select * into op from petatoe_p10_refund.operations where contract_id=c.id and state='review_hold';
  if not found then
   select o.* into op from petatoe_p10_refund.operations o join public.p10_contract_settlement_reviews s on s.id=o.review_id where o.contract_id=c.id and o.state='review_withdrawn' and s.withdrawn_at is null and s.resolved_at is null order by o.withdrawn_at desc limit 1;
   if found then return jsonb_build_object('contractId',c.id,'state','review_withdrawn','reviewId',op.review_id,'operationId',op.operation_id,'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);end if;
   return jsonb_build_object('contractId',c.id,'state','not_registered','dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
  end if;
 else
  if p_review is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  -- Match existing lock order: settlement review and contract, then customer lock.
  perform 1 from public.p10_contract_settlement_reviews s join public.customer_contracts cc on cc.id=s.contract_id where s.id=p_review and cc.id=c.id for share of s,cc;
  if not found then raise exception 'P10_REFUND_REVIEW_HOLD';end if;
  perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||c.customer_id::text,0));
  select * into op from petatoe_p10_refund.operations where review_id=p_review for update;
  if p_action='withdraw' then
   if p_amount is not null or p_method is not null or p_treasury_label is not null or op.operation_id is null or op.contract_id<>c.id or op.customer_id<>c.customer_id then raise exception 'P10_REFUND_WITHDRAW_HOLD';end if;
   if exists(select 1 from petatoe_p10_refund.observations x where x.operation_id=op.operation_id) then raise exception 'P10_REFUND_OBSERVED_DOCUMENT_REVIEW_REQUIRED';end if;
   if op.state='review_hold' then
    update petatoe_p10_refund.operations set state='review_withdrawn',withdrawn_at=clock_timestamp(),withdrawn_by=auth.uid() where operation_id=op.operation_id and state='review_hold' returning * into op;
   end if;
   return jsonb_build_object('contractId',c.id,'state','review_withdrawn','reviewId',op.review_id,'operationId',op.operation_id,'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
  end if;
  if c.status not in ('نشط','منتهي','ملغي') or p_amount is null or p_amount<=0 or p_amount>999999999999.99 or p_amount<>round(p_amount,2) or p_method is null or p_treasury_label is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  select * into r from public.p10_receipt_routes where approved and branch_id=1 and method=p_method and treasury_label=p_treasury_label for share;
  if not found then raise exception 'P10_REFUND_ROUTE_HOLD';end if;
  -- The settlement review ID is the stable operation ID. Retried requests use original date.
  dt:=coalesce(op.refund_date,(now() at time zone 'Asia/Riyadh')::date);
  reply:=petatoe_p10_refund.reserve_review(auth.uid(),p_review,p_review,p_amount,r.treasury_id,dt);
  select * into strict op from petatoe_p10_refund.operations where operation_id=p_review;
 end if;
 v_status:=case when exists(select 1 from public.p10_contract_settlement_reviews s where s.id=op.review_id and s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend')) then 'review_hold' else 'stale_review' end;
 return jsonb_build_object('contractId',c.id,'state',v_status,'reviewId',op.review_id,'operationId',op.operation_id,'amount',to_char(op.amount,'FM999999999999990.00'),'currency','SAR','date',op.refund_date,'documentObserved',exists(select 1 from petatoe_p10_refund.observations x where x.operation_id=op.operation_id),'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
end $function$;
DO $acl$ BEGIN IF has_function_privilege('anon','public.p10_contract_scoped_context_p0932d(text)','EXECUTE') OR NOT has_function_privilege('authenticated','public.p10_contract_scoped_context_p0932d(text)','EXECUTE') OR has_function_privilege('authenticated','petatoe_p0913.contract_scope_p0932d(uuid)','EXECUTE') THEN RAISE EXCEPTION 'P0932D_ACL';END IF;END $acl$;
