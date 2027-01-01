-- P10: durable serial numbers; existing issued/claimed document references are never renamed.
SET LOCAL lock_timeout = '8s';
SELECT pg_advisory_xact_lock(71002,1);
LOCK TABLE public.customer_contracts IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
IF md5(pg_get_functiondef('public.p10_contract_admin_read()'::regprocedure)) <> '6f7407402826c49adb47bdc483a74d6e' THEN RAISE EXCEPTION 'P10_DISPLAY_BASELINE_p10_contract_admin_read'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_alerts(integer)'::regprocedure)) <> 'f749b95fbe66fb8b30cdc039aa00393b' THEN RAISE EXCEPTION 'P10_DISPLAY_BASELINE_p10_contract_alerts'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_appointment_markers(uuid[], text)'::regprocedure)) <> '0309800884b3a345c2403726a622a5c8' THEN RAISE EXCEPTION 'P10_DISPLAY_BASELINE_p10_contract_appointment_markers'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_calendar_read(text, date, date)'::regprocedure)) <> 'ff55f772c56f3e8a4fa41225bee93a86' THEN RAISE EXCEPTION 'P10_DISPLAY_BASELINE_p10_contract_calendar_read'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_detail(uuid)'::regprocedure)) <> '39c5d6e05bda792ca55b7101fee6254f' THEN RAISE EXCEPTION 'P10_DISPLAY_BASELINE_p10_contract_detail'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_scoped_context_p0932d(text)'::regprocedure)) <> '978b67fffcf7cdcf0a02bdad7d2bf931' THEN RAISE EXCEPTION 'P10_DISPLAY_BASELINE_p10_contract_scoped_context_p0932d'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_scoped_overview_p0932c(text)'::regprocedure)) <> 'c7846d635ea147e4c30bce34209c8b58' THEN RAISE EXCEPTION 'P10_DISPLAY_BASELINE_p10_contract_scoped_overview_p0932c'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_workspace()'::regprocedure)) <> '0337b94cde9323edcb02d34d6147ec20' THEN RAISE EXCEPTION 'P10_DISPLAY_BASELINE_p10_contract_workspace'; END IF;
IF EXISTS(SELECT 1 FROM public.customer_contracts WHERE contract_number !~ '^CTR-[0-9]{4}-[A-F0-9]{32}$') THEN RAISE EXCEPTION 'P10_SERIAL_BASELINE'; END IF;
END $guard$;
CREATE TABLE petatoe_p0913.contract_number_serial_p10 (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 next_value bigint NOT NULL CHECK(next_value BETWEEN 1000001 AND 999999999999)
);
CREATE TABLE petatoe_p0913.contract_number_history_p10 (
 contract_id uuid PRIMARY KEY,
 previous_number text NOT NULL UNIQUE,
 assigned_number text NOT NULL UNIQUE,
 migrated_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON petatoe_p0913.contract_number_serial_p10, petatoe_p0913.contract_number_history_p10 FROM PUBLIC, anon, authenticated, service_role;
INSERT INTO petatoe_p0913.contract_number_history_p10(contract_id,previous_number,assigned_number)
 SELECT id,contract_number,'CTR-'||split_part(contract_number,'-',2)||'-'||(1000000+row_number() OVER(ORDER BY created_at,id))::text FROM public.customer_contracts;
INSERT INTO petatoe_p0913.contract_number_serial_p10(singleton,next_value) SELECT true,1000001+count(*) FROM petatoe_p0913.contract_number_history_p10;
CREATE FUNCTION petatoe_p0913.contract_display_number_p10(p_id uuid,p_original text) RETURNS text
 LANGUAGE sql STABLE SET search_path TO '' AS $fn$
 SELECT coalesce((SELECT h.assigned_number FROM petatoe_p0913.contract_number_history_p10 h WHERE h.contract_id=p_id AND h.previous_number=p_original),p_original)
$fn$;
REVOKE ALL ON FUNCTION petatoe_p0913.contract_display_number_p10(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
CREATE FUNCTION petatoe_p0913.assign_contract_number_p10() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $fn$
DECLARE serial bigint;
BEGIN
 IF TG_OP='UPDATE' THEN
   IF NEW.contract_number IS DISTINCT FROM OLD.contract_number THEN RAISE EXCEPTION 'P10_CONTRACT_NUMBER_IMMUTABLE'; END IF;
   RETURN NEW;
 END IF;
 IF NEW.start_date IS NULL OR extract(year from NEW.start_date) NOT BETWEEN 1000 AND 9999 THEN RAISE EXCEPTION 'P10_CONTRACT_NUMBER_DATE'; END IF;
 UPDATE petatoe_p0913.contract_number_serial_p10 SET next_value=next_value+1 WHERE singleton RETURNING next_value-1 INTO STRICT serial;
 NEW.contract_number:='CTR-'||to_char(NEW.start_date,'YYYY')||'-'||serial::text;
 RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION petatoe_p0913.assign_contract_number_p10() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER trg_p10_assign_contract_number BEFORE INSERT OR UPDATE OF contract_number ON public.customer_contracts FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.assign_contract_number_p10();
ALTER TABLE public.customer_contracts ADD CONSTRAINT customer_contracts_serial_format_p10 CHECK(contract_number ~ '^CTR-[0-9]{4}-([A-F0-9]{32}|[0-9]{7,12})$');
CREATE UNIQUE INDEX customer_contracts_serial_suffix_p10 ON public.customer_contracts ((split_part(contract_number,'-',3))) WHERE contract_number ~ '^CTR-[0-9]{4}-[0-9]{7,12}$';
CREATE OR REPLACE FUNCTION public.p10_contract_admin_read()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform public.p10_assert_admin();
 return jsonb_build_object(
 'templates',coalesce((select jsonb_agg(to_jsonb(t) order by t.updated_at desc) from (select * from public.p10_contract_templates order by updated_at desc limit 200) t),'[]'::jsonb),
 'sessions',coalesce((select jsonb_agg(to_jsonb(x) order by x.scheduled_date,x.scheduled_time,x.ordinal) from
 (select s.id,s.contract_id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,s.ordinal,s.request_id,r.status as request_status,s.agreed_value,s.payment_kind,
 r.scheduled_date,r.scheduled_time,r.installation_team_id as team_id,
 (select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'status',v.status,'date',v.scheduled_date,'time',v.scheduled_time) order by v.scheduled_date,v.scheduled_time),'[]'::jsonb) from public.installation_execution_visits v where v.installation_request_id=s.request_id) as visits
 from public.p10_contract_sessions s join public.customer_contracts c on c.id=s.contract_id join public.installation_requests r on r.id=s.request_id order by r.scheduled_date desc nulls last,r.scheduled_time desc nulls last limit 1000) x),'[]'::jsonb),
 'counts',jsonb_build_object('contracts',(select count(*) from public.customer_contracts c where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id)),
 'sessions',(select count(*) from public.p10_contract_sessions),
 'completed',(select count(*) from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where r.status='مكتمل'),
 'contracted_value',(select coalesce(sum(c.contract_value),0) from public.customer_contracts c where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id))));
