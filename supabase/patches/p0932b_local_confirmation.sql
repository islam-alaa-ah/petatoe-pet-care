-- P09.32B: Local confirmation and receipt permission scope. External dispatch unchanged.
DO $check$ BEGIN
IF replace(pg_get_functiondef('public.confirm_installation_execution_and_create_invoice_safe_v1(uuid,uuid,boolean,jsonb,text,jsonb,text,text,date,boolean,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $base0$CREATE OR REPLACE FUNCTION public.confirm_installation_execution_and_create_invoice_safe_v1(p_request_id uuid, p_visit_id uuid, p_grouped boolean DEFAULT false, p_lines jsonb DEFAULT '[]'::jsonb, p_remaining_action text DEFAULT NULL::text, p_schedule jsonb DEFAULT NULL::jsonb, p_notes text DEFAULT NULL::text, p_invoice_number text DEFAULT NULL::text, p_invoice_date date DEFAULT CURRENT_DATE, p_without_invoice boolean DEFAULT false, p_operation_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid:=auth.uid(); op_key text:=nullif(btrim(coalesce(p_operation_key,'')),''); payload_hash text; existing public.installation_financial_operations%rowtype; result jsonb; local_cycle uuid;
begin
  if uid is null then raise exception 'جلسة المستخدم غير صالحة'; end if; if op_key is null then raise exception 'معرّف العملية المالية مطلوب'; end if;
  payload_hash:=md5(jsonb_build_object('requestId',p_request_id,'visitId',p_visit_id,'grouped',coalesce(p_grouped,false),'lines',coalesce(p_lines,'[]'::jsonb),'remainingAction',coalesce(p_remaining_action,''),'schedule',coalesce(p_schedule,'null'::jsonb),'notes',coalesce(p_notes,''),'invoiceNumber',coalesce(p_invoice_number,''),'invoiceDate',p_invoice_date,'withoutInvoice',coalesce(p_without_invoice,false))::text);
  perform pg_advisory_xact_lock(hashtextextended(uid::text||':'||op_key,0));
  select * into existing from public.installation_financial_operations where user_id=uid and operation_key=op_key;
  if found then if existing.operation_type<>'quantity_invoice' or existing.payload_hash<>payload_hash then raise exception 'تمت إعادة استخدام معرّف العملية ببيانات مختلفة'; end if; return existing.result||jsonb_build_object('idempotentReplay',true); end if;
  perform public.assert_installation_financial_replay_guard(op_key,'quantity_invoice',payload_hash);
  if coalesce(p_without_invoice,false) then local_cycle:=petatoe_p0913.prepare_no_invoice_correction(p_request_id,p_visit_id,p_remaining_action,p_invoice_number); end if;
  if coalesce(p_grouped,false) then
    result:=public.confirm_installation_execution_group_and_create_invoice_v5(p_request_id,p_visit_id,coalesce(p_lines,'[]'::jsonb),p_remaining_action,p_schedule,p_notes,p_invoice_number,p_invoice_date,p_without_invoice);
  else
    result:=public.confirm_installation_execution_visit_and_create_invoice_v4(p_request_id,p_visit_id,coalesce(p_lines,'[]'::jsonb),p_remaining_action,p_schedule,p_notes,p_invoice_number,p_invoice_date,p_without_invoice);
  end if;
  perform petatoe_p0913.finish_no_invoice_correction(local_cycle,result);
  insert into public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
  values(uid,op_key,'quantity_invoice',p_request_id,p_visit_id,payload_hash,coalesce(result,'{}'::jsonb));
  return coalesce(result,'{}'::jsonb);
end; $function$
$base0$ THEN RAISE EXCEPTION 'P0932B_BASELINE_CHANGED_0'; END IF;
IF replace(pg_get_functiondef('public.confirm_installation_execution_group_quantities_v2(uuid,uuid,jsonb,text,jsonb,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $base1$CREATE OR REPLACE FUNCTION public.confirm_installation_execution_group_quantities_v2(p_request_id uuid, p_anchor_visit_id uuid, p_lines jsonb, p_remaining_action text, p_schedule jsonb DEFAULT NULL::jsonb, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  ids uuid[];
  work_visit uuid;
  line jsonb;
  service_id uuid;
  scheduled_total numeric;
  result jsonb;
begin
  if not public.has_screen_permission('installationCompletion','edit') then
    raise exception 'لا توجد صلاحية تأكيد تنفيذ المواعيد';
  end if;
  if p_request_id is null or p_anchor_visit_id is null then
    raise exception 'بيانات مجموعة التنفيذ غير مكتملة';
  end if;

  ids:=public.get_installation_execution_group_visit_ids(p_request_id,p_anchor_visit_id);
  if coalesce(cardinality(ids),0)=0 then ids:=array[p_anchor_visit_id]; end if;

  if exists(
    select 1 from public.sales_invoices si
    where si.installation_request_id=p_request_id
      and si.installation_execution_visit_id=any(ids)
      and si.status<>'ملغاة'
  ) then
    raise exception 'تم إصدار فاتورة لمجموعة التنفيذ بالفعل';
  end if;

  select v.id into work_visit
  from public.installation_execution_visits v
  where v.id=any(ids)
  order by case when v.status='بانتظار التأكيد' then 0 else 1 end,v.visit_no,v.id::text
  limit 1;
  if work_visit is null then raise exception 'تعذر تحديد زيارة مجموعة التنفيذ'; end if;

  -- Normalize any partially-confirmed sibling state back into one atomic group confirmation.
  update public.installation_execution_visits
  set status='بانتظار التأكيد',confirmed_at=null,confirmed_by=null,updated_at=now()
  where id=any(ids) and status in ('بانتظار التأكيد','مؤكدة');

  update public.installation_execution_visit_services
  set executed_quantity=0,updated_at=now()
  where visit_id=any(ids);

  -- The working visit carries the group's aggregate scheduled quantity. This lets the
  -- existing, well-tested remaining-quantity routing run once for the whole visit group.
  for line in select * from jsonb_array_elements(coalesce(p_lines,'[]'::jsonb)) loop
    service_id:=(line->>'requestServiceId')::uuid;
    select least(
      coalesce((select quantity from public.installation_request_services where id=service_id and installation_request_id=p_request_id),0),
      coalesce(sum(vs.scheduled_quantity),0)
    ) into scheduled_total
    from public.installation_execution_visit_services vs
    where vs.visit_id=any(ids) and vs.request_service_id=service_id;

    insert into public.installation_execution_visit_services(visit_id,request_service_id,scheduled_quantity,executed_quantity)
    values(work_visit,service_id,coalesce(scheduled_total,0),0)
    on conflict(visit_id,request_service_id) do update
      set scheduled_quantity=excluded.scheduled_quantity,executed_quantity=0,updated_at=now();
  end loop;

  select public.confirm_installation_execution_visit_quantities(
    p_request_id,work_visit,coalesce(p_lines,'[]'::jsonb),p_remaining_action,p_schedule,p_notes
  ) into result;

  update public.installation_execution_visits
  set status='مؤكدة',confirmed_at=coalesce(confirmed_at,now()),confirmed_by=coalesce(confirmed_by,auth.uid()),
      selected_for_execution_at=null,selected_for_execution_by=null,updated_at=now()
  where id=any(ids);

  return coalesce(result,'{}'::jsonb)||jsonb_build_object('groupVisitIds',ids,'canonicalVisitId',work_visit);
end;
$function$
$base1$ THEN RAISE EXCEPTION 'P0932B_BASELINE_CHANGED_1'; END IF;
IF replace(pg_get_functiondef('public.confirm_installation_execution_visit_quantities(uuid,uuid,jsonb,text,jsonb,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $base2$CREATE OR REPLACE FUNCTION public.confirm_installation_execution_visit_quantities(p_request_id uuid, p_visit_id uuid, p_lines jsonb, p_remaining_action text, p_schedule jsonb DEFAULT NULL::jsonb, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.installation_requests%rowtype; v public.installation_execution_visits%rowtype; ids uuid[]; line jsonb; sid uuid; executed numeric; already numeric; requested numeric; sched numeric; total_remaining numeric:=0; remaining numeric; rec record; left_to_allocate numeric; nextv public.installation_execution_visits%rowtype;
begin
  if not public.has_screen_permission('installationCompletion','edit') then raise exception 'لا توجد صلاحية تأكيد تنفيذ المواعيد'; end if;
  select * into r from public.installation_requests where id=p_request_id for update; if not found then raise exception 'الموعد غير موجود'; end if;
  select * into v from public.installation_execution_visits where id=p_visit_id and installation_request_id=p_request_id for update; if not found then raise exception 'زيارة التنفيذ غير موجودة لهذا الموعد'; end if;
  ids:=public.get_installation_execution_group_visit_ids(p_request_id,v.id);
  if not exists(select 1 from public.installation_execution_visits x where x.id=any(ids) and x.status='بانتظار التأكيد') then raise exception 'زيارة التنفيذ ليست بانتظار التأكيد'; end if;
  for line in select * from jsonb_array_elements(coalesce(p_lines,'[]'::jsonb)) loop
    sid:=nullif(line->>'requestServiceId','')::uuid; executed:=greatest(coalesce((line->>'executedQuantity')::numeric,0),0);
    select quantity into requested from public.installation_request_services where id=sid and installation_request_id=p_request_id; if not found then raise exception 'خدمة غير صالحة داخل الموعد'; end if;
    select coalesce(sum(vs.scheduled_quantity),0) into sched from public.installation_execution_visit_services vs where vs.visit_id=any(ids) and vs.request_service_id=sid;
    if sched<=0 then raise exception 'الخدمة ليست ضمن زيارة التنفيذ الحالية'; end if;
    select coalesce(sum(vs.executed_quantity),0) into already from public.installation_execution_visit_services vs join public.installation_execution_visits x on x.id=vs.visit_id where x.installation_request_id=p_request_id and x.status='مؤكدة' and not(x.id=any(ids)) and vs.request_service_id=sid;
    if already+executed>requested then raise exception 'الكمية المنفذة تتجاوز المتبقي من الخدمة'; end if;
    left_to_allocate:=executed;
    for rec in select vs.visit_id,vs.scheduled_quantity from public.installation_execution_visit_services vs join public.installation_execution_visits x on x.id=vs.visit_id where vs.visit_id=any(ids) and vs.request_service_id=sid order by x.visit_no,x.scheduled_time,x.id::text loop
      update public.installation_execution_visit_services set executed_quantity=least(left_to_allocate,coalesce(rec.scheduled_quantity,0)),updated_at=now() where visit_id=rec.visit_id and request_service_id=sid;
      left_to_allocate:=greatest(left_to_allocate-coalesce(rec.scheduled_quantity,0),0);
    end loop;
    if left_to_allocate>0 then raise exception 'الكمية المنفذة تتجاوز الكمية المجدولة لهذه الزيارة'; end if;
    remaining:=greatest(requested-(already+executed),0); total_remaining:=total_remaining+remaining;
    insert into public.installation_execution_quantity_audit(installation_request_id,visit_id,request_service_id,scheduled_quantity,confirmed_quantity,remaining_quantity,action,notes)
    values(p_request_id,(select x.id from public.installation_execution_visits x where x.id=any(ids) order by x.visit_no limit 1),sid,sched,executed,remaining,case when remaining=0 then 'completed' else coalesce(p_remaining_action,'return_to_schedule') end,nullif(trim(coalesce(p_notes,'')),''));
  end loop;
  update public.installation_execution_visits set status='مؤكدة',confirmed_at=now(),confirmed_by=auth.uid(),confirmation_notes=nullif(trim(coalesce(p_notes,'')),''),selected_for_execution_at=null,selected_for_execution_by=null,updated_at=now() where id=any(ids);
  select * into nextv from public.installation_execution_visits where installation_request_id=p_request_id and not(id=any(ids)) and status='مجدولة' order by scheduled_date,scheduled_time,visit_no limit 1;
  if total_remaining=0 and nextv.id is null then update public.installation_requests set status='مكتمل',completed_at=coalesce(completed_at,now()),selected_for_execution_at=null,selected_for_execution_by=null where id=p_request_id;
  elsif nextv.id is not null then update public.installation_requests set status='مسند',scheduled_date=nextv.scheduled_date,scheduled_time=nextv.scheduled_time,installation_team_id=nextv.installation_team_id,assigned_technician_name=nextv.technician_name,completed_at=null where id=p_request_id;
  else update public.installation_requests set status='بانتظار الجدولة',scheduled_date=null,scheduled_time=null,installation_team_id=null,assigned_technician_name=null,completed_at=null where id=p_request_id; end if;
  return jsonb_build_object('status',case when total_remaining=0 and nextv.id is null then 'completed' when nextv.id is not null then 'existing_next_visit' else 'pending_schedule' end,'remainingQuantity',total_remaining,'groupVisits',cardinality(ids));
end;$function$
$base2$ THEN RAISE EXCEPTION 'P0932B_BASELINE_CHANGED_2'; END IF;
IF replace(pg_get_functiondef('public.create_sales_invoice_from_installation_group_v3(uuid,uuid,text,date,boolean)'::regprocedure),chr(13),'') IS DISTINCT FROM $base3$CREATE OR REPLACE FUNCTION public.create_sales_invoice_from_installation_group_v3(p_installation_request_id uuid, p_visit_id uuid, p_invoice_number text, p_invoice_date date, p_without_invoice boolean DEFAULT false)
 RETURNS sales_invoices
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.installation_requests%rowtype;
  v public.installation_execution_visits%rowtype;
  canon_visit public.installation_execution_visits%rowtype;
  ids uuid[];
  existing public.sales_invoices%rowtype;
  created public.sales_invoices%rowtype;
  amount numeric(14,2):=0;
  final_with_tax numeric(14,2):=0;
  cost numeric(14,2):=0;
  v_invoice_number text;
  display_request_number text;
begin
  if not public.has_screen_permission('salesInvoices','add') then raise exception 'لا توجد صلاحية إضافة فواتير المبيعات'; end if;
  if p_invoice_date is null then raise exception 'تاريخ الفاتورة مطلوب'; end if;
  if coalesce(p_without_invoice,false) then v_invoice_number:='NOINV-'||replace(gen_random_uuid()::text,'-','');
  else v_invoice_number:=trim(coalesce(p_invoice_number,'')); if nullif(v_invoice_number,'') is null then raise exception 'رقم الفاتورة مطلوب أو اختر بدون فاتورة'; end if; end if;

  select * into r from public.installation_requests where id=p_installation_request_id;
  if not found then raise exception 'طلب الموعد غير موجود'; end if;
  select * into v from public.installation_execution_visits where id=p_visit_id and installation_request_id=p_installation_request_id;
  if not found then raise exception 'زيارة التنفيذ غير موجودة لهذا الطلب'; end if;
  ids:=public.get_installation_execution_group_visit_ids(p_installation_request_id,v.id);
  if coalesce(cardinality(ids),0)=0 then ids:=array[v.id]; end if;
  select x.* into canon_visit from public.installation_execution_visits x where x.id=any(ids) order by x.visit_no,x.id::text limit 1;

  if exists(select 1 from public.installation_execution_visits x where x.id=any(ids) and (x.status<>'مؤكدة' or x.confirmed_at is null)) then raise exception 'لا يمكن تحويل مجموعة التنفيذ إلى فاتورة قبل تأكيد الكمية المنفذة بالكامل'; end if;
  if not public.can_access_installation_request_scope(r.representative_id,canon_visit.installation_team_id) then raise exception 'طلب الموعد خارج نطاق البيانات المسموح'; end if;
  select * into existing from public.sales_invoices where installation_execution_visit_id=any(ids) and status<>'ملغاة' order by created_at desc limit 1;
  if found then return existing; end if;
  if not coalesce(p_without_invoice,false) and exists(select 1 from public.sales_invoices si where si.invoice_number=v_invoice_number and si.status<>'ملغاة') then raise exception 'رقم الفاتورة مستخدم بالفعل'; end if;
  if exists(select 1 from public.sales_invoices si where si.installation_request_id=r.id and si.installation_execution_visit_id is null and si.status<>'ملغاة') then raise exception 'تم إصدار فاتورة كاملة لهذا الطلب بالفعل'; end if;

  select f.invoice_amount,f.final_amount_including_tax,f.installation_cost
  into amount,final_with_tax,cost
  from public.get_installation_execution_group_invoice_financials(p_installation_request_id,p_visit_id) f;

  display_request_number:=case when cardinality(ids)>1 then r.request_number else r.request_number||'-'||lpad(canon_visit.visit_no::text,2,'0') end;
  insert into public.sales_invoices(invoice_number,request_number,customer_id,representative_id,quotation_id,installation_request_id,installation_execution_visit_id,completion_report_id,invoice_amount,installation_expenses,invoice_date,source_type,status,is_without_invoice)
  values(v_invoice_number,display_request_number,r.customer_id,r.representative_id,null,r.id,canon_visit.id,null,amount,cost,p_invoice_date,'installation','صادرة',coalesce(p_without_invoice,false))
  returning * into created;

  update public.installation_request_collection set invoice_number=case when coalesce(p_without_invoice,false) then null else v_invoice_number end,updated_at=now() where installation_request_id=r.id;
  return created;
end;
$function$
$base3$ THEN RAISE EXCEPTION 'P0932B_BASELINE_CHANGED_3'; END IF;
IF replace(pg_get_functiondef('public.create_sales_invoice_from_installation_visit_v2(uuid,uuid,text,date,boolean)'::regprocedure),chr(13),'') IS DISTINCT FROM $base4$CREATE OR REPLACE FUNCTION public.create_sales_invoice_from_installation_visit_v2(p_installation_request_id uuid, p_visit_id uuid, p_invoice_number text, p_invoice_date date, p_without_invoice boolean DEFAULT false)
 RETURNS sales_invoices
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.installation_requests%rowtype;
  v public.installation_execution_visits%rowtype;
  canon_visit public.installation_execution_visits%rowtype;
  ids uuid[];
  existing public.sales_invoices%rowtype;
  created public.sales_invoices%rowtype;
  amount numeric(14,2):=0;
  final_with_tax numeric(14,2):=0;
  cost numeric(14,2):=0;
  v_invoice_number text;
begin
  if not public.has_screen_permission('salesInvoices','add') then raise exception 'لا توجد صلاحية إضافة فواتير المبيعات'; end if;
  if p_invoice_date is null then raise exception 'تاريخ الفاتورة مطلوب'; end if;
  if coalesce(p_without_invoice,false) then v_invoice_number:='NOINV-'||replace(gen_random_uuid()::text,'-','');
  else v_invoice_number:=trim(coalesce(p_invoice_number,'')); if nullif(v_invoice_number,'') is null then raise exception 'رقم الفاتورة مطلوب أو اختر بدون فاتورة'; end if; end if;

  select * into r from public.installation_requests where id=p_installation_request_id;
  if not found then raise exception 'طلب الموعد غير موجود'; end if;
  select * into v from public.installation_execution_visits where id=p_visit_id and installation_request_id=p_installation_request_id;
  if not found then raise exception 'زيارة التنفيذ غير موجودة لهذا الطلب'; end if;
  ids:=public.get_installation_execution_group_visit_ids(p_installation_request_id,v.id);
  if coalesce(cardinality(ids),0)=0 then ids:=array[v.id]; end if;
  select x.* into canon_visit from public.installation_execution_visits x where x.id=any(ids) order by x.visit_no,x.id::text limit 1;

  if exists(select 1 from public.installation_execution_visits x where x.id=any(ids) and (x.status<>'مؤكدة' or x.confirmed_at is null)) then raise exception 'لا يمكن تحويل مجموعة التنفيذ إلى فاتورة قبل تأكيد الكمية المنفذة بالكامل'; end if;
  if not public.can_access_installation_request_scope(r.representative_id,canon_visit.installation_team_id) then raise exception 'طلب الموعد خارج نطاق البيانات المسموح'; end if;
  select * into existing from public.sales_invoices where installation_execution_visit_id=any(ids) and status<>'ملغاة' order by created_at desc limit 1;
  if found then return existing; end if;
  if not coalesce(p_without_invoice,false) and exists(select 1 from public.sales_invoices si where si.invoice_number=v_invoice_number and si.status<>'ملغاة') then raise exception 'رقم الفاتورة مستخدم بالفعل'; end if;
  if exists(select 1 from public.sales_invoices si where si.installation_request_id=r.id and si.installation_execution_visit_id is null and si.status<>'ملغاة') then raise exception 'تم إصدار فاتورة كاملة لهذا الطلب بالفعل'; end if;

  select f.invoice_amount,f.final_amount_including_tax,f.installation_cost
  into amount,final_with_tax,cost
  from public.get_installation_execution_group_invoice_financials(p_installation_request_id,p_visit_id) f;

  insert into public.sales_invoices(invoice_number,request_number,customer_id,representative_id,quotation_id,installation_request_id,installation_execution_visit_id,completion_report_id,invoice_amount,installation_expenses,invoice_date,source_type,status,is_without_invoice)
  values(v_invoice_number,r.request_number||'-'||lpad(canon_visit.visit_no::text,2,'0'),r.customer_id,r.representative_id,null,r.id,canon_visit.id,null,amount,cost,p_invoice_date,'installation','صادرة',coalesce(p_without_invoice,false))
  returning * into created;

  update public.installation_request_collection set invoice_number=case when coalesce(p_without_invoice,false) then null else v_invoice_number end,updated_at=now() where installation_request_id=r.id;
  return created;
end;
$function$
$base4$ THEN RAISE EXCEPTION 'P0932B_BASELINE_CHANGED_4'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0931_append_confirmation_receipts(uuid,uuid,bigint,bigint,numeric,numeric,jsonb,uuid,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $base5$CREATE OR REPLACE FUNCTION public.daftra_p0931_append_confirmation_receipts(p_request uuid, p_visit uuid, p_revision bigint, p_generation bigint, p_expected_total numeric, p_expected_final numeric, p_expected_events jsonb, p_batch uuid, p_receipts jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); m jsonb; proof jsonb; r public.installation_requests%ROWTYPE;
 v public.installation_execution_visits%ROWTYPE; co public.installation_request_collection%ROWTYPE;
 item jsonb; idx int:=0; amt numeric; subtotal numeric:=0; running numeric;
 method text; ref text; key text; ph text; batch_hash text; stamp timestamptz;
 floor bigint; ev bigint; n bigint; result jsonb; eids jsonb; existing record;
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=uid AND is_active AND role='super_admin')
 OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE
 OR public.has_screen_permission('installationExecution','edit') IS NOT TRUE
 OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE
 THEN RAISE EXCEPTION 'P0931_RECEIPT_DENIED' USING ERRCODE='42501'; END IF;
 IF p_batch IS NULL OR p_expected_total IS NULL OR p_expected_total<0 OR p_expected_total<>round(p_expected_total,2)
 OR p_expected_final IS NULL OR p_expected_final<=0 OR p_expected_final<>round(p_expected_final,2)
 OR jsonb_typeof(p_expected_events) IS DISTINCT FROM 'array' OR jsonb_array_length(p_expected_events)>20
 OR jsonb_typeof(p_receipts) IS DISTINCT FROM 'array' OR jsonb_array_length(p_receipts) NOT BETWEEN 1 AND 20
 THEN RAISE EXCEPTION 'P0931_RECEIPT_INPUT'; END IF;
 -- Strict positive cent amounts, supported routes, no arbitrary fields or backdating.
 FOR item IN SELECT value FROM jsonb_array_elements(p_receipts) LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR NOT(item ?& ARRAY['amount','method','reference'])
  OR (SELECT count(*) FROM jsonb_object_keys(item))<>3
  OR jsonb_typeof(item->'amount') IS DISTINCT FROM 'string'
  OR coalesce(item->>'amount','') !~ '^[0-9]{1,10}[.][0-9]{2}$'
  OR (item->>'amount')::numeric<=0
  OR coalesce(item->>'method','') NOT IN ('نقدي','تحويل بنكي','بطاقة / شبكة')
  OR jsonb_typeof(item->'reference') NOT IN ('string','null')
  OR length(coalesce(item->>'reference',''))>200
  THEN RAISE EXCEPTION 'P0931_RECEIPT_INPUT'; END IF;
  subtotal:=subtotal+(item->>'amount')::numeric;
 END LOOP;
 IF p_expected_total+subtotal>p_expected_final THEN RAISE EXCEPTION 'P0931_RECEIPT_OVERPAYMENT'; END IF;
 IF (SELECT count(*) FROM jsonb_array_elements(p_receipts) x WHERE nullif(btrim(x->>'reference'),'') IS NOT NULL)
 <> (SELECT count(DISTINCT btrim(x->>'reference')) FROM jsonb_array_elements(p_receipts) x WHERE nullif(btrim(x->>'reference'),'') IS NOT NULL)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_REFERENCE_DUPLICATE'; END IF;
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 m:=public.daftra_p0931_confirmation_mode(p_request);
 IF m->>'selected_mode' IS DISTINCT FROM 'controlled' OR (m->>'revision')::bigint IS DISTINCT FROM p_revision
 OR (m->>'controlled_generation')::bigint IS DISTINCT FROM p_generation OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_MODE_HOLD'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0));
 PERFORM pg_advisory_xact_lock(hashtextextended(uid::text||':p0931:'||p_batch::text,0));
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 SELECT * INTO STRICT co FROM public.installation_request_collection WHERE installation_request_id=p_request FOR UPDATE;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.completed_at IS NULL OR v.confirmed_at IS NOT NULL
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 OR (v.completed_at AT TIME ZONE 'Asia/Riyadh')::date>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
 OR date_trunc('month',v.completed_at AT TIME ZONE 'Asia/Riyadh')<>date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh')
 OR (v.collection_at IS NULL AND r.collection_at IS NULL)
 OR nullif(btrim(co.invoice_number),'') IS NOT NULL
 OR petatoe_p0913.correction_active_finance(p_request) OR petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL
 OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.sales_invoices q WHERE q.installation_request_id=p_request AND q.status IS DISTINCT FROM 'ملغاة')
 THEN RAISE EXCEPTION 'P0931_RECEIPT_SCOPE_HOLD'; END IF;
 batch_hash:=encode(sha256(convert_to(jsonb_build_object('request',p_request,'visit',p_visit,'revision',p_revision,
 'generation',p_generation,'expectedTotal',p_expected_total,'expectedFinal',p_expected_final,'expectedEvents',p_expected_events,'receipts',p_receipts)::text,'UTF8')),'hex');
 -- A completed exact batch may be read back; partial or changed replay is denied.
 SELECT count(*) INTO n FROM public.installation_financial_operations o
 WHERE o.user_id=uid AND o.operation_key LIKE 'p0931:'||p_batch::text||':%';
 IF n>0 THEN
  IF n<>jsonb_array_length(p_receipts) OR EXISTS(SELECT 1 FROM public.installation_financial_operations o
   WHERE o.user_id=uid AND o.operation_key LIKE 'p0931:'||p_batch::text||':%'
   AND (o.installation_request_id IS DISTINCT FROM p_request OR o.installation_execution_visit_id IS DISTINCT FROM p_visit
   OR o.result->>'batchHash' IS DISTINCT FROM batch_hash))
  THEN RAISE EXCEPTION 'P0931_RECEIPT_REPLAY_HOLD'; END IF;
  proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
  IF proof->>'state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'P0931_RECEIPT_REPLAY_READ_HOLD'; END IF;
  RETURN proof||jsonb_build_object('batchId',p_batch,'replay',true);
 END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY ord),'[]'::jsonb) INTO eids FROM jsonb_array_elements(proof->'rows') WITH ORDINALITY z(x,ord);
 IF proof->>'state' NOT IN ('verified','uncollected') OR proof->>'total' IS NULL
 OR (proof->>'total')::numeric IS DISTINCT FROM p_expected_total OR co.amount_collected IS DISTINCT FROM p_expected_total
 OR r.final_amount IS DISTINCT FROM p_expected_final OR eids IS DISTINCT FROM p_expected_events
 OR jsonb_array_length(eids)+jsonb_array_length(p_receipts)>20
 THEN RAISE EXCEPTION 'P0931_RECEIPT_HISTORY_OR_TOTAL_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_receipts) x JOIN public.installation_collection_events e ON e.request_id=p_request AND e.new_reference=nullif(btrim(x->>'reference'),''))
 THEN RAISE EXCEPTION 'P0931_RECEIPT_REFERENCE_DUPLICATE'; END IF;
 running:=p_expected_total;
 FOR item IN SELECT value FROM jsonb_array_elements(p_receipts) LOOP
  idx:=idx+1;amt:=(item->>'amount')::numeric;method:=item->>'method';ref:=nullif(btrim(item->>'reference'),'');
  key:='p0931:'||p_batch::text||':'||idx::text;
  ph:=md5(jsonb_build_object('requestId',p_request,'visitId',p_visit,'amount',amt,'paymentMethod',method,'reference',ref,'batchHash',batch_hash,'index',idx)::text);
  PERFORM public.assert_installation_financial_replay_guard(key,'collection',ph);
  SELECT coalesce(max(event_id),0) INTO floor FROM public.installation_collection_events WHERE request_id=p_request AND transaction_id=pg_current_xact_id();
  stamp:=clock_timestamp();
  UPDATE public.installation_request_collection SET amount_collected=running+amt,
    collection_status=CASE WHEN running+amt=r.final_amount THEN 'محصل بالكامل' ELSE 'محصل جزئيًا' END,
    payment_method=method,collection_reference=ref,collected_at=stamp,collected_by=uid,updated_at=stamp
  WHERE installation_request_id=p_request;
  SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND transaction_id=pg_current_xact_id() AND event_id>floor;
  IF n<>1 OR NOT EXISTS(SELECT 1 FROM public.installation_collection_events WHERE event_id=ev AND old_amount=running AND new_amount=running+amt AND actor_id=uid AND new_collected_by=uid AND new_collected_at=stamp AND new_method=method AND new_reference IS NOT DISTINCT FROM ref)
  THEN RAISE EXCEPTION 'P0931_RECEIPT_CAPTURE_HOLD'; END IF;
  running:=running+amt;
  result:=jsonb_build_object('ok',true,'amountCollected',running,'paymentMethod',method,'collectionAt',stamp,'visitIds',jsonb_build_array(p_visit),'batchHash',batch_hash);
  INSERT INTO public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
  VALUES(uid,key,'collection',p_request,p_visit,ph,result);
  INSERT INTO public.installation_collection_receipt_evidence(event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,amount,payment_method,collected_at)
  VALUES(ev,uid,key,ph,p_request,p_visit,ARRAY[p_visit],amt,method,stamp);
 END LOOP;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 IF proof->>'state' IS DISTINCT FROM 'verified' OR (proof->>'total')::numeric IS DISTINCT FROM running THEN RAISE EXCEPTION 'P0931_RECEIPT_FINAL_READ_HOLD'; END IF;
 RETURN proof||jsonb_build_object('batchId',p_batch,'replay',false);
END;
$function$
$base5$ THEN RAISE EXCEPTION 'P0932B_BASELINE_CHANGED_5'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0931_confirmation_receipts(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base6$CREATE OR REPLACE FUNCTION public.daftra_p0931_confirmation_receipts(p_request uuid, p_visit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE mode jsonb; ids uuid[]; co public.installation_request_collection%ROWTYPE;
 rows jsonb; observed bigint; receipts bigint; bad bigint; total numeric; last_amount numeric; last_method text; genesis bigint; reset_id bigint; replacement petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
 mode:=public.daftra_p0931_confirmation_mode(p_request);
 IF mode->>'selected_mode' IS DISTINCT FROM 'controlled'
 OR NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=p_visit AND v.installation_request_id=p_request AND v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.confirmed_at IS NULL)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_SCOPE_HOLD' USING ERRCODE='42501'; END IF;
 ids:=public.get_installation_execution_group_visit_ids(p_request,p_visit);
 IF coalesce(cardinality(ids),0)<>1 OR NOT coalesce(p_visit=ANY(ids),false)
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 SELECT * INTO co FROM public.installation_request_collection WHERE installation_request_id=p_request;
 SELECT * INTO replacement FROM petatoe_p0913.correction_cycles c WHERE c.request_id=p_request AND c.state='released' AND c.replacement_issue IS NULL AND c.replacement_local_invoice IS NULL;
 IF FOUND THEN
  IF replacement.actor IS DISTINCT FROM auth.uid() OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=auth.uid() AND u.is_active AND u.role='super_admin')
  OR public.has_screen_permission('installationExecution','edit') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE
  OR replacement.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR replacement.dispatch_claimed_at IS NULL OR replacement.release_at IS NULL OR replacement.receipt_boundary IS NULL
  OR replacement.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(replacement.origin::text,'UTF8')),'hex')
  OR replacement.remote_refund IS NULL OR replacement.refund_journal IS NULL OR replacement.financial_verified_at IS NULL
  OR (SELECT count(*) FROM petatoe_p0913.correction_receipts c WHERE c.cycle_id=replacement.id AND c.reverse_payment IS NOT NULL AND c.reverse_journal IS NOT NULL)<>replacement.receipt_count
  OR NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=replacement.original_invoice AND i.status='ملغاة' AND i.installation_request_id=p_request)
  OR petatoe_p0913.correction_active_finance(p_request)
  OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request AND e.event_id>replacement.receipt_boundary)
  OR EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.request_id=p_request)
  OR co.amount_collected IS NULL OR co.amount_collected>999999999999.99 OR co.amount_collected<0 OR co.amount_collected<>round(co.amount_collected,2) OR nullif(btrim(co.invoice_number),'') IS NOT NULL
  OR (co.amount_collected>0 AND coalesce(co.payment_method,'') NOT IN ('نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة'))
  THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false);END IF;
  RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','replacement_draft','rows','[]'::jsonb,'total',to_char(co.amount_collected,'FM999999999999990.00'),'method',co.payment_method,'cycleId',replacement.id,'dispatchAllowed',false);
 END IF;
 -- Only the earliest pristine zero INSERT is initialization, not a receipt.
 SELECT e.event_id INTO genesis FROM public.installation_collection_events e
 WHERE e.request_id=p_request AND e.event_id=(SELECT min(z.event_id) FROM public.installation_collection_events z WHERE z.request_id=p_request)
 AND e.change_kind='INSERT' AND e.old_amount IS NULL AND e.new_amount=0
 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id);
 reset_id:=petatoe_p0913.preissue_receipt_floor(p_request);
 IF reset_id>0 THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.preissue_collection_revisions a JOIN public.installation_collection_events e ON e.event_id=a.reset_event
    WHERE a.reset_event=reset_id AND a.request_id=p_request AND a.visit_id=p_visit AND e.request_id=p_request AND e.change_kind='UPDATE' AND e.actor_id=a.actor_id AND e.old_amount=a.old_total AND e.new_amount=0 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
    AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) THEN
    RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
  genesis:=reset_id;
 END IF;
 SELECT count(*) INTO observed FROM (SELECT 1 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0) AND NOT (petatoe_p0913.card_label_only(e) AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) LIMIT 1001) x;
 SELECT count(*) INTO receipts FROM (SELECT 1 FROM public.installation_collection_receipt_evidence WHERE request_id=p_request AND event_id>coalesce(genesis,0) LIMIT 21) x;
 IF observed=0 AND receipts=0 AND coalesce(co.amount_collected,0)=0 AND co.payment_method IS NULL AND co.collection_reference IS NULL AND co.collected_at IS NULL AND co.collected_by IS NULL THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','uncollected','rows','[]'::jsonb,'total','0.00','dispatchAllowed',false); END IF;
 IF observed<>receipts OR receipts NOT BETWEEN 1 AND 20 THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 WITH chain AS (
 SELECT e.*,lag(e.new_amount,1,0::numeric) OVER(ORDER BY e.event_id) prior,
 lag(e.new_method) OVER(ORDER BY e.event_id) prior_method,
 lag(e.new_reference) OVER(ORDER BY e.event_id) prior_reference,
 lag(e.new_collected_at) OVER(ORDER BY e.event_id) prior_stamp,
 lag(e.new_collected_by) OVER(ORDER BY e.event_id) prior_actor,
 petatoe_p0913.card_label_only(e) label_only
 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0)
 )
 SELECT count(*) INTO bad FROM chain e LEFT JOIN public.installation_collection_receipt_evidence r ON r.event_id=e.event_id
 WHERE CASE WHEN e.label_only AND r.event_id IS NULL THEN
 NOT (e.old_amount IS NOT DISTINCT FROM e.prior AND e.old_method IS NOT DISTINCT FROM e.prior_method
 AND e.old_reference IS NOT DISTINCT FROM e.prior_reference AND e.old_collected_at IS NOT DISTINCT FROM e.prior_stamp
 AND e.old_collected_by IS NOT DISTINCT FROM e.prior_actor)
 ELSE r.event_id IS NULL OR e.change_kind NOT IN ('INSERT','UPDATE') OR (e.change_kind='UPDATE' AND e.old_amount IS NULL)
 OR coalesce(e.old_amount,0) IS DISTINCT FROM e.prior OR e.new_amount IS NULL
 OR e.new_amount-coalesce(e.old_amount,0) IS DISTINCT FROM r.amount OR r.amount<=0 OR r.amount<>round(r.amount,2)
 OR r.request_id IS DISTINCT FROM p_request OR r.anchor_visit_id IS DISTINCT FROM p_visit
 OR r.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR e.actor_id IS DISTINCT FROM r.actor_id
 OR e.new_collected_by IS DISTINCT FROM r.actor_id OR e.new_collected_at IS DISTINCT FROM r.collected_at
 OR e.new_method IS DISTINCT FROM r.payment_method
 OR r.payment_method NOT IN ('نقدي','تحويل','تحويل بنكي','بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة')
 OR NOT EXISTS(SELECT 1 FROM public.installation_financial_operations o
 WHERE o.user_id=r.actor_id AND o.operation_key=r.operation_key AND o.operation_type='collection'
 AND o.payload_hash=r.payload_hash AND o.installation_request_id=p_request AND o.installation_execution_visit_id=p_visit
 AND o.result->'amountCollected'=to_jsonb(e.new_amount) AND o.result->>'paymentMethod'=r.payment_method) END;
 SELECT sum(r.amount),jsonb_agg(jsonb_build_object('eventId',r.event_id::text,'amount',to_char(r.amount,'FM999999999999990.00'),
 'method',r.payment_method,'reference',e.new_reference,'collectedAt',r.collected_at) ORDER BY r.event_id)
 INTO total,rows FROM public.installation_collection_receipt_evidence r JOIN public.installation_collection_events e ON e.event_id=r.event_id
 WHERE r.request_id=p_request AND r.event_id>coalesce(genesis,0);
 SELECT new_amount,new_method INTO last_amount,last_method FROM public.installation_collection_events
 WHERE request_id=p_request ORDER BY event_id DESC LIMIT 1;
 IF bad<>0 OR jsonb_array_length(rows) IS DISTINCT FROM receipts OR total IS DISTINCT FROM co.amount_collected OR total IS DISTINCT FROM last_amount OR co.payment_method IS DISTINCT FROM last_method THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','verified','rows',rows,
 'total',to_char(total,'FM999999999999990.00'),'dispatchAllowed',false);
