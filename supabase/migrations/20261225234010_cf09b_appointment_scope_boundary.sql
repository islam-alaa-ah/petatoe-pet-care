DO $pre$
DECLARE f record;
BEGIN
 IF EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger WHERE state IN ('reserved','sent_unknown','remote_verified','hold')) THEN RAISE EXCEPTION 'CF09B_FINANCIAL_OPERATION_PENDING'; END IF;
 FOR f IN SELECT p.oid,p.proname,p.proowner,p.proacl FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('get_installation_execution_group_visit_ids','get_installation_execution_visit_quantity_summary','get_installation_execution_group_invoice_financials','get_installation_service_remaining_quantity','installation_request_has_remaining_quantity') LOOP
 IF pg_get_userbyid(f.proowner)<>'postgres' OR EXISTS(SELECT 1 FROM pg_depend d WHERE d.refclassid='pg_proc'::regclass AND d.refobjid=f.oid) THEN RAISE EXCEPTION 'CF09B_DEPENDENCY_DRIFT: %',f.proname; END IF;
 END LOOP;
END $pre$;
-- CF09B proposal: keep original calculations in a restricted schema and scope direct calls.
DO $guard$
BEGIN
 IF md5(pg_get_functiondef('public.get_installation_execution_group_visit_ids(uuid,uuid)'::regprocedure))<>'0b858ca7875bbfce7934be63be29dbc4' THEN RAISE EXCEPTION 'CF09B_SOURCE_DRIFT: get_installation_execution_group_visit_ids'; END IF;
 IF md5(pg_get_functiondef('public.get_installation_execution_visit_quantity_summary(uuid,uuid)'::regprocedure))<>'35ade12c18ef8446d1e1e95a90bc4596' THEN RAISE EXCEPTION 'CF09B_SOURCE_DRIFT: get_installation_execution_visit_quantity_summary'; END IF;
 IF md5(pg_get_functiondef('public.get_installation_execution_group_invoice_financials(uuid,uuid)'::regprocedure))<>'7c7334df5a101919888f72da6bd5ac7d' THEN RAISE EXCEPTION 'CF09B_SOURCE_DRIFT: get_installation_execution_group_invoice_financials'; END IF;
 IF md5(pg_get_functiondef('public.get_installation_service_remaining_quantity(uuid,uuid)'::regprocedure))<>'a0c93b3656ffa94830ee700907490bae' THEN RAISE EXCEPTION 'CF09B_SOURCE_DRIFT: get_installation_service_remaining_quantity'; END IF;
 IF md5(pg_get_functiondef('public.installation_request_has_remaining_quantity(uuid)'::regprocedure))<>'c874c2a916f7da0847b5a3cea3c851d6' THEN RAISE EXCEPTION 'CF09B_SOURCE_DRIFT: installation_request_has_remaining_quantity'; END IF;
