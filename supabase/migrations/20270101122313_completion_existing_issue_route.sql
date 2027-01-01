-- Resolve an existing protected issue before opening legacy invoice conversion.
CREATE FUNCTION public.daftra_completion_issue_route(p_request uuid,p_visit uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $fn$
DECLARE q public.daftra_invoice_issue_requests%rowtype; n bigint; rev bigint;
BEGIN
 IF auth.uid() IS NULL OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE
 OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=auth.uid() AND u.is_active)
 OR NOT EXISTS(SELECT 1 FROM public.installation_requests r WHERE r.id=p_request AND public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) IS TRUE)
 OR (p_visit IS NOT NULL AND petatoe_p0913.confirmation_visit_data_scope_p0932(p_request,p_visit) IS NOT TRUE)
 THEN RAISE EXCEPTION 'P10_COMPLETION_ROUTE_DENIED' USING ERRCODE='42501'; END IF;
 SELECT count(*) INTO n FROM public.daftra_invoice_issue_requests x WHERE x.request_id=p_request AND x.status='awaiting_issue'
 AND (p_visit IS NULL OR p_visit=ANY(x.visit_ids));
 IF n>1 THEN RETURN jsonb_build_object('route','blocked'); END IF;
 IF n=1 THEN
  SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests x WHERE x.request_id=p_request AND x.status='awaiting_issue'
  AND (p_visit IS NULL OR p_visit=ANY(x.visit_ids));
  IF petatoe_p0913.workspace_read_scope_p0932(q.request_id,q.visit_ids) IS NOT TRUE
  OR petatoe_p0913.invoice_issue_p0932c(auth.uid(),q.id) IS NOT TRUE
  OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
  THEN RETURN jsonb_build_object('route','blocked'); END IF;
  SELECT revision INTO STRICT rev FROM public.daftra_integration_settings WHERE singleton;
  RETURN jsonb_build_object('route','review','issueId',q.id,'revision',rev);
 END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.installation_request_id=p_request AND i.status IS DISTINCT FROM 'ملغاة'
 AND (p_visit IS NULL OR i.installation_execution_visit_id IS NULL OR p_visit=ANY(public.get_installation_execution_group_visit_ids(p_request,i.installation_execution_visit_id))))
 THEN RETURN jsonb_build_object('route','complete'); END IF;
 -- A different pending issue on this request must not fall through to legacy conversion.
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests x WHERE x.request_id=p_request AND x.status='awaiting_issue')
 THEN RETURN jsonb_build_object('route','blocked'); END IF;
 RETURN jsonb_build_object('route','legacy');
END $fn$;
REVOKE ALL ON FUNCTION public.daftra_completion_issue_route(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_completion_issue_route(uuid,uuid) TO authenticated;
DO $check$ BEGIN
 IF has_function_privilege('anon','public.daftra_completion_issue_route(uuid,uuid)','EXECUTE')
 OR NOT has_function_privilege('authenticated','public.daftra_completion_issue_route(uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'COMPLETION_ROUTE_ACL'; END IF;
 BEGIN
  PERFORM public.daftra_completion_issue_route(NULL,NULL);
  RAISE EXCEPTION 'COMPLETION_ROUTE_UNAUTHENTICATED_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $check$;
