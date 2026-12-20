BEGIN;
CREATE TEMP TABLE installation_requests (LIKE public.installation_requests INCLUDING DEFAULTS INCLUDING CONSTRAINTS INCLUDING INDEXES) ON COMMIT DROP;
CREATE TEMP TABLE installation_execution_visits (LIKE public.installation_execution_visits INCLUDING DEFAULTS INCLUDING CONSTRAINTS INCLUDING INDEXES) ON COMMIT DROP;
CREATE TEMP TABLE installation_execution_visit_services (LIKE public.installation_execution_visit_services INCLUDING DEFAULTS INCLUDING CONSTRAINTS INCLUDING INDEXES) ON COMMIT DROP;
CREATE TEMP TABLE installation_request_services (LIKE public.installation_request_services INCLUDING DEFAULTS INCLUDING CONSTRAINTS INCLUDING INDEXES) ON COMMIT DROP;
CREATE TEMP TABLE installation_request_collection (LIKE public.installation_request_collection INCLUDING DEFAULTS INCLUDING CONSTRAINTS INCLUDING INDEXES) ON COMMIT DROP;
CREATE FUNCTION pg_temp.test_group(uuid,uuid) RETURNS uuid[] LANGUAGE sql AS $$ SELECT ARRAY[$2] $$;
CREATE OR REPLACE FUNCTION pg_temp.complete_installation_collection_stage(p_request_id uuid, p_visit_id uuid DEFAULT NULL::uuid, p_amount_received numeric DEFAULT 0, p_payment_method text DEFAULT NULL::text, p_reference text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO 'public'
AS $function$
declare
  r pg_temp.installation_requests%rowtype;
  v pg_temp.installation_execution_visits%rowtype;
  a pg_temp.installation_execution_visits%rowtype;
  ids uuid[];
  existing_amount numeric:=0;
  request_final numeric:=0;
  request_remaining numeric:=0;
  group_due numeric:=0;
  remaining_amount numeric:=0;
  received numeric:=round(greatest(coalesce(p_amount_received,0),0),2);
  method text:=nullif(trim(coalesce(p_payment_method,'')),'');
  stamp timestamptz:=now();
  deferred boolean:=coalesce(method='آجل',false);
begin
  if not true then
    raise exception 'لا توجد صلاحية تحديث تنفيذ المواعيد';
  end if;

  select * into r
  from pg_temp.installation_requests
  where id=p_request_id
  for update;
  if not found then raise exception 'الموعد غير موجود'; end if;

  request_final:=round(greatest(coalesce(r.final_amount,0),0),2);

  select round(coalesce(amount_collected,0),2)
    into existing_amount
  from pg_temp.installation_request_collection
  where installation_request_id=p_request_id
  for update;
  if not found then existing_amount:=0; end if;

  request_remaining:=greatest(round(request_final-existing_amount,2),0);

  if p_visit_id is not null then
    select * into v
    from pg_temp.installation_execution_visits
    where id=p_visit_id and installation_request_id=p_request_id
    for update;
    if not found then raise exception 'زيارة التنفيذ غير موجودة لهذا الموعد'; end if;

    ids:=pg_temp.test_group(p_request_id,v.id);
    select * into a
    from pg_temp.installation_execution_visits
    where id=any(ids)
    order by visit_no,scheduled_time,id::text
    limit 1;

    -- Mirror the canonical JS execution-group financial allocation:
    -- same request + team + local date, live/confirmed visits only, normalized
    -- against request subtotal unless historical over-allocation exists.
    with financial_groups as (
      select
        ev.installation_team_id as team_id,
        ev.scheduled_date as group_date,
        coalesce(sum(greatest(coalesce(vs.scheduled_quantity,0),0) * greatest(coalesce(rs.unit_price,0),0)),0)::numeric as subtotal
      from pg_temp.installation_execution_visits ev
      join pg_temp.installation_execution_visit_services vs on vs.visit_id=ev.id
      join pg_temp.installation_request_services rs on rs.id=vs.request_service_id and rs.installation_request_id=ev.installation_request_id
      where ev.installation_request_id=p_request_id
        and ev.status in ('مجدولة','قيد التنفيذ','بانتظار التأكيد','مؤكدة')
      group by ev.installation_team_id,ev.scheduled_date
    ), totals as (
      select
        coalesce(sum(subtotal),0)::numeric as allocated_subtotal,
        greatest(coalesce(r.total_services_amount,0),0)::numeric as request_subtotal
      from financial_groups
    ), ranked as (
      select
        fg.*,
        case
          when t.allocated_subtotal > t.request_subtotal + 0.01 then t.allocated_subtotal
          else t.request_subtotal
        end as allocation_base,
        (abs(t.allocated_subtotal-t.request_subtotal) <= 0.01) as fully_allocated,
        (t.allocated_subtotal > t.request_subtotal + 0.01) as over_allocated,
        row_number() over(order by fg.group_date,coalesce(fg.team_id::text,'')) as rn,
        count(*) over() as cnt
      from financial_groups fg cross join totals t
    ), prelim as (
      select
        ranked.*,
        case when allocation_base>0 then round(request_final * subtotal / allocation_base,2) else 0 end as preliminary_due
      from ranked
    ), allocated as (
      select
        prelim.*,
        coalesce(sum(preliminary_due) over(order by group_date,coalesce(team_id::text,'') rows between unbounded preceding and 1 preceding),0) as prior_due
      from prelim
    )
    select coalesce(
      max(case
        when team_id is not distinct from v.installation_team_id and group_date is not distinct from v.scheduled_date then
          case
            when (fully_allocated or over_allocated) and rn=cnt then greatest(round(request_final-prior_due,2),0)
            else greatest(preliminary_due,0)
          end
      end),0)
    into group_due
    from allocated;

    -- If there is no service allocation for a legacy visit, fall back to request remaining.
    if group_due<=0 then group_due:=request_remaining; end if;
    group_due:=round(group_due,2);
    remaining_amount:=least(group_due,request_remaining);

    -- Exact two-decimal comparison. Also protect the request-level cumulative total,
    -- allowing one halala only for allocation rounding at group boundaries.
    if received>remaining_amount then
      raise exception 'المبلغ المستلم يتجاوز المبلغ المتبقي للتحصيل';
    end if;
    if existing_amount+received>request_final+0.01 then
      raise exception 'المبلغ المستلم يتجاوز المبلغ المتبقي للتحصيل';
    end if;

    -- Super admin is unrestricted. Other users must have access to the active team/assignment.
    if 'super_admin'::public.app_role <> 'super_admin'::public.app_role and
       (not public.can_access_installation_request_scope(r.representative_id,a.installation_team_id)
        or not public.can_access_installation_assignment(a.installation_team_id,a.technician_name)) then
      raise exception 'هذه الزيارة غير مرتبطة بفرقتك والجرومر الخاص بك';
    end if;

    if not exists(
      select 1
      from pg_temp.installation_execution_visits x
      where x.id=any(ids)
        and x.selected_for_execution_at is not null
        and x.completed_at is null
    ) then
      raise exception 'هذه الزيارة ليست قيد التنفيذ';
    end if;

    if a.started_at is null then raise exception 'ابدأ الموعد قبل مرحلة التحصيل'; end if;
    if a.collection_at is not null then raise exception 'تم تأكيد مرحلة التحصيل مسبقًا'; end if;
    if a.completed_at is not null then raise exception 'لا يمكن تعديل التحصيل بعد انتهاء الموعد'; end if;

    update pg_temp.installation_execution_visits
      set collection_at=coalesce(collection_at,stamp),
          last_status_changed_at=stamp,
          last_status_changed_by=auth.uid(),
          updated_at=stamp
    where id=any(ids);
  else
    remaining_amount:=request_remaining;
    if received>remaining_amount then
      raise exception 'المبلغ المستلم يتجاوز المبلغ المتبقي للتحصيل';
    end if;

    if 'super_admin'::public.app_role <> 'super_admin'::public.app_role and
       (not public.can_access_installation_request_scope(r.representative_id,r.installation_team_id)
        or not public.can_access_installation_assignment(r.installation_team_id,r.assigned_technician_name)) then
      raise exception 'هذا الموعد غير مرتبط بفرقتك والجرومر الخاص بك';
    end if;

    if r.selected_for_execution_at is null or r.completed_at is not null then
      raise exception 'هذا الموعد ليس قيد التنفيذ';
    end if;
    if r.started_at is null then raise exception 'ابدأ الموعد قبل مرحلة التحصيل'; end if;
    if r.collection_at is not null then raise exception 'تم تأكيد مرحلة التحصيل مسبقًا'; end if;
  end if;

  if deferred and (p_amount_received IS DISTINCT FROM 0::numeric or nullif(trim(coalesce(p_reference,'')),'') is not null) then raise exception 'التحصيل الآجل يتطلب مبلغ صفر دون مرجع قبض'; end if;
  if deferred then method:=null; end if;
  if remaining_amount>0 and received<=0 and not deferred then
    raise exception 'يجب تسجيل مبلغ التحصيل قبل إنهاء الموعد';
  end if;
  if received>0 and method is null then
    raise exception 'طريقة التحصيل مطلوبة';
  end if;

  insert into pg_temp.installation_request_collection(
    installation_request_id,session_value,total_discount,amount_collected,
    collection_status,payment_method,appointment_status,collection_reference,
    collection_notes,collected_at,collected_by,updated_at
  ) values (
    p_request_id,request_final,coalesce(r.discount_amount,0),round(existing_amount+received,2),
    case when request_final>0 and existing_amount+received=0 then 'غير محصل' when round(existing_amount+received,2)>=request_final-0.01 then 'محصل بالكامل' else 'محصل جزئيًا' end,
    coalesce(method,(select payment_method from pg_temp.installation_request_collection where installation_request_id=p_request_id)),
    'قيد التنفيذ',case when deferred then null else nullif(trim(coalesce(p_reference,'')),'') end,nullif(trim(coalesce(p_notes,'')),''),case when deferred then null else stamp end,case when deferred then null else auth.uid() end,stamp
  )
  on conflict (installation_request_id) do update set
    amount_collected=excluded.amount_collected,
    collection_status=excluded.collection_status,
    payment_method=coalesce(excluded.payment_method,pg_temp.installation_request_collection.payment_method),
    appointment_status='قيد التنفيذ',
    collection_reference=case when deferred then pg_temp.installation_request_collection.collection_reference else excluded.collection_reference end,
    collection_notes=excluded.collection_notes,
    collected_at=case when deferred then pg_temp.installation_request_collection.collected_at else excluded.collected_at end,
    collected_by=case when deferred then pg_temp.installation_request_collection.collected_by else excluded.collected_by end,
    updated_at=excluded.updated_at;

  update pg_temp.installation_requests
    set collection_at=coalesce(collection_at,stamp)
  where id=p_request_id;
end;
$function$
;
CREATE OR REPLACE FUNCTION pg_temp.recover_installation_completion_collection_stage(p_request_id uuid, p_visit_id uuid, p_amount_collected numeric, p_payment_method text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO 'public'
AS $function$
declare
  r pg_temp.installation_requests%rowtype;
  v pg_temp.installation_execution_visits%rowtype;
  ids uuid[];
  final_amount numeric:=0;
  amount numeric:=round(greatest(coalesce(p_amount_collected,0),0),2);
  method text:=nullif(trim(coalesce(p_payment_method,'')),'');
  stamp timestamptz:=now();
  state jsonb;
  deferred boolean:=coalesce(method='آجل',false);
begin
  if not true then
    raise exception 'لا توجد صلاحية تأكيد تنفيذ المواعيد';
  end if;

  select * into r from pg_temp.installation_requests where id=p_request_id for update;
  if not found then raise exception 'الموعد غير موجود'; end if;
  select * into v from pg_temp.installation_execution_visits where id=p_visit_id and installation_request_id=p_request_id for update;
  if not found then raise exception 'زيارة التنفيذ غير موجودة لهذا الموعد'; end if;

  if 'super_admin'::public.app_role <> 'super_admin'::public.app_role and
     (not public.can_access_installation_request_scope(r.representative_id,v.installation_team_id)
      or not public.can_access_installation_assignment(v.installation_team_id,v.technician_name)) then
    raise exception 'هذه الزيارة غير مرتبطة بنطاق صلاحيتك';
  end if;

  ids:=pg_temp.test_group(p_request_id,p_visit_id);
  if coalesce(cardinality(ids),0)=0 then ids:=array[p_visit_id]; end if;

  -- Hard boundary: never use this recovery RPC for an active execution visit.
  if exists(
    select 1 from pg_temp.installation_execution_visits x
    where x.id=any(ids)
      and (x.completed_at is null or x.status not in ('بانتظار التأكيد','مؤكدة'))
  ) then
    raise exception 'الاسترداد متاح فقط للزيارات المكتملة العالقة؛ استخدم مرحلة التحصيل في شاشة التنفيذ للحالات النشطة';
  end if;

  if v.started_at is null then raise exception 'لا يمكن استرداد التحصيل لزيارة لم تبدأ فعليًا'; end if;
  if r.collection_at is not null or exists(select 1 from pg_temp.installation_execution_visits x where x.id=any(ids) and x.collection_at is not null) then
    raise exception 'مرحلة التحصيل مؤكدة بالفعل';
  end if;

  final_amount:=round(greatest(coalesce(r.final_amount,0),0),2);
  if amount>final_amount+0.01 then raise exception 'المبلغ المحصل لا يمكن أن يتجاوز الإجمالي النهائي'; end if;
  if deferred and (p_amount_collected IS DISTINCT FROM 0::numeric or exists(select 1 from pg_temp.installation_request_collection where installation_request_id=p_request_id and amount_collected>0)) then raise exception 'التحصيل الآجل يتطلب مبلغ صفر ولا يلغي تحصيلًا سابقًا'; end if;
  if deferred then method:=null; end if;
  if final_amount>0 and amount<=0 and not deferred then raise exception 'سجل المبلغ المحصل الفعلي قبل تأكيد مرحلة التحصيل'; end if;
  if amount>0 and method is null then raise exception 'طريقة التحصيل مطلوبة'; end if;

  insert into pg_temp.installation_request_collection(
    installation_request_id,session_value,total_discount,amount_collected,
    collection_status,payment_method,appointment_status,collection_reference,
    collection_notes,collected_at,collected_by,updated_at
  ) values (
    p_request_id,final_amount,coalesce(r.discount_amount,0),amount,
    case when final_amount>0 and amount=0 then 'غير محصل' when amount>=final_amount-0.01 then 'محصل بالكامل' else 'محصل جزئيًا' end,
    method,coalesce(r.status,'مكتمل'),null,
    nullif(trim(coalesce(p_notes,'')),''),case when deferred then null else stamp end,case when deferred then null else auth.uid() end,stamp
  )
  on conflict (installation_request_id) do update set
    session_value=excluded.session_value,
    total_discount=excluded.total_discount,
    amount_collected=excluded.amount_collected,
    collection_status=excluded.collection_status,
    payment_method=excluded.payment_method,
    collection_notes=coalesce(excluded.collection_notes,pg_temp.installation_request_collection.collection_notes),
    collected_at=excluded.collected_at,
    collected_by=excluded.collected_by,
    updated_at=excluded.updated_at;

  update pg_temp.installation_execution_visits
    set collection_at=stamp,updated_at=stamp
  where id=any(ids) and collection_at is null;

  update pg_temp.installation_requests
    set collection_at=stamp
  where id=p_request_id and collection_at is null;

  return jsonb_build_object('ok',true,'collectionAt',stamp,'visitIds',to_jsonb(ids));
end;
$function$
;
DO $test$
DECLARE req uuid:='11111111-1111-4111-8111-111111111111'; vis uuid:='22222222-2222-4222-8222-222222222222'; cust uuid:='33333333-3333-4333-8333-333333333333'; n integer:=0; 
BEGIN
 INSERT INTO pg_temp.installation_requests(id,request_number,customer_id,status,priority,final_amount,total_services_amount,selected_for_execution_at,started_at) VALUES(req,'TEST',cust,'قيد التنفيذ','عادية',115,100,now(),now());
 INSERT INTO pg_temp.installation_execution_visits(id,installation_request_id,visit_no,status,selected_for_execution_at,started_at) VALUES(vis,req,1,'قيد التنفيذ',now(),now());
 BEGIN PERFORM pg_temp.complete_installation_collection_stage(req,vis,0,null,null,null); RAISE EXCEPTION 'TEST_EXPECT_REJECT'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'يجب تسجيل مبلغ%' THEN RAISE; END IF; n:=n+1; END;
 BEGIN PERFORM pg_temp.complete_installation_collection_stage(req,vis,1,'آجل',null,null); RAISE EXCEPTION 'TEST_EXPECT_REJECT'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'التحصيل الآجل%' THEN RAISE; END IF; n:=n+1; END;
 BEGIN PERFORM pg_temp.complete_installation_collection_stage(req,vis,0,'آجل','fake-ref',null); RAISE EXCEPTION 'TEST_EXPECT_REJECT'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'التحصيل الآجل%' THEN RAISE; END IF; n:=n+1; END;
 PERFORM pg_temp.complete_installation_collection_stage(req,vis,0,'آجل',null,'deferred');
 IF NOT EXISTS(SELECT 1 FROM pg_temp.installation_request_collection WHERE installation_request_id=req AND amount_collected=0 AND collection_status='غير محصل' AND payment_method IS NULL AND collected_at IS NULL AND collected_by IS NULL AND collection_reference IS NULL) OR NOT EXISTS(SELECT 1 FROM pg_temp.installation_execution_visits WHERE id=vis AND collection_at IS NOT NULL) THEN RAISE EXCEPTION 'TEST_ZERO_STAGE';END IF; n:=n+1;
 BEGIN PERFORM pg_temp.complete_installation_collection_stage(req,vis,0,'آجل',null,null); RAISE EXCEPTION 'TEST_EXPECT_REJECT'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'تم تأكيد%' THEN RAISE; END IF; n:=n+1; END;
 DELETE FROM pg_temp.installation_request_collection;UPDATE pg_temp.installation_requests SET collection_at=null;UPDATE pg_temp.installation_execution_visits SET collection_at=null;
 PERFORM pg_temp.complete_installation_collection_stage(req,vis,50,'نقدي','ref',null);
 IF NOT EXISTS(SELECT 1 FROM pg_temp.installation_request_collection WHERE amount_collected=50 AND collection_status='محصل جزئيًا' AND payment_method='نقدي' AND collected_at IS NOT NULL AND collection_reference='ref') THEN RAISE EXCEPTION 'TEST_POSITIVE';END IF;n:=n+1;
 UPDATE pg_temp.installation_requests SET collection_at=null;UPDATE pg_temp.installation_execution_visits SET collection_at=null;
 PERFORM pg_temp.complete_installation_collection_stage(req,vis,0,'آجل',null,null);
 IF NOT EXISTS(SELECT 1 FROM pg_temp.installation_request_collection WHERE amount_collected=50 AND payment_method='نقدي' AND collected_at IS NOT NULL AND collection_reference='ref') THEN RAISE EXCEPTION 'TEST_KEEP_PREVIOUS';END IF;n:=n+1;
 DELETE FROM pg_temp.installation_request_collection;UPDATE pg_temp.installation_requests SET collection_at=null;UPDATE pg_temp.installation_execution_visits SET collection_at=null,completed_at=now(),status='بانتظار التأكيد';
 BEGIN PERFORM pg_temp.recover_installation_completion_collection_stage(req,vis,0,null,null); RAISE EXCEPTION 'TEST_EXPECT_REJECT'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'سجل المبلغ%' THEN RAISE; END IF; n:=n+1; END;
 PERFORM pg_temp.recover_installation_completion_collection_stage(req,vis,0,'آجل',null);
 IF NOT EXISTS(SELECT 1 FROM pg_temp.installation_request_collection WHERE amount_collected=0 AND collection_status='غير محصل' AND payment_method IS NULL AND collected_at IS NULL) THEN RAISE EXCEPTION 'TEST_RECOVERY_ZERO';END IF;n:=n+1;
 IF n<>9 THEN RAISE EXCEPTION 'TEST_COUNT';END IF;
END $test$;
SELECT 'P0928_DEFERRED_9_PASS' AS result;
ROLLBACK;