END $guard$;
CREATE SCHEMA petatoe_cf09_private AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA petatoe_cf09_private FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA petatoe_cf09_private TO authenticated,service_role;
ALTER FUNCTION public.get_installation_execution_group_visit_ids(uuid,uuid) SET SCHEMA petatoe_cf09_private;
REVOKE ALL ON FUNCTION petatoe_cf09_private.get_installation_execution_group_visit_ids(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION petatoe_cf09_private.get_installation_execution_group_visit_ids(uuid,uuid) TO service_role;
ALTER FUNCTION public.get_installation_execution_visit_quantity_summary(uuid,uuid) SET SCHEMA petatoe_cf09_private;
REVOKE ALL ON FUNCTION petatoe_cf09_private.get_installation_execution_visit_quantity_summary(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION petatoe_cf09_private.get_installation_execution_visit_quantity_summary(uuid,uuid) TO service_role;
ALTER FUNCTION public.get_installation_execution_group_invoice_financials(uuid,uuid) SET SCHEMA petatoe_cf09_private;
REVOKE ALL ON FUNCTION petatoe_cf09_private.get_installation_execution_group_invoice_financials(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION petatoe_cf09_private.get_installation_execution_group_invoice_financials(uuid,uuid) TO service_role;
ALTER FUNCTION public.get_installation_service_remaining_quantity(uuid,uuid) SET SCHEMA petatoe_cf09_private;
REVOKE ALL ON FUNCTION petatoe_cf09_private.get_installation_service_remaining_quantity(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION petatoe_cf09_private.get_installation_service_remaining_quantity(uuid,uuid) TO service_role;
ALTER FUNCTION public.installation_request_has_remaining_quantity(uuid) SET SCHEMA petatoe_cf09_private;
REVOKE ALL ON FUNCTION petatoe_cf09_private.installation_request_has_remaining_quantity(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION petatoe_cf09_private.installation_request_has_remaining_quantity(uuid) TO service_role;
CREATE FUNCTION petatoe_cf09_private.assert_read_scope(p_request uuid,p_visit uuid,p_require_visit boolean,p_completion boolean) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $scope$
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=auth.uid() AND u.is_active)
 OR (p_completion AND public.has_screen_permission('installationCompletion','view') IS NOT TRUE)
 OR NOT (public.has_screen_permission('installationRequests','view') IS TRUE OR public.has_screen_permission('installationSchedule','view') IS TRUE OR public.has_screen_permission('installationExecution','view') IS TRUE OR public.has_screen_permission('installationCompletion','view') IS TRUE OR public.has_screen_permission('installationExceptions','view') IS TRUE OR public.has_screen_permission('installationReports','view') IS TRUE OR public.has_screen_permission('installationsOverview','view') IS TRUE)
 OR NOT EXISTS(SELECT 1 FROM public.installation_requests r WHERE r.id=p_request AND public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) IS TRUE AND public.can_access_installation_assignment(r.installation_team_id,r.assigned_technician_name) IS TRUE)
 THEN RAISE EXCEPTION 'CF09_APPOINTMENT_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 IF p_require_visit THEN
 IF NOT (public.has_screen_permission('installationExecution','view') IS TRUE OR public.has_screen_permission('installationSchedule','view') IS TRUE OR public.has_screen_permission('installationCompletion','view') IS TRUE)
 OR NOT EXISTS(SELECT 1 FROM public.installation_requests r JOIN public.installation_execution_visits a ON a.installation_request_id=r.id WHERE r.id=p_request AND a.id=p_visit AND public.can_access_installation_assignment(r.installation_team_id,a.technician_name) IS TRUE
 AND NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.installation_request_id=r.id AND v.installation_team_id IS NOT DISTINCT FROM a.installation_team_id AND v.scheduled_date IS NOT DISTINCT FROM a.scheduled_date AND public.can_access_installation_assignment(r.installation_team_id,v.technician_name) IS NOT TRUE))
 THEN RAISE EXCEPTION 'CF09_APPOINTMENT_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 END IF;
END $scope$;
REVOKE ALL ON FUNCTION petatoe_cf09_private.assert_read_scope(uuid,uuid,boolean,boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_cf09_private.scoped_get_installation_execution_group_visit_ids(p_request_id uuid, p_visit_id uuid) RETURNS uuid[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $scoped$
BEGIN
 PERFORM petatoe_cf09_private.assert_read_scope(p_request_id,p_visit_id,true,false);
 RETURN petatoe_cf09_private.get_installation_execution_group_visit_ids(p_request_id,p_visit_id);
END $scoped$;
REVOKE ALL ON FUNCTION petatoe_cf09_private.scoped_get_installation_execution_group_visit_ids(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION petatoe_cf09_private.scoped_get_installation_execution_group_visit_ids(uuid,uuid) TO authenticated;
CREATE FUNCTION public.get_installation_execution_group_visit_ids(p_request_id uuid, p_visit_id uuid) RETURNS uuid[]
LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $wrapper$
BEGIN
 IF current_user IN ('postgres','service_role') THEN
  RETURN petatoe_cf09_private.get_installation_execution_group_visit_ids(p_request_id,p_visit_id);
 END IF;
 RETURN petatoe_cf09_private.scoped_get_installation_execution_group_visit_ids(p_request_id,p_visit_id);
END $wrapper$;
REVOKE ALL ON FUNCTION public.get_installation_execution_group_visit_ids(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.get_installation_execution_group_visit_ids(uuid,uuid) TO authenticated,service_role;
CREATE FUNCTION petatoe_cf09_private.scoped_get_installation_execution_visit_quantity_summary(p_request_id uuid, p_visit_id uuid) RETURNS TABLE(request_id uuid, request_service_id uuid, service_name text, requested_quantity numeric, scheduled_current_quantity numeric, executed_quantity numeric, remaining_quantity numeric, unit_price numeric, executed_value numeric, remaining_value numeric, current_visit_id uuid, current_visit_no integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $scoped$
BEGIN
 PERFORM petatoe_cf09_private.assert_read_scope(p_request_id,p_visit_id,true,true);
 RETURN QUERY SELECT * FROM petatoe_cf09_private.get_installation_execution_visit_quantity_summary(p_request_id,p_visit_id); RETURN;
END $scoped$;
REVOKE ALL ON FUNCTION petatoe_cf09_private.scoped_get_installation_execution_visit_quantity_summary(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION petatoe_cf09_private.scoped_get_installation_execution_visit_quantity_summary(uuid,uuid) TO authenticated;
CREATE FUNCTION public.get_installation_execution_visit_quantity_summary(p_request_id uuid, p_visit_id uuid) RETURNS TABLE(request_id uuid, request_service_id uuid, service_name text, requested_quantity numeric, scheduled_current_quantity numeric, executed_quantity numeric, remaining_quantity numeric, unit_price numeric, executed_value numeric, remaining_value numeric, current_visit_id uuid, current_visit_no integer)
LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $wrapper$
BEGIN
 IF current_user IN ('postgres','service_role') THEN
  RETURN QUERY SELECT * FROM petatoe_cf09_private.get_installation_execution_visit_quantity_summary(p_request_id,p_visit_id); RETURN;
 END IF;
 RETURN QUERY SELECT * FROM petatoe_cf09_private.scoped_get_installation_execution_visit_quantity_summary(p_request_id,p_visit_id); RETURN;
END $wrapper$;
REVOKE ALL ON FUNCTION public.get_installation_execution_visit_quantity_summary(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.get_installation_execution_visit_quantity_summary(uuid,uuid) TO authenticated,service_role;
CREATE FUNCTION petatoe_cf09_private.scoped_get_installation_execution_group_invoice_financials(p_installation_request_id uuid, p_visit_id uuid) RETURNS TABLE(invoice_amount numeric, final_amount_including_tax numeric, installation_cost numeric)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $scoped$
BEGIN
 PERFORM petatoe_cf09_private.assert_read_scope(p_installation_request_id,p_visit_id,true,true);
 RETURN QUERY SELECT * FROM petatoe_cf09_private.get_installation_execution_group_invoice_financials(p_installation_request_id,p_visit_id); RETURN;
END $scoped$;
REVOKE ALL ON FUNCTION petatoe_cf09_private.scoped_get_installation_execution_group_invoice_financials(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION petatoe_cf09_private.scoped_get_installation_execution_group_invoice_financials(uuid,uuid) TO authenticated;
CREATE FUNCTION public.get_installation_execution_group_invoice_financials(p_installation_request_id uuid, p_visit_id uuid) RETURNS TABLE(invoice_amount numeric, final_amount_including_tax numeric, installation_cost numeric)
LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $wrapper$
BEGIN
 IF current_user IN ('postgres','service_role') THEN
  RETURN QUERY SELECT * FROM petatoe_cf09_private.get_installation_execution_group_invoice_financials(p_installation_request_id,p_visit_id); RETURN;
 END IF;
 RETURN QUERY SELECT * FROM petatoe_cf09_private.scoped_get_installation_execution_group_invoice_financials(p_installation_request_id,p_visit_id); RETURN;
END $wrapper$;
REVOKE ALL ON FUNCTION public.get_installation_execution_group_invoice_financials(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.get_installation_execution_group_invoice_financials(uuid,uuid) TO authenticated,service_role;
CREATE FUNCTION petatoe_cf09_private.scoped_get_installation_service_remaining_quantity(p_request_id uuid, p_request_service_id uuid) RETURNS numeric
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $scoped$
BEGIN
 PERFORM petatoe_cf09_private.assert_read_scope(p_request_id,NULL::uuid,false,false);
 RETURN petatoe_cf09_private.get_installation_service_remaining_quantity(p_request_id,p_request_service_id);
END $scoped$;
REVOKE ALL ON FUNCTION petatoe_cf09_private.scoped_get_installation_service_remaining_quantity(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION petatoe_cf09_private.scoped_get_installation_service_remaining_quantity(uuid,uuid) TO authenticated;
CREATE FUNCTION public.get_installation_service_remaining_quantity(p_request_id uuid, p_request_service_id uuid) RETURNS numeric
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $wrapper$
BEGIN
 IF current_user IN ('postgres','service_role') THEN
  RETURN petatoe_cf09_private.get_installation_service_remaining_quantity(p_request_id,p_request_service_id);
 END IF;
 RETURN petatoe_cf09_private.scoped_get_installation_service_remaining_quantity(p_request_id,p_request_service_id);
END $wrapper$;
REVOKE ALL ON FUNCTION public.get_installation_service_remaining_quantity(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.get_installation_service_remaining_quantity(uuid,uuid) TO authenticated,service_role;
CREATE FUNCTION petatoe_cf09_private.scoped_installation_request_has_remaining_quantity(p_request_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $scoped$
BEGIN
 PERFORM petatoe_cf09_private.assert_read_scope(p_request_id,NULL::uuid,false,false);
 RETURN petatoe_cf09_private.installation_request_has_remaining_quantity(p_request_id);
END $scoped$;
REVOKE ALL ON FUNCTION petatoe_cf09_private.scoped_installation_request_has_remaining_quantity(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION petatoe_cf09_private.scoped_installation_request_has_remaining_quantity(uuid) TO authenticated;
CREATE FUNCTION public.installation_request_has_remaining_quantity(p_request_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $wrapper$
BEGIN
 IF current_user IN ('postgres','service_role') THEN
  RETURN petatoe_cf09_private.installation_request_has_remaining_quantity(p_request_id);
 END IF;
 RETURN petatoe_cf09_private.scoped_installation_request_has_remaining_quantity(p_request_id);
END $wrapper$;
REVOKE ALL ON FUNCTION public.installation_request_has_remaining_quantity(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.installation_request_has_remaining_quantity(uuid) TO authenticated,service_role;

NOTIFY pgrst, 'reload schema';