end $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_alerts(p_days integer DEFAULT 14)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare today date:=(now() at time zone 'Asia/Riyadh')::date; result jsonb;
begin
 perform public.p10_assert_admin();
 if public.has_screen_permission('contractsDashboard','view') is distinct from true then raise exception 'P10_ALERTS_DENIED' using errcode='42501';end if;
 if p_days is null or p_days not between 1 and 90 then raise exception 'P10_ALERT_HORIZON';end if;
 with candidates as (
  select c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,c.end_date as alert_date,'expiring'::text as kind,c.id::text as ref
  from public.customer_contracts c where c.status='نشط' and c.end_date between today and today+p_days and exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id)
  union all
  select c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,d.due_date,'planned_due',d.ordinal::text from public.p10_contract_due_plan d join public.customer_contracts c on c.id=d.contract_id where c.status='نشط' and d.due_date<=today+p_days
  union all
  select c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,r.received_date,case when x.state='sent_unknown' then 'receipt_unknown' else 'receipt_not_dispatched' end,r.id::text from public.p10_contract_receipt_evidence r join public.customer_contracts c on c.id=r.contract_id left join public.p10_receipt_dispatch x on x.receipt_id=r.id where x.state is distinct from 'verified'
  union all
  select c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,(r.created_at at time zone 'Asia/Riyadh')::date,'open_review',r.id::text from public.p10_contract_settlement_reviews r join public.customer_contracts c on c.id=r.contract_id where r.withdrawn_at is null and r.resolved_at is null
  union all
  select c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,r.scheduled_date,'missed_unstarted',s.id::text from public.p10_contract_sessions s join public.customer_contracts c on c.id=s.contract_id join public.installation_requests r on r.id=s.request_id where c.status='نشط' and r.scheduled_date<today and not exists(select 1 from public.p10_contract_operational_holds h where h.contract_id=c.id and s.request_id=any(h.request_ids)) and public.p10_session_unstarted(r.id)
 ), limited as (select * from candidates order by alert_date,kind,id,ref limit 200)
 select jsonb_build_object('as_of',today,'horizon_days',p_days,'total',(select count(*) from candidates),
 'alerts',coalesce((select jsonb_agg(to_jsonb(l) order by l.alert_date,l.kind,l.id,l.ref) from limited l),'[]'::jsonb)) into result;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_appointment_markers(p_request_ids uuid[], p_screen text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles p where p.id=auth.uid() and p.is_active)
 or p_screen is null or p_screen not in ('installationRequests','installationSchedule','installationExecution','installationCompletion')
 or public.has_screen_permission(p_screen,'view') is distinct from true then
  raise exception 'P10_MARKER_ACCESS_DENIED' using errcode='42501';
 end if;
 if p_request_ids is null or cardinality(p_request_ids)>200 then raise exception 'P10_MARKER_BATCH_INVALID';end if;
 select coalesce(jsonb_agg(jsonb_build_object('request_id',s.request_id,'contract_number',petatoe_p0913.contract_display_number_p10(c.id,c.contract_number),'ordinal',s.ordinal,
 'session_count',(select count(*) from public.p10_contract_sessions ss where ss.contract_id=s.contract_id)) order by s.request_id),'[]'::jsonb)
 into result from public.p10_contract_sessions s
 join public.customer_contracts c on c.id=s.contract_id
 join public.installation_requests r on r.id=s.request_id
 where s.request_id=any(p_request_ids) and c.customer_id=r.customer_id
 and public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) is true;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_calendar_read(p_screen text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb; is_admin boolean; total_count bigint;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles p where p.id=auth.uid() and p.is_active)
 or p_screen is null or p_screen not in ('contractsNew','contractsSessions')
 or public.has_screen_permission(p_screen,'view') is distinct from true then raise exception 'P10_CALENDAR_DENIED' using errcode='42501';end if;
 is_admin:=public.current_user_role()='super_admin'::public.app_role;
 if not is_admin and public.has_screen_permission('installationSchedule','view') is distinct from true and public.has_screen_permission('installationExecution','view') is distinct from true then raise exception 'P10_CALENDAR_DENIED' using errcode='42501';end if;
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>41 then raise exception 'P10_CALENDAR_RANGE';end if;
 with rows as (
 select v.id,v.scheduled_date as day,v.scheduled_time as slot,v.installation_team_id as team_id,t.name as team_name,
 a.appointment_car_id as car_id,ca.name as car_name,v.status,
 case when s.id is null then 'ordinary' else 'contract' end as kind,
 petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,s.ordinal,coalesce(oh.state,'none') as hold
 from public.installation_execution_visits v
 join public.installation_requests r on r.id=v.installation_request_id
 join public.installation_teams t on t.id=v.installation_team_id
 left join lateral public.installation_team_assignment_at(v.installation_team_id,v.scheduled_date) a on true
 left join public.appointment_cars ca on ca.id=a.appointment_car_id
 left join public.p10_contract_sessions s on s.request_id=r.id
 left join public.customer_contracts c on c.id=s.contract_id
 left join public.p10_contract_operational_holds oh on oh.contract_id=s.contract_id and s.request_id=any(oh.request_ids)
 where v.scheduled_date between p_from and p_to and v.scheduled_time is not null
 and public.can_access_installation_request_scope(r.representative_id,v.installation_team_id) is true
 and (s.id is not null or (p_screen='contractsNew' and v.status in ('بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد')))
 ), limited as (select * from rows order by day,slot,team_id,id limit 1500)
 select jsonb_build_object('from',p_from,'to',p_to,'total',(select count(*) from rows),
 'complete',(select count(*) from rows)<=1500,'rows',coalesce((select jsonb_agg(to_jsonb(l) order by l.day,l.slot,l.team_id,l.id) from limited l),'[]'::jsonb)) into result;
 return result;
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
 select jsonb_build_object('contract',jsonb_build_object('id',c.id,'number',petatoe_p0913.contract_display_number_p10(c.id,c.contract_number),'name',c.contract_type,'customer_id',c.customer_id,'customer_name',cu.customer_name,'start',c.start_date,'end',c.end_date,'value',c.contract_value,'status',c.status,'notes',c.notes),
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

CREATE OR REPLACE FUNCTION public.p10_contract_scoped_context_p0932d(p_screen text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE w jsonb; b jsonb; a jsonb; show_drafts boolean; show_customers boolean; show_teams boolean; show_routes boolean;
BEGIN
 IF p_screen IS NULL OR p_screen NOT IN ('contractsNew','contractsList','contractsReceipts','contractsRenewals','contractsSettlements','contractsTemplates','contractsSettings') OR petatoe_p0913.contract_permission_p0932d(p_screen,'view') IS NOT TRUE THEN RAISE EXCEPTION 'P0932D_SCREEN_DENIED' USING ERRCODE='42501'; END IF;
 show_drafts:=p_screen IN ('contractsNew','contractsList','contractsRenewals') AND petatoe_p0913.contract_permission_p0932d('contractsNew','view');
 show_customers:=p_screen='contractsNew' AND (petatoe_p0913.contract_permission_p0932d('contractsNew','add') OR petatoe_p0913.contract_permission_p0932d('contractsNew','edit'));
 show_teams:=p_screen IN ('contractsNew','contractsList','contractsSettlements') AND (petatoe_p0913.contract_permission_p0932d(p_screen,'add') OR petatoe_p0913.contract_permission_p0932d(p_screen,'edit'));
 show_routes:=p_screen IN ('contractsNew','contractsReceipts','contractsSettlements') AND petatoe_p0913.contract_permission_p0932d('contractsReceipts','view');
 SELECT jsonb_build_object('booking_ready',g.booking_ready,'financial_ready',g.financial_ready,
 'drafts',coalesce((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.updated_at DESC) FROM (SELECT id,customer_id,revision,payload,approved_contract_id,updated_at FROM public.p10_contract_drafts WHERE show_drafts AND actor_id=auth.uid() AND petatoe_p0913.contract_customer_scope_p0932d(customer_id) ORDER BY updated_at DESC LIMIT 200)d),'[]'::jsonb),
 'contracts',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.created_at DESC) FROM (SELECT c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,c.customer_id,c.contract_type,c.start_date,c.end_date,c.contract_value,c.status,c.created_at,(SELECT count(*) FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) session_count FROM public.customer_contracts c WHERE p_screen IN ('contractsList','contractsReceipts','contractsRenewals','contractsSettlements') AND petatoe_p0913.contract_scope_p0932d(c.id) AND EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) ORDER BY c.created_at DESC LIMIT 200)c),'[]'::jsonb)) INTO w FROM public.p10_contract_release_gate g WHERE singleton;
 SELECT jsonb_build_object(
 'customers',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.customer_name,'neighborhood_id',c.neighborhood_id) ORDER BY c.customer_name) FROM public.customers c WHERE show_customers AND petatoe_p0913.contract_customer_scope_p0932d(c.id)),'[]'::jsonb),
 'neighborhoods',coalesce((SELECT jsonb_agg(jsonb_build_object('id',n.id,'name',n.name) ORDER BY n.name) FROM public.installation_neighborhoods n WHERE n.is_active AND show_customers),'[]'::jsonb),
 'services',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'default_price',s.default_price) ORDER BY s.name) FROM public.installation_service_types s WHERE s.is_active AND p_screen IN ('contractsNew','contractsTemplates','contractsSettlements')),'[]'::jsonb),
 'receipt_routes',coalesce((SELECT jsonb_agg(jsonb_build_object('method',r.method,'treasury_label',r.treasury_label) ORDER BY r.method) FROM public.p10_receipt_routes r WHERE r.approved AND r.branch_id=1 AND show_routes),'[]'::jsonb),
 'teams',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'car_id',t.appointment_car_id,'car_name',a.name) ORDER BY t.name) FROM public.installation_teams t JOIN public.appointment_cars a ON a.id=t.appointment_car_id WHERE show_teams AND t.status NOT IN ('غير نشطة','إجازة') AND a.is_active AND (public.current_user_role()<>'viewer' OR public.can_access_installation_team(t.id))),'[]'::jsonb)) INTO b;
 SELECT jsonb_build_object('templates',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.updated_at DESC) FROM (SELECT id,name,duration_days,revision,sessions,archived,updated_at FROM public.p10_contract_templates WHERE NOT archived AND p_screen IN ('contractsNew','contractsTemplates') AND petatoe_p0913.contract_permission_p0932d('contractsTemplates','view') ORDER BY updated_at DESC LIMIT 200)t),'[]'::jsonb),'sessions','[]'::jsonb,'counts',jsonb_build_object('contracts',0,'sessions',0,'completed',0,'contracted_value',0)) INTO a;
 RETURN jsonb_build_object('workspace',w,'catalog',b,'admin',a);
