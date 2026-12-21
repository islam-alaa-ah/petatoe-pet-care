-- Preserve standalone sales invoice permissions independently from quantity confirmation.
DO $check$ BEGIN
IF replace(pg_get_functiondef('petatoe_p0913.confirmation_scope_p0932(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $base0$CREATE OR REPLACE FUNCTION petatoe_p0913.confirmation_scope_p0932(p_request uuid, p_visit uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT auth.uid() IS NOT NULL AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=auth.uid() AND u.is_active)
 AND public.has_screen_permission('installationCompletion','view') IS TRUE
 AND public.has_screen_permission('installationCompletion','edit') IS TRUE
 AND EXISTS(SELECT 1 FROM public.installation_requests r JOIN public.installation_execution_visits a ON a.installation_request_id=r.id
 WHERE r.id=p_request AND a.id=p_visit
 AND public.can_access_installation_request_scope(r.representative_id,a.installation_team_id) IS TRUE
 AND NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v
 WHERE v.id=ANY(public.get_installation_execution_group_visit_ids(p_request,p_visit))
 AND (v.installation_request_id<>r.id OR public.can_access_installation_request_scope(r.representative_id,v.installation_team_id) IS NOT TRUE)))
 $function$
$base0$ THEN RAISE EXCEPTION 'P0932B2_BASELINE_CHANGED_0'; END IF;
IF replace(pg_get_functiondef('public.create_sales_invoice_from_installation_group_v3(uuid,uuid,text,date,boolean)'::regprocedure),chr(13),'') IS DISTINCT FROM $base1$CREATE OR REPLACE FUNCTION public.create_sales_invoice_from_installation_group_v3(p_installation_request_id uuid, p_visit_id uuid, p_invoice_number text, p_invoice_date date, p_without_invoice boolean DEFAULT false)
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
$function$
$base1$ THEN RAISE EXCEPTION 'P0932B2_BASELINE_CHANGED_1'; END IF;
IF replace(pg_get_functiondef('public.create_sales_invoice_from_installation_visit_v2(uuid,uuid,text,date,boolean)'::regprocedure),chr(13),'') IS DISTINCT FROM $base2$CREATE OR REPLACE FUNCTION public.create_sales_invoice_from_installation_visit_v2(p_installation_request_id uuid, p_visit_id uuid, p_invoice_number text, p_invoice_date date, p_without_invoice boolean DEFAULT false)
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
$function$
$base2$ THEN RAISE EXCEPTION 'P0932B2_BASELINE_CHANGED_2'; END IF;
END $check$;
CREATE FUNCTION petatoe_p0913.confirmation_visit_data_scope_p0932(p_request uuid, p_visit uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT auth.uid() IS NOT NULL AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=auth.uid() AND u.is_active)
 AND EXISTS(SELECT 1 FROM public.installation_requests r JOIN public.installation_execution_visits a ON a.installation_request_id=r.id
 WHERE r.id=p_request AND a.id=p_visit
 AND public.can_access_installation_request_scope(r.representative_id,a.installation_team_id) IS TRUE
 AND NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v
 WHERE v.id=ANY(public.get_installation_execution_group_visit_ids(p_request,p_visit))
 AND (v.installation_request_id<>r.id OR public.can_access_installation_request_scope(r.representative_id,v.installation_team_id) IS NOT TRUE)))
 $function$;
REVOKE ALL ON FUNCTION petatoe_p0913.confirmation_visit_data_scope_p0932(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.confirmation_scope_p0932(p_request uuid,p_visit uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $fn$
 SELECT petatoe_p0913.confirmation_visit_data_scope_p0932(p_request,p_visit) IS TRUE AND public.has_screen_permission('installationCompletion','view') IS TRUE AND public.has_screen_permission('installationCompletion','edit') IS TRUE
 $fn$;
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
  IF petatoe_p0913.confirmation_visit_data_scope_p0932(p_installation_request_id,p_visit_id) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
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
  IF petatoe_p0913.confirmation_visit_data_scope_p0932(p_installation_request_id,p_visit_id) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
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
DO $verify$ BEGIN IF has_function_privilege('authenticated','petatoe_p0913.confirmation_visit_data_scope_p0932(uuid,uuid)','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.confirmation_visit_data_scope_p0932(uuid,uuid)','EXECUTE') OR has_function_privilege('service_role','petatoe_p0913.confirmation_visit_data_scope_p0932(uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'P0932B2_HELPER_ACL'; END IF; END $verify$;