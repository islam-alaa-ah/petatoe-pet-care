-- Scoped contract-list metrics, no financial writes.
DO $guard$ BEGIN
IF md5(pg_get_functiondef('public.p10_contract_scoped_context_p0932d(text)'::regprocedure)) <> '86d8497d253b5dcbcb7a1d0ef8d634eb' THEN RAISE EXCEPTION 'P10_LIST_METRICS_BASELINE'; END IF;
IF md5(pg_get_functiondef('public.p10_contract_workspace()'::regprocedure)) <> '7bcd2117807e2c7dab2351054b8a1da5' THEN RAISE EXCEPTION 'P10_LIST_METRICS_BASELINE'; END IF;
END $guard$;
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
 'contracts',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.created_at DESC) FROM (SELECT c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,c.customer_id,c.contract_type,c.start_date,c.end_date,c.contract_value,c.status,c.created_at,(SELECT count(*) FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) session_count, CASE WHEN (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) IS TRUE THEN (SELECT coalesce(sum(e.amount),0) FROM public.p10_contract_receipt_evidence e WHERE e.contract_id=c.id) ELSE NULL END AS received_total, CASE WHEN (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) IS TRUE THEN (SELECT count(DISTINCT s.id) FROM public.p10_contract_sessions s JOIN public.sales_invoices i ON i.installation_request_id=s.request_id AND i.status='صادرة' WHERE s.contract_id=c.id) ELSE NULL END AS billed_sessions FROM public.customer_contracts c WHERE p_screen IN ('contractsList','contractsReceipts','contractsRenewals','contractsSettlements') AND petatoe_p0913.contract_scope_p0932d(c.id) AND EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.contract_id=c.id) ORDER BY c.created_at DESC LIMIT 200)c),'[]'::jsonb)) INTO w FROM public.p10_contract_release_gate g WHERE singleton;
 SELECT jsonb_build_object(
 'customers',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.customer_name,'neighborhood_id',c.neighborhood_id) ORDER BY c.customer_name) FROM public.customers c WHERE show_customers AND petatoe_p0913.contract_customer_scope_p0932d(c.id)),'[]'::jsonb),
 'neighborhoods',coalesce((SELECT jsonb_agg(jsonb_build_object('id',n.id,'name',n.name) ORDER BY n.name) FROM public.installation_neighborhoods n WHERE n.is_active AND show_customers),'[]'::jsonb),
 'services',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'default_price',s.default_price) ORDER BY s.name) FROM public.installation_service_types s WHERE s.is_active AND p_screen IN ('contractsNew','contractsTemplates','contractsSettlements')),'[]'::jsonb),
 'receipt_routes',coalesce((SELECT jsonb_agg(jsonb_build_object('method',r.method,'treasury_label',r.treasury_label) ORDER BY r.method) FROM public.p10_receipt_routes r WHERE r.approved AND r.branch_id=1 AND show_routes),'[]'::jsonb),
 'teams',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'car_id',t.appointment_car_id,'car_name',a.name) ORDER BY t.name) FROM public.installation_teams t JOIN public.appointment_cars a ON a.id=t.appointment_car_id WHERE show_teams AND t.status NOT IN ('غير نشطة','إجازة') AND a.is_active AND (public.current_user_role()<>'viewer' OR public.can_access_installation_team(t.id))),'[]'::jsonb)) INTO b;
 SELECT jsonb_build_object('templates',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.updated_at DESC) FROM (SELECT id,name,duration_days,revision,sessions,archived,updated_at FROM public.p10_contract_templates WHERE NOT archived AND p_screen IN ('contractsNew','contractsTemplates') AND petatoe_p0913.contract_permission_p0932d('contractsTemplates','view') ORDER BY updated_at DESC LIMIT 200)t),'[]'::jsonb),'sessions','[]'::jsonb,'counts',jsonb_build_object('contracts',0,'sessions',0,'completed',0,'contracted_value',0)) INTO a;
 RETURN jsonb_build_object('workspace',w,'catalog',b,'admin',a);
END $function$;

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
 'contracts',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from (select c.id,petatoe_p0913.contract_display_number_p10(c.id,c.contract_number) AS contract_number,c.customer_id,c.contract_type,c.start_date,c.end_date,c.contract_value,c.status,c.created_at,(select count(*) from public.p10_contract_sessions s where s.contract_id=c.id) session_count, CASE WHEN (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) IS TRUE THEN (SELECT coalesce(sum(e.amount),0) FROM public.p10_contract_receipt_evidence e WHERE e.contract_id=c.id) ELSE NULL END AS received_total, CASE WHEN (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) IS TRUE THEN (SELECT count(DISTINCT s.id) FROM public.p10_contract_sessions s JOIN public.sales_invoices i ON i.installation_request_id=s.request_id AND i.status='صادرة' WHERE s.contract_id=c.id) ELSE NULL END AS billed_sessions from public.customer_contracts c where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) order by c.created_at desc limit 200) c),'[]'::jsonb)
 ) into result from public.p10_contract_release_gate g where singleton;
 return result;
end $function$;
DO $check$ BEGIN
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_scoped_context_p0932d(text)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres}' THEN RAISE EXCEPTION 'P10_LIST_METRICS_ACL'; END IF;
IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_workspace()'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_LIST_METRICS_ACL'; END IF;
END $check$;