END $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_scoped_overview_p0932c(p_screen text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=auth.uid(); out_rows jsonb;
begin
 if p_screen not in ('contractsDashboard','contractsList','contractsReports','contractsTemplates') or petatoe_p0913.actor_screen_p0932c(a,p_screen,'view') is not true then raise exception 'P10_SCOPED_VIEW_DENIED' using errcode='42501'; end if;
 if p_screen='contractsTemplates' then
 return jsonb_build_object('templates',coalesce((select jsonb_agg(to_jsonb(t) order by t.updated_at desc) from (select id,name,duration_days,revision,sessions,archived,updated_at from public.p10_contract_templates where not archived order by updated_at desc limit 200)t),'[]'::jsonb));
 end if;
 with allowed as (
 select c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,c.contract_type,c.start_date,c.end_date,c.contract_value,c.status,c.created_at,
 (select count(*) from public.p10_contract_sessions s where s.contract_id=c.id) session_count,
 (select count(*) from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where s.contract_id=c.id and r.status='مكتمل') completed_count
 from public.customer_contracts c
 where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id)
 and not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id and petatoe_p0913.actor_visit_scope_p0932c(a,s.request_id,array(select v.id from public.installation_execution_visits v where v.installation_request_id=s.request_id)) is not true)
 )
 select jsonb_build_object('contracts',coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc) from (select * from allowed order by created_at desc limit 200)x),'[]'::jsonb),'counts',(select jsonb_build_object('contracts',count(*),'sessions',coalesce(sum(session_count),0),'completed',coalesce(sum(completed_count),0),'contracted_value',coalesce(sum(contract_value),0)) from allowed)) into out_rows;
 return out_rows;