END;
$function$
$base6$ THEN RAISE EXCEPTION 'P0932B_BASELINE_CHANGED_6'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0931_correct_confirmation_receipt(uuid,uuid,bigint,bigint,uuid,jsonb,numeric,bigint,numeric,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $base7$CREATE OR REPLACE FUNCTION public.daftra_p0931_correct_confirmation_receipt(p_request uuid, p_visit uuid, p_revision bigint, p_generation bigint, p_batch uuid, p_expected_events jsonb, p_expected_total numeric, p_target_event bigint, p_new_amount numeric, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 uid uuid:=auth.uid(); m jsonb; proof jsonb; actual_events jsonb; row_data jsonb; target jsonb; prior petatoe_p0913.preissue_collection_revisions%ROWTYPE;
 r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; co public.installation_request_collection%ROWTYPE;
 old_total numeric; new_total numeric; amt numeric; running numeric:=0; method text; ref text; stamp timestamptz; key text; ph text; digest text; boundary bigint; ev bigint; n bigint; idx int:=0; expected_rows jsonb:='[]'; day date; reason_text text:=btrim(coalesce(p_reason,''));
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=uid AND is_active AND role='super_admin')
 OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE OR public.has_screen_permission('installationExecution','edit') IS NOT TRUE
 OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE THEN RAISE EXCEPTION 'P09_PREISSUE_DENIED' USING ERRCODE='42501';END IF;
 IF p_batch IS NULL OR p_request IS NULL OR p_visit IS NULL OR p_target_event IS NULL OR p_target_event<=0
 OR p_expected_total IS NULL OR p_expected_total<=0 OR p_expected_total<>round(p_expected_total,2) OR p_expected_total>9999999999.99
 OR p_new_amount IS NULL OR p_new_amount<0 OR p_new_amount<>round(p_new_amount,2) OR p_new_amount>9999999999.99
 OR jsonb_typeof(p_expected_events) IS DISTINCT FROM 'array' OR jsonb_array_length(p_expected_events) NOT BETWEEN 1 AND 20
 OR length(reason_text) NOT BETWEEN 3 AND 500 THEN RAISE EXCEPTION 'P09_PREISSUE_INPUT';END IF;
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 m:=public.daftra_p0931_confirmation_mode(p_request);
 IF m->>'selected_mode' IS DISTINCT FROM 'controlled' OR m->>'revision' IS DISTINCT FROM p_revision::text
 OR m->>'controlled_generation' IS DISTINCT FROM p_generation::text OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
 THEN RAISE EXCEPTION 'P09_PREISSUE_MODE_HOLD';END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P09_PREISSUE_BUSY';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('p09:preissue:'||p_batch::text,0));
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 SELECT * INTO STRICT co FROM public.installation_request_collection WHERE installation_request_id=p_request FOR UPDATE;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.confirmed_at IS NOT NULL OR day IS NULL OR day>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
 OR date_trunc('month',day::timestamp)<>date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh')
 OR (v.collection_at IS NULL AND r.collection_at IS NULL)
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 OR public.get_installation_execution_group_visit_ids(p_request,p_visit) IS DISTINCT FROM ARRAY[p_visit]
 OR nullif(btrim(co.invoice_number),'') IS NOT NULL
 OR EXISTS(SELECT 1 FROM public.p10_contract_sessions WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_amount_correction WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE request_id=p_request AND expires_at>clock_timestamp())
 OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_visits WHERE visit_id=p_visit)
 OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger WHERE kind='invoice' AND plan->>'requestId'=p_request::text)
 THEN RAISE EXCEPTION 'P09_PREISSUE_SCOPE_HOLD';END IF;
 digest:=encode(sha256(convert_to(jsonb_build_object('request',p_request,'visit',p_visit,'revision',p_revision,'generation',p_generation,'events',p_expected_events,'total',p_expected_total,'target',p_target_event,'newAmount',p_new_amount,'reason',reason_text)::text,'UTF8')),'hex');
 SELECT * INTO prior FROM petatoe_p0913.preissue_collection_revisions WHERE batch_id=p_batch;
 IF FOUND THEN
  IF prior.request_id<>p_request OR prior.visit_id<>p_visit OR prior.actor_id<>uid OR prior.expected_hash<>digest
    OR petatoe_p0913.preissue_receipt_floor(p_request)<>prior.reset_event THEN RAISE EXCEPTION 'P09_PREISSUE_REPLAY_HOLD';END IF;
  proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
  IF proof->>'state' NOT IN ('verified','uncollected') OR (proof->>'total')::numeric IS DISTINCT FROM prior.new_total THEN RAISE EXCEPTION 'P09_PREISSUE_REPLAY_READ_HOLD';END IF;
  RETURN proof||jsonb_build_object('batchId',p_batch,'replay',true);
 END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 IF proof->>'state' IS DISTINCT FROM 'verified' OR (proof->>'total')::numeric IS DISTINCT FROM p_expected_total OR co.amount_collected IS DISTINCT FROM p_expected_total THEN RAISE EXCEPTION 'P09_PREISSUE_HISTORY_HOLD';END IF;
 SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY ord),'[]'::jsonb) INTO actual_events FROM jsonb_array_elements(proof->'rows') WITH ORDINALITY z(x,ord);
 IF actual_events IS DISTINCT FROM p_expected_events THEN RAISE EXCEPTION 'P09_PREISSUE_HISTORY_HOLD';END IF;
 SELECT x INTO STRICT target FROM jsonb_array_elements(proof->'rows') x WHERE x->>'eventId'=p_target_event::text;
 old_total:=p_expected_total;new_total:=old_total-(target->>'amount')::numeric+p_new_amount;
 IF p_new_amount=(target->>'amount')::numeric OR r.final_amount IS NULL OR new_total<0 OR new_total>r.final_amount THEN RAISE EXCEPTION 'P09_PREISSUE_AMOUNT_HOLD';END IF;
 FOR row_data IN SELECT value FROM jsonb_array_elements(proof->'rows') LOOP
  stamp:=(row_data->>'collectedAt')::timestamptz;
  IF stamp IS NULL OR (stamp AT TIME ZONE 'Asia/Riyadh')::date<day OR stamp>clock_timestamp() THEN RAISE EXCEPTION 'P09_PREISSUE_RECEIPT_DATE_HOLD';END IF;
 END LOOP;
 SELECT coalesce(max(event_id),0) INTO boundary FROM public.installation_collection_events WHERE request_id=p_request;
 UPDATE public.installation_request_collection SET amount_collected=0,collection_status='غير محصل',payment_method=NULL,collection_reference=NULL,collected_at=NULL,collected_by=NULL,updated_at=clock_timestamp() WHERE installation_request_id=p_request;
 SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND event_id>boundary AND transaction_id=pg_current_xact_id() AND change_kind='UPDATE' AND old_amount=old_total AND new_amount=0 AND actor_id=uid AND new_method IS NULL AND new_reference IS NULL AND new_collected_at IS NULL AND new_collected_by IS NULL;
 IF n<>1 THEN RAISE EXCEPTION 'P09_PREISSUE_RESET_CAPTURE_HOLD';END IF;
 INSERT INTO petatoe_p0913.preissue_collection_revisions(batch_id,request_id,visit_id,actor_id,reset_event,target_event,old_total,new_total,old_amount,new_amount,previous_proof,expected_hash,reason)
 VALUES(p_batch,p_request,p_visit,uid,ev,p_target_event,old_total,new_total,(target->>'amount')::numeric,p_new_amount,proof,digest,reason_text);
 boundary:=ev;
 FOR row_data IN SELECT value FROM jsonb_array_elements(proof->'rows') LOOP
  amt:=CASE WHEN row_data->>'eventId'=p_target_event::text THEN p_new_amount ELSE (row_data->>'amount')::numeric END;
  IF amt=0 THEN CONTINUE;END IF;
  idx:=idx+1;method:=row_data->>'method';ref:=row_data->>'reference';stamp:=(row_data->>'collectedAt')::timestamptz;
  key:='p09-preissue:'||p_batch::text||':'||idx::text;
  ph:=md5(jsonb_build_object('revision',digest,'sourceEvent',row_data->>'eventId','amount',amt,'method',method,'collectedAt',stamp,'reference',ref)::text);
  PERFORM public.assert_installation_financial_replay_guard(key,'collection',ph);
  UPDATE public.installation_request_collection SET amount_collected=running+amt,collection_status=CASE WHEN running+amt=r.final_amount THEN 'محصل بالكامل' ELSE 'محصل جزئيًا' END,payment_method=method,collection_reference=ref,collected_at=stamp,collected_by=uid,updated_at=clock_timestamp() WHERE installation_request_id=p_request;
  SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND event_id>boundary AND transaction_id=pg_current_xact_id() AND old_amount=running AND new_amount=running+amt AND actor_id=uid AND new_collected_by=uid AND new_collected_at=stamp AND new_method=method AND new_reference IS NOT DISTINCT FROM ref;
  IF n<>1 THEN RAISE EXCEPTION 'P09_PREISSUE_RECEIPT_CAPTURE_HOLD';END IF;
  running:=running+amt;boundary:=ev;
  INSERT INTO public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
  VALUES(uid,key,'collection',p_request,p_visit,ph,jsonb_build_object('ok',true,'amountCollected',running,'paymentMethod',method,'collectionAt',stamp,'visitIds',jsonb_build_array(p_visit),'preissueCorrection',p_batch,'supersededEvent',row_data->>'eventId'));
  INSERT INTO public.installation_collection_receipt_evidence(event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,amount,payment_method,collected_at)
  VALUES(ev,uid,key,ph,p_request,p_visit,ARRAY[p_visit],amt,method,stamp);
  expected_rows:=expected_rows||jsonb_build_array(jsonb_build_object('eventId',ev::text,'amount',to_char(amt,'FM999999999999990.00'),'method',method,'reference',ref,'collectedAt',stamp));
 END LOOP;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 IF running<>new_total OR proof->>'state' IS DISTINCT FROM (CASE WHEN new_total=0 THEN 'uncollected' ELSE 'verified' END) OR (proof->>'total')::numeric IS DISTINCT FROM new_total OR proof->'rows' IS DISTINCT FROM expected_rows THEN RAISE EXCEPTION 'P09_PREISSUE_FINAL_READ_HOLD';END IF;
 RETURN proof||jsonb_build_object('batchId',p_batch,'replay',false);
