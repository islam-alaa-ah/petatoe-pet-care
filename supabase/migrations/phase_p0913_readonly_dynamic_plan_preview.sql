-- P09.13 read-only financial plan preview; never reserves or dispatches.
BEGIN;
CREATE FUNCTION petatoe_p0913.preview_paid_service(p_issue uuid,p_actor uuid,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE;
 r jsonb; l jsonb; plan jsonb; ids uuid[]; sk text; fp text; enabled_now boolean; b jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR SHARE;
 IF q.actor_id IS DISTINCT FROM p_actor OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 b:=jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',enabled_now,'queueState',q.status,'dispatchAllowed',false,'reservationAllowed',false);
 l:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF q.status='complete' THEN
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text
    OR NOT EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence e WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint)
  THEN RETURN b||jsonb_build_object('reason','COMPLETED_EVIDENCE_HOLD'); END IF;
  RETURN b||jsonb_build_object('reason','ALREADY_COMPLETE','snapshot',l);
 END IF;
 IF q.status<>'awaiting_issue' OR l->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
  RETURN b||jsonb_build_object('reason','EXISTING_OPERATION_REVIEW');
 END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RETURN b||jsonb_build_object('reason','REQUEST_BUSY'); END IF;
 r:=petatoe_p0913.read_issue(q.id);
 IF (r @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR coalesce((r->>'lineCount')::int,0)<1 OR r->>'lineCount' IS DISTINCT FROM r->>'matchedLineCount' THEN RETURN b||jsonb_build_object('reason','LOCAL_READINESS_HOLD'); END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RETURN b||jsonb_build_object('reason','LOCAL_REFERENCE_HOLD'); END IF;
 IF (q.snapshot->>'executionDate')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RETURN b||jsonb_build_object('reason','EXECUTION_DATE_HOLD'); END IF;
 BEGIN
  plan:=petatoe_p0913.build_paid_service_plan(q.id);
 EXCEPTION WHEN OTHERS THEN
  RETURN b||jsonb_build_object('reason',CASE WHEN SQLERRM IN ('P0913_ITEM_REVIEW_REQUIRED','P0913_UNSUPPORTED_PLAN','P0913_LINE_AMOUNT','P0913_LINE_ROUNDING','P0913_FINANCIAL_TOTAL') THEN SQLERRM WHEN SQLSTATE IN ('P0002','P0003') THEN 'MAPPING_MISSING_OR_AMBIGUOUS' ELSE 'PLAN_BUILD_HOLD' END);
 END;
 SELECT array_agg(DISTINCT x ORDER BY x) INTO ids FROM unnest(q.visit_ids) x;
 sk:='visits:'||encode(sha256(convert_to(array_to_string(ids,','),'UTF8')),'hex');
 fp:=encode(sha256(convert_to(jsonb_build_object('kind','invoice','scope',sk,'plan',plan)::text,'UTF8')),'hex');
 RETURN b||jsonb_build_object('reason','LOCAL_PLAN_PREVIEW','snapshot',jsonb_build_object('reason','UNRESERVED_PLAN_PREVIEW','scopeKey',sk,'fingerprint',fp,'plan',plan),'remoteEvidenceVerified',false);
END $$;
REVOKE ALL ON FUNCTION petatoe_p0913.preview_paid_service(uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.daftra_p0913_execution_port(p_actor uuid, p_issue uuid, p_action text, p_revision bigint, p_operation uuid DEFAULT NULL::uuid, p_fingerprint text DEFAULT NULL::text, p_ticket uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; a boolean;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT a FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action='status' THEN RETURN jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'ledger',public.daftra_p09_internal_invoice_plan(q.visit_ids)); END IF;
 IF p_action='preview' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_PREVIEW_INPUT'; END IF;
  RETURN petatoe_p0913.preview_paid_service(q.id,p_actor,p_revision);
 END IF;
 IF s.requested_mode<>'live' OR NOT a THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF p_action='reserve' THEN RETURN petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 ELSIF p_action='claim' THEN RETURN petatoe_p0913.claim_reserved(p_issue,p_actor,p_operation,p_fingerprint,p_revision);
 ELSIF p_action='consume' THEN RETURN petatoe_p0913.consume_ticket(p_issue,p_operation,p_actor,p_ticket,p_fingerprint,p_revision);
 END IF;
 RAISE EXCEPTION 'P0913_ACTION';
END $function$
;
REVOKE ALL ON FUNCTION public.daftra_p0913_execution_port(uuid,uuid,text,bigint,uuid,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.daftra_p0913_execution_port(uuid,uuid,text,bigint,uuid,text,uuid) TO service_role;
COMMIT;