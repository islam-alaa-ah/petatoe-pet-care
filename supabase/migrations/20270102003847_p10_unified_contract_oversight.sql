-- Unified read-only contract oversight. Preserve existing full-contract scope and financial permissions.
DO $guard$ BEGIN
 IF md5(pg_get_functiondef('public.p10_contract_calendar_read(text,date,date)'::regprocedure)) <> 'f7b28f8d81d7449f2997e8e588d32215' THEN RAISE EXCEPTION 'P10_DASHBOARD_BASELINE'; END IF;
 IF EXISTS(SELECT 1 FROM public.role_screen_permissions s WHERE s.screen_key='contractsSessions' AND s.can_view AND NOT EXISTS(SELECT 1 FROM public.role_screen_permissions d WHERE d.role=s.role AND d.screen_key='contractsDashboard' AND d.can_view)) THEN RAISE EXCEPTION 'P10_DASHBOARD_PERMISSION_MIGRATION_REVIEW'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION public.p10_contract_calendar_read(p_screen text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb; is_admin boolean; total_count bigint;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles p where p.id=auth.uid() and p.is_active)
 or p_screen is null or p_screen not in ('contractsNew','contractsDashboard')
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
CREATE FUNCTION public.p10_contract_oversight_read()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $fn$
DECLARE can_fin boolean; result jsonb; today date:=(now() at time zone 'Asia/Riyadh')::date;
BEGIN
 IF auth.uid() IS NULL OR petatoe_p0913.contract_permission_p0932d('contractsDashboard','view') IS NOT TRUE THEN RAISE EXCEPTION 'P10_OVERSIGHT_DENIED' USING ERRCODE='42501'; END IF;
 can_fin:=petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view');
 WITH visible AS MATERIALIZED (
 SELECT c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) contract_number,c.contract_type,cu.customer_name,c.start_date,c.end_date,c.status,c.contract_value,c.created_at,
 (SELECT count(*) FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) session_count,
 (SELECT count(*) FROM public.p10_contract_sessions s JOIN public.installation_requests r ON r.id=s.request_id WHERE s.contract_id=c.id AND r.status='مكتمل') completed_count
 FROM public.customer_contracts c JOIN public.customers cu ON cu.id=c.customer_id WHERE EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) AND petatoe_p0913.contract_scope_p0932d(c.id) IS TRUE
 ), limited AS MATERIALIZED (SELECT * FROM visible ORDER BY created_at DESC,id LIMIT 200),
 contracts AS MATERIALIZED (SELECT l.*,CASE WHEN can_fin THEN public.p10_contract_financial_read(l.id)->'local_contract_balance' ELSE NULL END balance FROM limited l),
 sessions AS MATERIALIZED (
 SELECT s.id,s.contract_id,s.ordinal,r.request_number,r.status,r.scheduled_date date,r.scheduled_time time,r.installation_team_id team_id,t.name team_name,s.agreed_value,
 EXISTS(SELECT 1 FROM public.p10_contract_operational_holds oh WHERE oh.contract_id=s.contract_id AND s.request_id=ANY(oh.request_ids)) paused,
 CASE WHEN can_fin THEN EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.installation_request_id=r.id AND i.status='صادرة') ELSE NULL END issued,
 CASE WHEN can_fin THEN EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=r.id AND q.status='awaiting_issue') ELSE NULL END pending
 FROM public.p10_contract_sessions s JOIN limited c ON c.id=s.contract_id JOIN public.installation_requests r ON r.id=s.request_id LEFT JOIN public.installation_teams t ON t.id=r.installation_team_id
 ), limited_sessions AS (SELECT * FROM sessions ORDER BY date NULLS FIRST,time NULLS FIRST,id LIMIT 1500)
 SELECT jsonb_build_object('as_of',today,'financial_visible',can_fin,'complete',(SELECT count(*) FROM visible)<=200 AND (SELECT count(*) FROM sessions)<=1500,
 'contracts',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.created_at DESC,c.id) FROM contracts c),'[]'::jsonb),
 'sessions',coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.date,s.time,s.id) FROM limited_sessions s),'[]'::jsonb)) INTO result;
 RETURN result;
END $fn$;
REVOKE ALL ON FUNCTION public.p10_contract_oversight_read() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.p10_contract_oversight_read() TO authenticated;
UPDATE public.app_screens SET is_active=false WHERE screen_key='contractsSessions' AND is_active=true;
DO $check$ BEGIN
 IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_calendar_read(text,date,date)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres}' OR has_function_privilege('anon','public.p10_contract_oversight_read()','EXECUTE') THEN RAISE EXCEPTION 'P10_OVERSIGHT_ACL';END IF;
 BEGIN PERFORM public.p10_contract_oversight_read(); RAISE EXCEPTION 'P10_OVERSIGHT_UNAUTH_ACCEPTED'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $check$;