END $function$
$base7$ THEN RAISE EXCEPTION 'P0932B_BASELINE_CHANGED_7'; END IF;
IF replace(pg_get_functiondef('public.reconcile_installation_collection_stage_for_completion(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base8$CREATE OR REPLACE FUNCTION public.reconcile_installation_collection_stage_for_completion(p_request_id uuid, p_visit_id uuid)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.installation_requests%rowtype;
  v public.installation_execution_visits%rowtype;
  ids uuid[];
  stage_stamp timestamptz;
  collection_stamp timestamptz;
begin
  if p_request_id is null or p_visit_id is null then
    raise exception 'بيانات زيارة التنفيذ غير مكتملة';
  end if;

  select * into r
  from public.installation_requests
  where id=p_request_id
  for update;
  if not found then raise exception 'الموعد غير موجود'; end if;

  select * into v
  from public.installation_execution_visits
  where id=p_visit_id and installation_request_id=p_request_id
  for update;
  if not found then raise exception 'زيارة التنفيذ غير موجودة لهذا الموعد'; end if;

  ids:=public.get_installation_execution_group_visit_ids(p_request_id,p_visit_id);
  if coalesce(cardinality(ids),0)=0 then ids:=array[p_visit_id]; end if;

  -- Prefer an already-recorded execution-stage timestamp. If one sibling has it,
  -- synchronize the whole same-day execution group.
  select min(x.collection_at) into stage_stamp
  from public.installation_execution_visits x
  where x.id=any(ids) and x.collection_at is not null;

  stage_stamp:=coalesce(stage_stamp,r.collection_at);

  -- collected_at is the audit proof that the collection stage was actually
  -- confirmed. amount/payment values may be edited later in Completion and are
  -- therefore intentionally NOT sufficient to manufacture a stage timestamp.
  select c.collected_at into collection_stamp
  from public.installation_request_collection c
  where c.installation_request_id=p_request_id;

  stage_stamp:=coalesce(stage_stamp,collection_stamp);

  if stage_stamp is null then
    raise exception 'يجب تأكيد مرحلة التحصيل قبل اعتماد الكمية وإنشاء الفاتورة';
  end if;

  update public.installation_execution_visits
  set collection_at=coalesce(collection_at,stage_stamp),updated_at=now()
  where id=any(ids) and collection_at is null;

  update public.installation_requests
  set collection_at=coalesce(collection_at,stage_stamp)
  where id=p_request_id and collection_at is null;

  return stage_stamp;
end;
$function$
$base8$ THEN RAISE EXCEPTION 'P0932B_BASELINE_CHANGED_8'; END IF;
END $check$;
CREATE FUNCTION petatoe_p0913.confirmation_scope_p0932(p_request uuid,p_visit uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $fn$
 SELECT auth.uid() IS NOT NULL AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=auth.uid() AND u.is_active)
 AND public.has_screen_permission('installationCompletion','view') IS TRUE
 AND public.has_screen_permission('installationCompletion','edit') IS TRUE
 AND EXISTS(SELECT 1 FROM public.installation_requests r JOIN public.installation_execution_visits a ON a.installation_request_id=r.id
 WHERE r.id=p_request AND a.id=p_visit
 AND public.can_access_installation_request_scope(r.representative_id,a.installation_team_id) IS TRUE
 AND NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v
 WHERE v.id=ANY(public.get_installation_execution_group_visit_ids(p_request,p_visit))
 AND (v.installation_request_id<>r.id OR public.can_access_installation_request_scope(r.representative_id,v.installation_team_id) IS NOT TRUE)))
 $fn$;
CREATE FUNCTION petatoe_p0913.no_invoice_allowed_p0932() RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $fn$
 SELECT public.has_screen_permission('daftraConfirmNoInvoice','view') IS TRUE
 AND public.has_screen_permission('daftraConfirmNoInvoice','add') IS TRUE
 AND public.has_screen_permission('salesInvoices','add') IS TRUE
 $fn$;
CREATE FUNCTION petatoe_p0913.receipt_allowed_p0932() RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $fn$
 SELECT public.has_screen_permission('installationExecution','edit') IS TRUE
 AND ((petatoe_p0913.no_invoice_allowed_p0932()) OR (public.has_screen_permission('daftraIssueInvoice','view') IS TRUE AND public.has_screen_permission('daftraIssueInvoice','add') IS TRUE))
 $fn$;
REVOKE ALL ON FUNCTION petatoe_p0913.confirmation_scope_p0932(uuid,uuid),petatoe_p0913.no_invoice_allowed_p0932(),petatoe_p0913.receipt_allowed_p0932() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.confirm_installation_execution_and_create_invoice_safe_v1(p_request_id uuid, p_visit_id uuid, p_grouped boolean DEFAULT false, p_lines jsonb DEFAULT '[]'::jsonb, p_remaining_action text DEFAULT NULL::text, p_schedule jsonb DEFAULT NULL::jsonb, p_notes text DEFAULT NULL::text, p_invoice_number text DEFAULT NULL::text, p_invoice_date date DEFAULT CURRENT_DATE, p_without_invoice boolean DEFAULT false, p_operation_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid:=auth.uid(); op_key text:=nullif(btrim(coalesce(p_operation_key,'')),''); payload_hash text; existing public.installation_financial_operations%rowtype; result jsonb; local_cycle uuid;
begin
  if uid is null then raise exception 'جلسة المستخدم غير صالحة'; end if; if op_key is null then raise exception 'معرّف العملية المالية مطلوب'; end if;
  IF petatoe_p0913.confirmation_scope_p0932(p_request_id,p_visit_id) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
  IF coalesce(p_without_invoice,false) AND petatoe_p0913.no_invoice_allowed_p0932() IS NOT TRUE THEN RAISE EXCEPTION 'P0932_NO_INVOICE_DENIED' USING ERRCODE='42501'; END IF;
  payload_hash:=md5(jsonb_build_object('requestId',p_request_id,'visitId',p_visit_id,'grouped',coalesce(p_grouped,false),'lines',coalesce(p_lines,'[]'::jsonb),'remainingAction',coalesce(p_remaining_action,''),'schedule',coalesce(p_schedule,'null'::jsonb),'notes',coalesce(p_notes,''),'invoiceNumber',coalesce(p_invoice_number,''),'invoiceDate',p_invoice_date,'withoutInvoice',coalesce(p_without_invoice,false))::text);
  perform pg_advisory_xact_lock(hashtextextended(uid::text||':'||op_key,0));
  select * into existing from public.installation_financial_operations where user_id=uid and operation_key=op_key;
  if found then if existing.operation_type<>'quantity_invoice' or existing.payload_hash<>payload_hash then raise exception 'تمت إعادة استخدام معرّف العملية ببيانات مختلفة'; end if; return existing.result||jsonb_build_object('idempotentReplay',true); end if;
  perform public.assert_installation_financial_replay_guard(op_key,'quantity_invoice',payload_hash);
  if coalesce(p_without_invoice,false) then local_cycle:=petatoe_p0913.prepare_no_invoice_correction(p_request_id,p_visit_id,p_remaining_action,p_invoice_number); end if;
  if coalesce(p_grouped,false) then
    result:=public.confirm_installation_execution_group_and_create_invoice_v5(p_request_id,p_visit_id,coalesce(p_lines,'[]'::jsonb),p_remaining_action,p_schedule,p_notes,p_invoice_number,p_invoice_date,p_without_invoice);
  else
    result:=public.confirm_installation_execution_visit_and_create_invoice_v4(p_request_id,p_visit_id,coalesce(p_lines,'[]'::jsonb),p_remaining_action,p_schedule,p_notes,p_invoice_number,p_invoice_date,p_without_invoice);
  end if;
  perform petatoe_p0913.finish_no_invoice_correction(local_cycle,result);
  insert into public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
  values(uid,op_key,'quantity_invoice',p_request_id,p_visit_id,payload_hash,coalesce(result,'{}'::jsonb));
  return coalesce(result,'{}'::jsonb);
end; $function$;
CREATE OR REPLACE FUNCTION public.confirm_installation_execution_group_quantities_v2(p_request_id uuid, p_anchor_visit_id uuid, p_lines jsonb, p_remaining_action text, p_schedule jsonb DEFAULT NULL::jsonb, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  ids uuid[];
  work_visit uuid;
  line jsonb;
  service_id uuid;
  scheduled_total numeric;
  result jsonb;
begin
  IF petatoe_p0913.confirmation_scope_p0932(p_request_id,p_anchor_visit_id) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
  if not public.has_screen_permission('installationCompletion','edit') then
    raise exception 'لا توجد صلاحية تأكيد تنفيذ المواعيد';
  end if;
  if p_request_id is null or p_anchor_visit_id is null then
    raise exception 'بيانات مجموعة التنفيذ غير مكتملة';
  end if;

  ids:=public.get_installation_execution_group_visit_ids(p_request_id,p_anchor_visit_id);
  if coalesce(cardinality(ids),0)=0 then ids:=array[p_anchor_visit_id]; end if;

  if exists(
    select 1 from public.sales_invoices si
    where si.installation_request_id=p_request_id
      and si.installation_execution_visit_id=any(ids)
      and si.status<>'ملغاة'
  ) then
    raise exception 'تم إصدار فاتورة لمجموعة التنفيذ بالفعل';
  end if;

  select v.id into work_visit
  from public.installation_execution_visits v
  where v.id=any(ids)
  order by case when v.status='بانتظار التأكيد' then 0 else 1 end,v.visit_no,v.id::text
  limit 1;
  if work_visit is null then raise exception 'تعذر تحديد زيارة مجموعة التنفيذ'; end if;

  -- Normalize any partially-confirmed sibling state back into one atomic group confirmation.
  update public.installation_execution_visits
  set status='بانتظار التأكيد',confirmed_at=null,confirmed_by=null,updated_at=now()
  where id=any(ids) and status in ('بانتظار التأكيد','مؤكدة');

  update public.installation_execution_visit_services
  set executed_quantity=0,updated_at=now()
  where visit_id=any(ids);

  -- The working visit carries the group's aggregate scheduled quantity. This lets the
  -- existing, well-tested remaining-quantity routing run once for the whole visit group.
  for line in select * from jsonb_array_elements(coalesce(p_lines,'[]'::jsonb)) loop
    service_id:=(line->>'requestServiceId')::uuid;
    select least(
      coalesce((select quantity from public.installation_request_services where id=service_id and installation_request_id=p_request_id),0),
      coalesce(sum(vs.scheduled_quantity),0)
    ) into scheduled_total
    from public.installation_execution_visit_services vs
    where vs.visit_id=any(ids) and vs.request_service_id=service_id;

    insert into public.installation_execution_visit_services(visit_id,request_service_id,scheduled_quantity,executed_quantity)
    values(work_visit,service_id,coalesce(scheduled_total,0),0)
    on conflict(visit_id,request_service_id) do update
      set scheduled_quantity=excluded.scheduled_quantity,executed_quantity=0,updated_at=now();
  end loop;

  select public.confirm_installation_execution_visit_quantities(
    p_request_id,work_visit,coalesce(p_lines,'[]'::jsonb),p_remaining_action,p_schedule,p_notes
  ) into result;

  update public.installation_execution_visits
  set status='مؤكدة',confirmed_at=coalesce(confirmed_at,now()),confirmed_by=coalesce(confirmed_by,auth.uid()),
      selected_for_execution_at=null,selected_for_execution_by=null,updated_at=now()
  where id=any(ids);

  return coalesce(result,'{}'::jsonb)||jsonb_build_object('groupVisitIds',ids,'canonicalVisitId',work_visit);
end;
$function$;
CREATE OR REPLACE FUNCTION public.confirm_installation_execution_visit_quantities(p_request_id uuid, p_visit_id uuid, p_lines jsonb, p_remaining_action text, p_schedule jsonb DEFAULT NULL::jsonb, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.installation_requests%rowtype; v public.installation_execution_visits%rowtype; ids uuid[]; line jsonb; sid uuid; executed numeric; already numeric; requested numeric; sched numeric; total_remaining numeric:=0; remaining numeric; rec record; left_to_allocate numeric; nextv public.installation_execution_visits%rowtype;
begin
  IF petatoe_p0913.confirmation_scope_p0932(p_request_id,p_visit_id) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
  if not public.has_screen_permission('installationCompletion','edit') then raise exception 'لا توجد صلاحية تأكيد تنفيذ المواعيد'; end if;
  select * into r from public.installation_requests where id=p_request_id for update; if not found then raise exception 'الموعد غير موجود'; end if;
  select * into v from public.installation_execution_visits where id=p_visit_id and installation_request_id=p_request_id for update; if not found then raise exception 'زيارة التنفيذ غير موجودة لهذا الموعد'; end if;
  ids:=public.get_installation_execution_group_visit_ids(p_request_id,v.id);
  if not exists(select 1 from public.installation_execution_visits x where x.id=any(ids) and x.status='بانتظار التأكيد') then raise exception 'زيارة التنفيذ ليست بانتظار التأكيد'; end if;
  for line in select * from jsonb_array_elements(coalesce(p_lines,'[]'::jsonb)) loop
    sid:=nullif(line->>'requestServiceId','')::uuid; executed:=greatest(coalesce((line->>'executedQuantity')::numeric,0),0);
    select quantity into requested from public.installation_request_services where id=sid and installation_request_id=p_request_id; if not found then raise exception 'خدمة غير صالحة داخل الموعد'; end if;
    select coalesce(sum(vs.scheduled_quantity),0) into sched from public.installation_execution_visit_services vs where vs.visit_id=any(ids) and vs.request_service_id=sid;
    if sched<=0 then raise exception 'الخدمة ليست ضمن زيارة التنفيذ الحالية'; end if;
    select coalesce(sum(vs.executed_quantity),0) into already from public.installation_execution_visit_services vs join public.installation_execution_visits x on x.id=vs.visit_id where x.installation_request_id=p_request_id and x.status='مؤكدة' and not(x.id=any(ids)) and vs.request_service_id=sid;
    if already+executed>requested then raise exception 'الكمية المنفذة تتجاوز المتبقي من الخدمة'; end if;
    left_to_allocate:=executed;
    for rec in select vs.visit_id,vs.scheduled_quantity from public.installation_execution_visit_services vs join public.installation_execution_visits x on x.id=vs.visit_id where vs.visit_id=any(ids) and vs.request_service_id=sid order by x.visit_no,x.scheduled_time,x.id::text loop
      update public.installation_execution_visit_services set executed_quantity=least(left_to_allocate,coalesce(rec.scheduled_quantity,0)),updated_at=now() where visit_id=rec.visit_id and request_service_id=sid;
      left_to_allocate:=greatest(left_to_allocate-coalesce(rec.scheduled_quantity,0),0);
    end loop;
    if left_to_allocate>0 then raise exception 'الكمية المنفذة تتجاوز الكمية المجدولة لهذه الزيارة'; end if;
    remaining:=greatest(requested-(already+executed),0); total_remaining:=total_remaining+remaining;
    insert into public.installation_execution_quantity_audit(installation_request_id,visit_id,request_service_id,scheduled_quantity,confirmed_quantity,remaining_quantity,action,notes)
    values(p_request_id,(select x.id from public.installation_execution_visits x where x.id=any(ids) order by x.visit_no limit 1),sid,sched,executed,remaining,case when remaining=0 then 'completed' else coalesce(p_remaining_action,'return_to_schedule') end,nullif(trim(coalesce(p_notes,'')),''));
  end loop;
  update public.installation_execution_visits set status='مؤكدة',confirmed_at=now(),confirmed_by=auth.uid(),confirmation_notes=nullif(trim(coalesce(p_notes,'')),''),selected_for_execution_at=null,selected_for_execution_by=null,updated_at=now() where id=any(ids);
  select * into nextv from public.installation_execution_visits where installation_request_id=p_request_id and not(id=any(ids)) and status='مجدولة' order by scheduled_date,scheduled_time,visit_no limit 1;
  if total_remaining=0 and nextv.id is null then update public.installation_requests set status='مكتمل',completed_at=coalesce(completed_at,now()),selected_for_execution_at=null,selected_for_execution_by=null where id=p_request_id;
  elsif nextv.id is not null then update public.installation_requests set status='مسند',scheduled_date=nextv.scheduled_date,scheduled_time=nextv.scheduled_time,installation_team_id=nextv.installation_team_id,assigned_technician_name=nextv.technician_name,completed_at=null where id=p_request_id;
  else update public.installation_requests set status='بانتظار الجدولة',scheduled_date=null,scheduled_time=null,installation_team_id=null,assigned_technician_name=null,completed_at=null where id=p_request_id; end if;
  return jsonb_build_object('status',case when total_remaining=0 and nextv.id is null then 'completed' when nextv.id is not null then 'existing_next_visit' else 'pending_schedule' end,'remainingQuantity',total_remaining,'groupVisits',cardinality(ids));
end;$function$;
CREATE OR REPLACE FUNCTION public.create_sales_invoice_from_installation_group_v3(p_installation_request_id uuid, p_visit_id uuid, p_invoice_number text, p_invoice_date date, p_without_invoice boolean DEFAULT false)
 RETURNS sales_invoices
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.installation_requests%rowtype;
  v public.installation_execution_visits%rowtype;
  canon_visit public.installation_execution_visits%rowtype;
  ids uuid[];
  existing public.sales_invoices%rowtype;
  created public.sales_invoices%rowtype;
  amount numeric(14,2):=0;
  final_with_tax numeric(14,2):=0;
  cost numeric(14,2):=0;
  v_invoice_number text;
  display_request_number text;
begin
  IF petatoe_p0913.confirmation_scope_p0932(p_installation_request_id,p_visit_id) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
  IF coalesce(p_without_invoice,false) AND petatoe_p0913.no_invoice_allowed_p0932() IS NOT TRUE THEN RAISE EXCEPTION 'P0932_NO_INVOICE_DENIED' USING ERRCODE='42501'; END IF;
  if not public.has_screen_permission('salesInvoices','add') then raise exception 'لا توجد صلاحية إضافة فواتير المبيعات'; end if;
  if p_invoice_date is null then raise exception 'تاريخ الفاتورة مطلوب'; end if;
  if coalesce(p_without_invoice,false) then v_invoice_number:='NOINV-'||replace(gen_random_uuid()::text,'-','');
  else v_invoice_number:=trim(coalesce(p_invoice_number,'')); if nullif(v_invoice_number,'') is null then raise exception 'رقم الفاتورة مطلوب أو اختر بدون فاتورة'; end if; end if;

  select * into r from public.installation_requests where id=p_installation_request_id;
  if not found then raise exception 'طلب الموعد غير موجود'; end if;
  select * into v from public.installation_execution_visits where id=p_visit_id and installation_request_id=p_installation_request_id;
  if not found then raise exception 'زيارة التنفيذ غير موجودة لهذا الطلب'; end if;
  ids:=public.get_installation_execution_group_visit_ids(p_installation_request_id,v.id);
  if coalesce(cardinality(ids),0)=0 then ids:=array[v.id]; end if;
  select x.* into canon_visit from public.installation_execution_visits x where x.id=any(ids) order by x.visit_no,x.id::text limit 1;

  if exists(select 1 from public.installation_execution_visits x where x.id=any(ids) and (x.status<>'مؤكدة' or x.confirmed_at is null)) then raise exception 'لا يمكن تحويل مجموعة التنفيذ إلى فاتورة قبل تأكيد الكمية المنفذة بالكامل'; end if;
  if not public.can_access_installation_request_scope(r.representative_id,canon_visit.installation_team_id) then raise exception 'طلب الموعد خارج نطاق البيانات المسموح'; end if;
  select * into existing from public.sales_invoices where installation_execution_visit_id=any(ids) and status<>'ملغاة' order by created_at desc limit 1;
  if found then return existing; end if;
  if not coalesce(p_without_invoice,false) and exists(select 1 from public.sales_invoices si where si.invoice_number=v_invoice_number and si.status<>'ملغاة') then raise exception 'رقم الفاتورة مستخدم بالفعل'; end if;
  if exists(select 1 from public.sales_invoices si where si.installation_request_id=r.id and si.installation_execution_visit_id is null and si.status<>'ملغاة') then raise exception 'تم إصدار فاتورة كاملة لهذا الطلب بالفعل'; end if;

  select f.invoice_amount,f.final_amount_including_tax,f.installation_cost
  into amount,final_with_tax,cost
  from public.get_installation_execution_group_invoice_financials(p_installation_request_id,p_visit_id) f;

  display_request_number:=case when cardinality(ids)>1 then r.request_number else r.request_number||'-'||lpad(canon_visit.visit_no::text,2,'0') end;
  insert into public.sales_invoices(invoice_number,request_number,customer_id,representative_id,quotation_id,installation_request_id,installation_execution_visit_id,completion_report_id,invoice_amount,installation_expenses,invoice_date,source_type,status,is_without_invoice)
  values(v_invoice_number,display_request_number,r.customer_id,r.representative_id,null,r.id,canon_visit.id,null,amount,cost,p_invoice_date,'installation','صادرة',coalesce(p_without_invoice,false))
  returning * into created;

  update public.installation_request_collection set invoice_number=case when coalesce(p_without_invoice,false) then null else v_invoice_number end,updated_at=now() where installation_request_id=r.id;
  return created;
end;
$function$;
CREATE OR REPLACE FUNCTION public.create_sales_invoice_from_installation_visit_v2(p_installation_request_id uuid, p_visit_id uuid, p_invoice_number text, p_invoice_date date, p_without_invoice boolean DEFAULT false)
 RETURNS sales_invoices
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.installation_requests%rowtype;
  v public.installation_execution_visits%rowtype;
  canon_visit public.installation_execution_visits%rowtype;
  ids uuid[];
  existing public.sales_invoices%rowtype;
  created public.sales_invoices%rowtype;
  amount numeric(14,2):=0;
  final_with_tax numeric(14,2):=0;
  cost numeric(14,2):=0;
  v_invoice_number text;
begin
  IF petatoe_p0913.confirmation_scope_p0932(p_installation_request_id,p_visit_id) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
  IF coalesce(p_without_invoice,false) AND petatoe_p0913.no_invoice_allowed_p0932() IS NOT TRUE THEN RAISE EXCEPTION 'P0932_NO_INVOICE_DENIED' USING ERRCODE='42501'; END IF;
  if not public.has_screen_permission('salesInvoices','add') then raise exception 'لا توجد صلاحية إضافة فواتير المبيعات'; end if;
  if p_invoice_date is null then raise exception 'تاريخ الفاتورة مطلوب'; end if;
  if coalesce(p_without_invoice,false) then v_invoice_number:='NOINV-'||replace(gen_random_uuid()::text,'-','');
  else v_invoice_number:=trim(coalesce(p_invoice_number,'')); if nullif(v_invoice_number,'') is null then raise exception 'رقم الفاتورة مطلوب أو اختر بدون فاتورة'; end if; end if;

  select * into r from public.installation_requests where id=p_installation_request_id;
  if not found then raise exception 'طلب الموعد غير موجود'; end if;
  select * into v from public.installation_execution_visits where id=p_visit_id and installation_request_id=p_installation_request_id;
  if not found then raise exception 'زيارة التنفيذ غير موجودة لهذا الطلب'; end if;
  ids:=public.get_installation_execution_group_visit_ids(p_installation_request_id,v.id);
  if coalesce(cardinality(ids),0)=0 then ids:=array[v.id]; end if;
  select x.* into canon_visit from public.installation_execution_visits x where x.id=any(ids) order by x.visit_no,x.id::text limit 1;

  if exists(select 1 from public.installation_execution_visits x where x.id=any(ids) and (x.status<>'مؤكدة' or x.confirmed_at is null)) then raise exception 'لا يمكن تحويل مجموعة التنفيذ إلى فاتورة قبل تأكيد الكمية المنفذة بالكامل'; end if;
  if not public.can_access_installation_request_scope(r.representative_id,canon_visit.installation_team_id) then raise exception 'طلب الموعد خارج نطاق البيانات المسموح'; end if;
  select * into existing from public.sales_invoices where installation_execution_visit_id=any(ids) and status<>'ملغاة' order by created_at desc limit 1;
  if found then return existing; end if;
  if not coalesce(p_without_invoice,false) and exists(select 1 from public.sales_invoices si where si.invoice_number=v_invoice_number and si.status<>'ملغاة') then raise exception 'رقم الفاتورة مستخدم بالفعل'; end if;
  if exists(select 1 from public.sales_invoices si where si.installation_request_id=r.id and si.installation_execution_visit_id is null and si.status<>'ملغاة') then raise exception 'تم إصدار فاتورة كاملة لهذا الطلب بالفعل'; end if;

  select f.invoice_amount,f.final_amount_including_tax,f.installation_cost
  into amount,final_with_tax,cost
  from public.get_installation_execution_group_invoice_financials(p_installation_request_id,p_visit_id) f;

  insert into public.sales_invoices(invoice_number,request_number,customer_id,representative_id,quotation_id,installation_request_id,installation_execution_visit_id,completion_report_id,invoice_amount,installation_expenses,invoice_date,source_type,status,is_without_invoice)
  values(v_invoice_number,r.request_number||'-'||lpad(canon_visit.visit_no::text,2,'0'),r.customer_id,r.representative_id,null,r.id,canon_visit.id,null,amount,cost,p_invoice_date,'installation','صادرة',coalesce(p_without_invoice,false))
  returning * into created;

  update public.installation_request_collection set invoice_number=case when coalesce(p_without_invoice,false) then null else v_invoice_number end,updated_at=now() where installation_request_id=r.id;
  return created;
end;
$function$;
CREATE OR REPLACE FUNCTION public.reconcile_installation_collection_stage_for_completion(p_request_id uuid, p_visit_id uuid)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.installation_requests%rowtype;
  v public.installation_execution_visits%rowtype;
  ids uuid[];
  stage_stamp timestamptz;
  collection_stamp timestamptz;
begin
  IF petatoe_p0913.confirmation_scope_p0932(p_request_id,p_visit_id) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
  if p_request_id is null or p_visit_id is null then
    raise exception 'بيانات زيارة التنفيذ غير مكتملة';
  end if;

  select * into r
  from public.installation_requests
  where id=p_request_id
  for update;
  if not found then raise exception 'الموعد غير موجود'; end if;

  select * into v
  from public.installation_execution_visits
  where id=p_visit_id and installation_request_id=p_request_id
  for update;
  if not found then raise exception 'زيارة التنفيذ غير موجودة لهذا الموعد'; end if;

  ids:=public.get_installation_execution_group_visit_ids(p_request_id,p_visit_id);
  if coalesce(cardinality(ids),0)=0 then ids:=array[p_visit_id]; end if;

  -- Prefer an already-recorded execution-stage timestamp. If one sibling has it,
  -- synchronize the whole same-day execution group.
  select min(x.collection_at) into stage_stamp
  from public.installation_execution_visits x
  where x.id=any(ids) and x.collection_at is not null;

  stage_stamp:=coalesce(stage_stamp,r.collection_at);

  -- collected_at is the audit proof that the collection stage was actually
  -- confirmed. amount/payment values may be edited later in Completion and are
  -- therefore intentionally NOT sufficient to manufacture a stage timestamp.
  select c.collected_at into collection_stamp
  from public.installation_request_collection c
  where c.installation_request_id=p_request_id;

  stage_stamp:=coalesce(stage_stamp,collection_stamp);

  if stage_stamp is null then
    raise exception 'يجب تأكيد مرحلة التحصيل قبل اعتماد الكمية وإنشاء الفاتورة';
  end if;

  update public.installation_execution_visits
  set collection_at=coalesce(collection_at,stage_stamp),updated_at=now()
  where id=any(ids) and collection_at is null;

  update public.installation_requests
  set collection_at=coalesce(collection_at,stage_stamp)
  where id=p_request_id and collection_at is null;

  return stage_stamp;
end;
$function$;
CREATE OR REPLACE FUNCTION public.daftra_p0931_append_confirmation_receipts(p_request uuid, p_visit uuid, p_revision bigint, p_generation bigint, p_expected_total numeric, p_expected_final numeric, p_expected_events jsonb, p_batch uuid, p_receipts jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); m jsonb; proof jsonb; r public.installation_requests%ROWTYPE;
 v public.installation_execution_visits%ROWTYPE; co public.installation_request_collection%ROWTYPE;
 item jsonb; idx int:=0; amt numeric; subtotal numeric:=0; running numeric;
 method text; ref text; key text; ph text; batch_hash text; stamp timestamptz;
 floor bigint; ev bigint; n bigint; result jsonb; eids jsonb; existing record;
BEGIN
 IF petatoe_p0913.confirmation_scope_p0932(p_request,p_visit) IS NOT TRUE OR petatoe_p0913.receipt_allowed_p0932() IS NOT TRUE THEN RAISE EXCEPTION 'P0932_RECEIPT_DENIED' USING ERRCODE='42501'; END IF;
 IF p_batch IS NULL OR p_expected_total IS NULL OR p_expected_total<0 OR p_expected_total<>round(p_expected_total,2)
 OR p_expected_final IS NULL OR p_expected_final<=0 OR p_expected_final<>round(p_expected_final,2)
 OR jsonb_typeof(p_expected_events) IS DISTINCT FROM 'array' OR jsonb_array_length(p_expected_events)>20
 OR jsonb_typeof(p_receipts) IS DISTINCT FROM 'array' OR jsonb_array_length(p_receipts) NOT BETWEEN 1 AND 20
 THEN RAISE EXCEPTION 'P0931_RECEIPT_INPUT'; END IF;
 -- Strict positive cent amounts, supported routes, no arbitrary fields or backdating.
 FOR item IN SELECT value FROM jsonb_array_elements(p_receipts) LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR NOT(item ?& ARRAY['amount','method','reference'])
  OR (SELECT count(*) FROM jsonb_object_keys(item))<>3
  OR jsonb_typeof(item->'amount') IS DISTINCT FROM 'string'
  OR coalesce(item->>'amount','') !~ '^[0-9]{1,10}[.][0-9]{2}$'
  OR (item->>'amount')::numeric<=0
  OR coalesce(item->>'method','') NOT IN ('نقدي','تحويل بنكي','بطاقة / شبكة')
  OR jsonb_typeof(item->'reference') NOT IN ('string','null')
  OR length(coalesce(item->>'reference',''))>200
  THEN RAISE EXCEPTION 'P0931_RECEIPT_INPUT'; END IF;
  subtotal:=subtotal+(item->>'amount')::numeric;
 END LOOP;
 IF p_expected_total+subtotal>p_expected_final THEN RAISE EXCEPTION 'P0931_RECEIPT_OVERPAYMENT'; END IF;
 IF (SELECT count(*) FROM jsonb_array_elements(p_receipts) x WHERE nullif(btrim(x->>'reference'),'') IS NOT NULL)
 <> (SELECT count(DISTINCT btrim(x->>'reference')) FROM jsonb_array_elements(p_receipts) x WHERE nullif(btrim(x->>'reference'),'') IS NOT NULL)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_REFERENCE_DUPLICATE'; END IF;
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 m:=public.daftra_p0931_confirmation_mode(p_request);
 IF m->>'selected_mode' IS DISTINCT FROM 'controlled' OR (m->>'revision')::bigint IS DISTINCT FROM p_revision
 OR (m->>'controlled_generation')::bigint IS DISTINCT FROM p_generation OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_MODE_HOLD'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0));
 PERFORM pg_advisory_xact_lock(hashtextextended(uid::text||':p0931:'||p_batch::text,0));
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 SELECT * INTO STRICT co FROM public.installation_request_collection WHERE installation_request_id=p_request FOR UPDATE;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.completed_at IS NULL OR v.confirmed_at IS NOT NULL
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 OR (v.completed_at AT TIME ZONE 'Asia/Riyadh')::date>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
 OR date_trunc('month',v.completed_at AT TIME ZONE 'Asia/Riyadh')<>date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh')
 OR (v.collection_at IS NULL AND r.collection_at IS NULL)
 OR nullif(btrim(co.invoice_number),'') IS NOT NULL
 OR petatoe_p0913.correction_active_finance(p_request) OR petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL
 OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.sales_invoices q WHERE q.installation_request_id=p_request AND q.status IS DISTINCT FROM 'ملغاة')
 THEN RAISE EXCEPTION 'P0931_RECEIPT_SCOPE_HOLD'; END IF;
 batch_hash:=encode(sha256(convert_to(jsonb_build_object('request',p_request,'visit',p_visit,'revision',p_revision,
 'generation',p_generation,'expectedTotal',p_expected_total,'expectedFinal',p_expected_final,'expectedEvents',p_expected_events,'receipts',p_receipts)::text,'UTF8')),'hex');
 -- A completed exact batch may be read back; partial or changed replay is denied.
 SELECT count(*) INTO n FROM public.installation_financial_operations o
 WHERE o.user_id=uid AND o.operation_key LIKE 'p0931:'||p_batch::text||':%';
 IF n>0 THEN
  IF n<>jsonb_array_length(p_receipts) OR EXISTS(SELECT 1 FROM public.installation_financial_operations o
   WHERE o.user_id=uid AND o.operation_key LIKE 'p0931:'||p_batch::text||':%'
   AND (o.installation_request_id IS DISTINCT FROM p_request OR o.installation_execution_visit_id IS DISTINCT FROM p_visit
   OR o.result->>'batchHash' IS DISTINCT FROM batch_hash))
  THEN RAISE EXCEPTION 'P0931_RECEIPT_REPLAY_HOLD'; END IF;
  proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
  IF proof->>'state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'P0931_RECEIPT_REPLAY_READ_HOLD'; END IF;
  RETURN proof||jsonb_build_object('batchId',p_batch,'replay',true);
 END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY ord),'[]'::jsonb) INTO eids FROM jsonb_array_elements(proof->'rows') WITH ORDINALITY z(x,ord);
 IF proof->>'state' NOT IN ('verified','uncollected') OR proof->>'total' IS NULL
 OR (proof->>'total')::numeric IS DISTINCT FROM p_expected_total OR co.amount_collected IS DISTINCT FROM p_expected_total
 OR r.final_amount IS DISTINCT FROM p_expected_final OR eids IS DISTINCT FROM p_expected_events
 OR jsonb_array_length(eids)+jsonb_array_length(p_receipts)>20
 THEN RAISE EXCEPTION 'P0931_RECEIPT_HISTORY_OR_TOTAL_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_receipts) x JOIN public.installation_collection_events e ON e.request_id=p_request AND e.new_reference=nullif(btrim(x->>'reference'),''))
 THEN RAISE EXCEPTION 'P0931_RECEIPT_REFERENCE_DUPLICATE'; END IF;
 running:=p_expected_total;
 FOR item IN SELECT value FROM jsonb_array_elements(p_receipts) LOOP
  idx:=idx+1;amt:=(item->>'amount')::numeric;method:=item->>'method';ref:=nullif(btrim(item->>'reference'),'');
  key:='p0931:'||p_batch::text||':'||idx::text;
  ph:=md5(jsonb_build_object('requestId',p_request,'visitId',p_visit,'amount',amt,'paymentMethod',method,'reference',ref,'batchHash',batch_hash,'index',idx)::text);
  PERFORM public.assert_installation_financial_replay_guard(key,'collection',ph);
  SELECT coalesce(max(event_id),0) INTO floor FROM public.installation_collection_events WHERE request_id=p_request AND transaction_id=pg_current_xact_id();
  stamp:=clock_timestamp();
  UPDATE public.installation_request_collection SET amount_collected=running+amt,
    collection_status=CASE WHEN running+amt=r.final_amount THEN 'محصل بالكامل' ELSE 'محصل جزئيًا' END,
    payment_method=method,collection_reference=ref,collected_at=stamp,collected_by=uid,updated_at=stamp
  WHERE installation_request_id=p_request;
  SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND transaction_id=pg_current_xact_id() AND event_id>floor;
  IF n<>1 OR NOT EXISTS(SELECT 1 FROM public.installation_collection_events WHERE event_id=ev AND old_amount=running AND new_amount=running+amt AND actor_id=uid AND new_collected_by=uid AND new_collected_at=stamp AND new_method=method AND new_reference IS NOT DISTINCT FROM ref)
  THEN RAISE EXCEPTION 'P0931_RECEIPT_CAPTURE_HOLD'; END IF;
  running:=running+amt;
  result:=jsonb_build_object('ok',true,'amountCollected',running,'paymentMethod',method,'collectionAt',stamp,'visitIds',jsonb_build_array(p_visit),'batchHash',batch_hash);
  INSERT INTO public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
  VALUES(uid,key,'collection',p_request,p_visit,ph,result);
  INSERT INTO public.installation_collection_receipt_evidence(event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,amount,payment_method,collected_at)
  VALUES(ev,uid,key,ph,p_request,p_visit,ARRAY[p_visit],amt,method,stamp);
 END LOOP;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 IF proof->>'state' IS DISTINCT FROM 'verified' OR (proof->>'total')::numeric IS DISTINCT FROM running THEN RAISE EXCEPTION 'P0931_RECEIPT_FINAL_READ_HOLD'; END IF;
 RETURN proof||jsonb_build_object('batchId',p_batch,'replay',false);
END;
$function$;
CREATE OR REPLACE FUNCTION public.daftra_p0931_correct_confirmation_receipt(p_request uuid, p_visit uuid, p_revision bigint, p_generation bigint, p_batch uuid, p_expected_events jsonb, p_expected_total numeric, p_target_event bigint, p_new_amount numeric, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 uid uuid:=auth.uid(); m jsonb; proof jsonb; actual_events jsonb; row_data jsonb; target jsonb; prior petatoe_p0913.preissue_collection_revisions%ROWTYPE;
 r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; co public.installation_request_collection%ROWTYPE;
 old_total numeric; new_total numeric; amt numeric; running numeric:=0; method text; ref text; stamp timestamptz; key text; ph text; digest text; boundary bigint; ev bigint; n bigint; idx int:=0; expected_rows jsonb:='[]'; day date; reason_text text:=btrim(coalesce(p_reason,''));
BEGIN
 IF petatoe_p0913.confirmation_scope_p0932(p_request,p_visit) IS NOT TRUE OR petatoe_p0913.receipt_allowed_p0932() IS NOT TRUE THEN RAISE EXCEPTION 'P0932_RECEIPT_DENIED' USING ERRCODE='42501'; END IF;
 IF p_batch IS NULL OR p_request IS NULL OR p_visit IS NULL OR p_target_event IS NULL OR p_target_event<=0
 OR p_expected_total IS NULL OR p_expected_total<=0 OR p_expected_total<>round(p_expected_total,2) OR p_expected_total>9999999999.99
 OR p_new_amount IS NULL OR p_new_amount<0 OR p_new_amount<>round(p_new_amount,2) OR p_new_amount>9999999999.99
 OR jsonb_typeof(p_expected_events) IS DISTINCT FROM 'array' OR jsonb_array_length(p_expected_events) NOT BETWEEN 1 AND 20
 OR length(reason_text) NOT BETWEEN 3 AND 500 THEN RAISE EXCEPTION 'P09_PREISSUE_INPUT';END IF;
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 m:=public.daftra_p0931_confirmation_mode(p_request);
 IF m->>'selected_mode' IS DISTINCT FROM 'controlled' OR m->>'revision' IS DISTINCT FROM p_revision::text
 OR m->>'controlled_generation' IS DISTINCT FROM p_generation::text OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
 THEN RAISE EXCEPTION 'P09_PREISSUE_MODE_HOLD';END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P09_PREISSUE_BUSY';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('p09:preissue:'||p_batch::text,0));
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 SELECT * INTO STRICT co FROM public.installation_request_collection WHERE installation_request_id=p_request FOR UPDATE;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.confirmed_at IS NOT NULL OR day IS NULL OR day>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
 OR date_trunc('month',day::timestamp)<>date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh')
 OR (v.collection_at IS NULL AND r.collection_at IS NULL)
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 OR public.get_installation_execution_group_visit_ids(p_request,p_visit) IS DISTINCT FROM ARRAY[p_visit]
 OR nullif(btrim(co.invoice_number),'') IS NOT NULL
 OR EXISTS(SELECT 1 FROM public.p10_contract_sessions WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_amount_correction WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE request_id=p_request AND expires_at>clock_timestamp())
 OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_visits WHERE visit_id=p_visit)
 OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger WHERE kind='invoice' AND plan->>'requestId'=p_request::text)
 THEN RAISE EXCEPTION 'P09_PREISSUE_SCOPE_HOLD';END IF;
 digest:=encode(sha256(convert_to(jsonb_build_object('request',p_request,'visit',p_visit,'revision',p_revision,'generation',p_generation,'events',p_expected_events,'total',p_expected_total,'target',p_target_event,'newAmount',p_new_amount,'reason',reason_text)::text,'UTF8')),'hex');
 SELECT * INTO prior FROM petatoe_p0913.preissue_collection_revisions WHERE batch_id=p_batch;
 IF FOUND THEN
  IF prior.request_id<>p_request OR prior.visit_id<>p_visit OR prior.actor_id<>uid OR prior.expected_hash<>digest
    OR petatoe_p0913.preissue_receipt_floor(p_request)<>prior.reset_event THEN RAISE EXCEPTION 'P09_PREISSUE_REPLAY_HOLD';END IF;
  proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
  IF proof->>'state' NOT IN ('verified','uncollected') OR (proof->>'total')::numeric IS DISTINCT FROM prior.new_total THEN RAISE EXCEPTION 'P09_PREISSUE_REPLAY_READ_HOLD';END IF;
  RETURN proof||jsonb_build_object('batchId',p_batch,'replay',true);
 END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 IF proof->>'state' IS DISTINCT FROM 'verified' OR (proof->>'total')::numeric IS DISTINCT FROM p_expected_total OR co.amount_collected IS DISTINCT FROM p_expected_total THEN RAISE EXCEPTION 'P09_PREISSUE_HISTORY_HOLD';END IF;
 SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY ord),'[]'::jsonb) INTO actual_events FROM jsonb_array_elements(proof->'rows') WITH ORDINALITY z(x,ord);
 IF actual_events IS DISTINCT FROM p_expected_events THEN RAISE EXCEPTION 'P09_PREISSUE_HISTORY_HOLD';END IF;
 SELECT x INTO STRICT target FROM jsonb_array_elements(proof->'rows') x WHERE x->>'eventId'=p_target_event::text;
 old_total:=p_expected_total;new_total:=old_total-(target->>'amount')::numeric+p_new_amount;
 IF p_new_amount=(target->>'amount')::numeric OR r.final_amount IS NULL OR new_total<0 OR new_total>r.final_amount THEN RAISE EXCEPTION 'P09_PREISSUE_AMOUNT_HOLD';END IF;
 FOR row_data IN SELECT value FROM jsonb_array_elements(proof->'rows') LOOP
  stamp:=(row_data->>'collectedAt')::timestamptz;
  IF stamp IS NULL OR (stamp AT TIME ZONE 'Asia/Riyadh')::date<day OR stamp>clock_timestamp() THEN RAISE EXCEPTION 'P09_PREISSUE_RECEIPT_DATE_HOLD';END IF;
 END LOOP;
 SELECT coalesce(max(event_id),0) INTO boundary FROM public.installation_collection_events WHERE request_id=p_request;
 UPDATE public.installation_request_collection SET amount_collected=0,collection_status='غير محصل',payment_method=NULL,collection_reference=NULL,collected_at=NULL,collected_by=NULL,updated_at=clock_timestamp() WHERE installation_request_id=p_request;
 SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND event_id>boundary AND transaction_id=pg_current_xact_id() AND change_kind='UPDATE' AND old_amount=old_total AND new_amount=0 AND actor_id=uid AND new_method IS NULL AND new_reference IS NULL AND new_collected_at IS NULL AND new_collected_by IS NULL;
 IF n<>1 THEN RAISE EXCEPTION 'P09_PREISSUE_RESET_CAPTURE_HOLD';END IF;
 INSERT INTO petatoe_p0913.preissue_collection_revisions(batch_id,request_id,visit_id,actor_id,reset_event,target_event,old_total,new_total,old_amount,new_amount,previous_proof,expected_hash,reason)
 VALUES(p_batch,p_request,p_visit,uid,ev,p_target_event,old_total,new_total,(target->>'amount')::numeric,p_new_amount,proof,digest,reason_text);
 boundary:=ev;
 FOR row_data IN SELECT value FROM jsonb_array_elements(proof->'rows') LOOP
  amt:=CASE WHEN row_data->>'eventId'=p_target_event::text THEN p_new_amount ELSE (row_data->>'amount')::numeric END;
  IF amt=0 THEN CONTINUE;END IF;
  idx:=idx+1;method:=row_data->>'method';ref:=row_data->>'reference';stamp:=(row_data->>'collectedAt')::timestamptz;
  key:='p09-preissue:'||p_batch::text||':'||idx::text;
  ph:=md5(jsonb_build_object('revision',digest,'sourceEvent',row_data->>'eventId','amount',amt,'method',method,'collectedAt',stamp,'reference',ref)::text);
  PERFORM public.assert_installation_financial_replay_guard(key,'collection',ph);
  UPDATE public.installation_request_collection SET amount_collected=running+amt,collection_status=CASE WHEN running+amt=r.final_amount THEN 'محصل بالكامل' ELSE 'محصل جزئيًا' END,payment_method=method,collection_reference=ref,collected_at=stamp,collected_by=uid,updated_at=clock_timestamp() WHERE installation_request_id=p_request;
  SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND event_id>boundary AND transaction_id=pg_current_xact_id() AND old_amount=running AND new_amount=running+amt AND actor_id=uid AND new_collected_by=uid AND new_collected_at=stamp AND new_method=method AND new_reference IS NOT DISTINCT FROM ref;
  IF n<>1 THEN RAISE EXCEPTION 'P09_PREISSUE_RECEIPT_CAPTURE_HOLD';END IF;
  running:=running+amt;boundary:=ev;
  INSERT INTO public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
  VALUES(uid,key,'collection',p_request,p_visit,ph,jsonb_build_object('ok',true,'amountCollected',running,'paymentMethod',method,'collectionAt',stamp,'visitIds',jsonb_build_array(p_visit),'preissueCorrection',p_batch,'supersededEvent',row_data->>'eventId'));
  INSERT INTO public.installation_collection_receipt_evidence(event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,amount,payment_method,collected_at)
  VALUES(ev,uid,key,ph,p_request,p_visit,ARRAY[p_visit],amt,method,stamp);
  expected_rows:=expected_rows||jsonb_build_array(jsonb_build_object('eventId',ev::text,'amount',to_char(amt,'FM999999999999990.00'),'method',method,'reference',ref,'collectedAt',stamp));
 END LOOP;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 IF running<>new_total OR proof->>'state' IS DISTINCT FROM (CASE WHEN new_total=0 THEN 'uncollected' ELSE 'verified' END) OR (proof->>'total')::numeric IS DISTINCT FROM new_total OR proof->'rows' IS DISTINCT FROM expected_rows THEN RAISE EXCEPTION 'P09_PREISSUE_FINAL_READ_HOLD';END IF;
 RETURN proof||jsonb_build_object('batchId',p_batch,'replay',false);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0931_confirmation_receipts(p_request uuid, p_visit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE mode jsonb; ids uuid[]; co public.installation_request_collection%ROWTYPE;
 rows jsonb; observed bigint; receipts bigint; bad bigint; total numeric; last_amount numeric; last_method text; genesis bigint; reset_id bigint; replacement petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
  IF petatoe_p0913.confirmation_scope_p0932(p_request,p_visit) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 mode:=public.daftra_p0931_confirmation_mode(p_request);
 IF mode->>'selected_mode' IS DISTINCT FROM 'controlled'
 OR NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=p_visit AND v.installation_request_id=p_request AND v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.confirmed_at IS NULL)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_SCOPE_HOLD' USING ERRCODE='42501'; END IF;
 ids:=public.get_installation_execution_group_visit_ids(p_request,p_visit);
 IF coalesce(cardinality(ids),0)<>1 OR NOT coalesce(p_visit=ANY(ids),false)
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 SELECT * INTO co FROM public.installation_request_collection WHERE installation_request_id=p_request;
 SELECT * INTO replacement FROM petatoe_p0913.correction_cycles c WHERE c.request_id=p_request AND c.state='released' AND c.replacement_issue IS NULL AND c.replacement_local_invoice IS NULL;
 IF FOUND THEN
  IF replacement.actor IS DISTINCT FROM auth.uid() OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=auth.uid() AND u.is_active AND u.role='super_admin')
  OR public.has_screen_permission('installationExecution','edit') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE
  OR replacement.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR replacement.dispatch_claimed_at IS NULL OR replacement.release_at IS NULL OR replacement.receipt_boundary IS NULL
  OR replacement.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(replacement.origin::text,'UTF8')),'hex')
  OR replacement.remote_refund IS NULL OR replacement.refund_journal IS NULL OR replacement.financial_verified_at IS NULL
  OR (SELECT count(*) FROM petatoe_p0913.correction_receipts c WHERE c.cycle_id=replacement.id AND c.reverse_payment IS NOT NULL AND c.reverse_journal IS NOT NULL)<>replacement.receipt_count
  OR NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=replacement.original_invoice AND i.status='ملغاة' AND i.installation_request_id=p_request)
  OR petatoe_p0913.correction_active_finance(p_request)
  OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request AND e.event_id>replacement.receipt_boundary)
  OR EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.request_id=p_request)
  OR co.amount_collected IS NULL OR co.amount_collected>999999999999.99 OR co.amount_collected<0 OR co.amount_collected<>round(co.amount_collected,2) OR nullif(btrim(co.invoice_number),'') IS NOT NULL
  OR (co.amount_collected>0 AND coalesce(co.payment_method,'') NOT IN ('نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة'))
  THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false);END IF;
  RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','replacement_draft','rows','[]'::jsonb,'total',to_char(co.amount_collected,'FM999999999999990.00'),'method',co.payment_method,'cycleId',replacement.id,'dispatchAllowed',false);
 END IF;
 -- Only the earliest pristine zero INSERT is initialization, not a receipt.
 SELECT e.event_id INTO genesis FROM public.installation_collection_events e
 WHERE e.request_id=p_request AND e.event_id=(SELECT min(z.event_id) FROM public.installation_collection_events z WHERE z.request_id=p_request)
 AND e.change_kind='INSERT' AND e.old_amount IS NULL AND e.new_amount=0
 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id);
 reset_id:=petatoe_p0913.preissue_receipt_floor(p_request);
 IF reset_id>0 THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.preissue_collection_revisions a JOIN public.installation_collection_events e ON e.event_id=a.reset_event
    WHERE a.reset_event=reset_id AND a.request_id=p_request AND a.visit_id=p_visit AND e.request_id=p_request AND e.change_kind='UPDATE' AND e.actor_id=a.actor_id AND e.old_amount=a.old_total AND e.new_amount=0 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
    AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) THEN
    RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
  genesis:=reset_id;
 END IF;
 SELECT count(*) INTO observed FROM (SELECT 1 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0) AND NOT (petatoe_p0913.card_label_only(e) AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) LIMIT 1001) x;
 SELECT count(*) INTO receipts FROM (SELECT 1 FROM public.installation_collection_receipt_evidence WHERE request_id=p_request AND event_id>coalesce(genesis,0) LIMIT 21) x;
 IF observed=0 AND receipts=0 AND coalesce(co.amount_collected,0)=0 AND co.payment_method IS NULL AND co.collection_reference IS NULL AND co.collected_at IS NULL AND co.collected_by IS NULL THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','uncollected','rows','[]'::jsonb,'total','0.00','dispatchAllowed',false); END IF;
 IF observed<>receipts OR receipts NOT BETWEEN 1 AND 20 THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 WITH chain AS (
 SELECT e.*,lag(e.new_amount,1,0::numeric) OVER(ORDER BY e.event_id) prior,
 lag(e.new_method) OVER(ORDER BY e.event_id) prior_method,
 lag(e.new_reference) OVER(ORDER BY e.event_id) prior_reference,
 lag(e.new_collected_at) OVER(ORDER BY e.event_id) prior_stamp,
 lag(e.new_collected_by) OVER(ORDER BY e.event_id) prior_actor,
 petatoe_p0913.card_label_only(e) label_only
 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0)
 )
 SELECT count(*) INTO bad FROM chain e LEFT JOIN public.installation_collection_receipt_evidence r ON r.event_id=e.event_id
 WHERE CASE WHEN e.label_only AND r.event_id IS NULL THEN
 NOT (e.old_amount IS NOT DISTINCT FROM e.prior AND e.old_method IS NOT DISTINCT FROM e.prior_method
 AND e.old_reference IS NOT DISTINCT FROM e.prior_reference AND e.old_collected_at IS NOT DISTINCT FROM e.prior_stamp
 AND e.old_collected_by IS NOT DISTINCT FROM e.prior_actor)
 ELSE r.event_id IS NULL OR e.change_kind NOT IN ('INSERT','UPDATE') OR (e.change_kind='UPDATE' AND e.old_amount IS NULL)
 OR coalesce(e.old_amount,0) IS DISTINCT FROM e.prior OR e.new_amount IS NULL
 OR e.new_amount-coalesce(e.old_amount,0) IS DISTINCT FROM r.amount OR r.amount<=0 OR r.amount<>round(r.amount,2)
 OR r.request_id IS DISTINCT FROM p_request OR r.anchor_visit_id IS DISTINCT FROM p_visit
 OR r.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR e.actor_id IS DISTINCT FROM r.actor_id
 OR e.new_collected_by IS DISTINCT FROM r.actor_id OR e.new_collected_at IS DISTINCT FROM r.collected_at
 OR e.new_method IS DISTINCT FROM r.payment_method
 OR r.payment_method NOT IN ('نقدي','تحويل','تحويل بنكي','بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة')
 OR NOT EXISTS(SELECT 1 FROM public.installation_financial_operations o
 WHERE o.user_id=r.actor_id AND o.operation_key=r.operation_key AND o.operation_type='collection'
 AND o.payload_hash=r.payload_hash AND o.installation_request_id=p_request AND o.installation_execution_visit_id=p_visit
 AND o.result->'amountCollected'=to_jsonb(e.new_amount) AND o.result->>'paymentMethod'=r.payment_method) END;
 SELECT sum(r.amount),jsonb_agg(jsonb_build_object('eventId',r.event_id::text,'amount',to_char(r.amount,'FM999999999999990.00'),
 'method',r.payment_method,'reference',e.new_reference,'collectedAt',r.collected_at) ORDER BY r.event_id)
 INTO total,rows FROM public.installation_collection_receipt_evidence r JOIN public.installation_collection_events e ON e.event_id=r.event_id
 WHERE r.request_id=p_request AND r.event_id>coalesce(genesis,0);
 SELECT new_amount,new_method INTO last_amount,last_method FROM public.installation_collection_events
 WHERE request_id=p_request ORDER BY event_id DESC LIMIT 1;
 IF bad<>0 OR jsonb_array_length(rows) IS DISTINCT FROM receipts OR total IS DISTINCT FROM co.amount_collected OR total IS DISTINCT FROM last_amount OR co.payment_method IS DISTINCT FROM last_method THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','verified','rows',rows,
 'total',to_char(total,'FM999999999999990.00'),'dispatchAllowed',false);