end $function$;

CREATE OR REPLACE FUNCTION public.p10_contract_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 perform public.p10_assert_admin();
 select jsonb_build_object(
 'booking_ready',g.booking_ready,'financial_ready',g.financial_ready,
 'drafts',coalesce((select jsonb_agg(to_jsonb(d) order by d.updated_at desc) from (select id,customer_id,revision,payload,approved_contract_id,updated_at from public.p10_contract_drafts where actor_id=auth.uid() order by updated_at desc limit 200) d),'[]'::jsonb),
 'contracts',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from (select c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,c.customer_id,c.contract_type,c.start_date,c.end_date,c.contract_value,c.status,c.created_at,(select count(*) from public.p10_contract_sessions s where s.contract_id=c.id) session_count from public.customer_contracts c where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) order by c.created_at desc limit 200) c),'[]'::jsonb)
 ) into result from public.p10_contract_release_gate g where singleton;
 return result;
end $function$;
DO $verify$
DECLARE expected bigint; actual bigint; a text; b text; cid uuid; n bigint; h bigint;
BEGIN
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_admin_read()'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_DISPLAY_ACL_p10_contract_admin_read'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_alerts(integer)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_DISPLAY_ACL_p10_contract_alerts'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_appointment_markers(uuid[], text)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,service_role=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_DISPLAY_ACL_p10_contract_appointment_markers'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_calendar_read(text, date, date)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_DISPLAY_ACL_p10_contract_calendar_read'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_detail(uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_DISPLAY_ACL_p10_contract_detail'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_scoped_context_p0932d(text)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_DISPLAY_ACL_p10_contract_scoped_context_p0932d'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_scoped_overview_p0932c(text)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_DISPLAY_ACL_p10_contract_scoped_overview_p0932c'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_workspace()'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_DISPLAY_ACL_p10_contract_workspace'; END IF;
 SELECT next_value INTO STRICT expected FROM petatoe_p0913.contract_number_serial_p10;
 SELECT count(*) INTO n FROM public.customer_contracts;
 SELECT count(*) INTO h FROM petatoe_p0913.contract_number_history_p10 x JOIN public.customer_contracts c ON c.id=x.contract_id AND c.contract_number=x.previous_number WHERE petatoe_p0913.contract_display_number_p10(c.id,c.contract_number)=x.assigned_number;
 IF n<>h OR expected<>1000001+n THEN RAISE EXCEPTION 'P10_SERIAL_BACKFILL_FAILED'; END IF;
 SELECT customer_id INTO cid FROM public.customer_contracts ORDER BY created_at,id LIMIT 1;
 IF cid IS NOT NULL THEN
  BEGIN
   INSERT INTO public.customer_contracts(contract_number,customer_id,start_date,contract_value,status) VALUES('ignored',cid,date '2027-01-01',0,'مسودة') RETURNING contract_number INTO a;
   INSERT INTO public.customer_contracts(contract_number,customer_id,start_date,contract_value,status) VALUES('ignored',cid,date '2028-01-01',0,'مسودة') RETURNING contract_number INTO b;
   IF a<>'CTR-2027-'||expected::text OR b<>'CTR-2028-'||(expected+1)::text THEN RAISE EXCEPTION 'P10_SERIAL_ALLOCATOR_FAILED'; END IF;
   BEGIN
    UPDATE public.customer_contracts SET contract_number='CTR-2027-9999999' WHERE contract_number=a;
    RAISE EXCEPTION 'P10_SERIAL_MUTATION_ACCEPTED';
   EXCEPTION WHEN raise_exception THEN
    IF SQLERRM<>'P10_CONTRACT_NUMBER_IMMUTABLE' THEN RAISE; END IF;
   END;
   RAISE EXCEPTION USING ERRCODE='ZP001',MESSAGE='rollback fixture';
  EXCEPTION WHEN SQLSTATE 'ZP001' THEN NULL;
  END;
 END IF;
 SELECT next_value INTO STRICT actual FROM petatoe_p0913.contract_number_serial_p10;
 IF actual<>expected OR (SELECT count(*) FROM public.customer_contracts)<>n THEN RAISE EXCEPTION 'P10_SERIAL_FIXTURE_ROLLBACK_FAILED'; END IF;
 IF has_function_privilege('authenticated','petatoe_p0913.assign_contract_number_p10()','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.contract_display_number_p10(uuid,text)','EXECUTE') OR has_table_privilege('authenticated','petatoe_p0913.contract_number_serial_p10','UPDATE') OR has_table_privilege('anon','petatoe_p0913.contract_number_history_p10','SELECT') THEN RAISE EXCEPTION 'P10_SERIAL_ACL_FAILED'; END IF;
END $verify$;
