CREATE FUNCTION public.daftra_p0913_execution_port(p_actor uuid,p_issue uuid,p_action text,p_revision bigint,p_operation uuid DEFAULT NULL,p_fingerprint text DEFAULT NULL,p_ticket uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $body$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; a boolean;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT a FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action='status' THEN RETURN jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'ledger',public.daftra_p09_internal_invoice_plan(q.visit_ids)); END IF;
 IF s.requested_mode<>'live' OR NOT a THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF p_action='reserve' THEN RETURN petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 ELSIF p_action='claim' THEN RETURN petatoe_p0913.claim_reserved(p_issue,p_actor,p_operation,p_fingerprint,p_revision);
 ELSIF p_action='consume' THEN RETURN petatoe_p0913.consume_ticket(p_issue,p_operation,p_actor,p_ticket,p_fingerprint,p_revision);
 END IF;
 RAISE EXCEPTION 'P0913_ACTION';
END $body$;
REVOKE ALL ON FUNCTION public.daftra_p0913_execution_port(uuid,uuid,text,bigint,uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0913_execution_port(uuid,uuid,text,bigint,uuid,text,uuid) TO service_role;
DO $test$
BEGIN
 IF has_function_privilege('anon','public.daftra_p0913_execution_port(uuid,uuid,text,bigint,uuid,text,uuid)','EXECUTE') OR has_function_privilege('authenticated','public.daftra_p0913_execution_port(uuid,uuid,text,bigint,uuid,text,uuid)','EXECUTE') OR NOT has_function_privilege('service_role','public.daftra_p0913_execution_port(uuid,uuid,text,bigint,uuid,text,uuid)','EXECUTE') THEN RAISE EXCEPTION 'P0913_ACL'; END IF;
 BEGIN
 PERFORM public.daftra_p0913_execution_port(NULL,NULL,'status',4);
 RAISE EXCEPTION 'P0913_TEST_UNEXPECTED';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'P0913_DENIED' THEN RAISE; END IF; END;
END $test$;