END;
$function$;
DO $verify$ DECLARE u uuid; r uuid; v uuid; old_sub text:=current_setting('request.jwt.claim.sub',true); old_claims text:=current_setting('request.jwt.claims',true); BEGIN
 IF has_function_privilege('authenticated','petatoe_p0913.confirmation_scope_p0932(uuid,uuid)','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.confirmation_scope_p0932(uuid,uuid)','EXECUTE') OR has_function_privilege('service_role','petatoe_p0913.confirmation_scope_p0932(uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'P0932B_HELPER_ACL'; END IF;
 SELECT id INTO STRICT u FROM public.user_profiles WHERE full_name='قاسم مكه' AND is_active;
 SELECT a.installation_request_id,a.id INTO STRICT r,v FROM public.installation_execution_visits a WHERE a.status='بانتظار التأكيد' ORDER BY a.id LIMIT 1;
 PERFORM set_config('request.jwt.claim.sub',u::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
 IF petatoe_p0913.confirmation_scope_p0932(r,v) IS NOT TRUE OR petatoe_p0913.no_invoice_allowed_p0932() IS NOT TRUE OR petatoe_p0913.receipt_allowed_p0932() IS NOT TRUE THEN RAISE EXCEPTION 'P0932B_EXPECTED_PERMISSION'; END IF;
 IF petatoe_p0913.confirmation_scope_p0932(gen_random_uuid(),v) IS NOT FALSE OR petatoe_p0913.confirmation_scope_p0932(r,gen_random_uuid()) IS NOT FALSE THEN RAISE EXCEPTION 'P0932B_INVALID_SCOPE'; END IF;
 PERFORM set_config('request.jwt.claim.sub','',true);
 PERFORM set_config('request.jwt.claims','{}',true);
 IF petatoe_p0913.confirmation_scope_p0932(r,v) IS NOT FALSE THEN RAISE EXCEPTION 'P0932B_NO_AUTH'; END IF;
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(old_claims,'{}'),true);
 END $verify$;
