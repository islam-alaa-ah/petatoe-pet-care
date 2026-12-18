-- P09.14 read-only UI contracts. Existing settings/manual workflow unchanged.
BEGIN;
CREATE FUNCTION public.daftra_p0914_workspace()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE b jsonb; item jsonb; q public.daftra_invoice_issue_requests%ROWTYPE; rows_out jsonb:='[]'; completed jsonb:='[]'; l jsonb; n text;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_DENIED' USING ERRCODE='42501'; END IF;
 b:=public.daftra_p09_workspace_r2();
 IF b->>'code' IS DISTINCT FROM 'P090607_INVOICE_WORKSPACE' OR b->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'P0914_WORKSPACE_HOLD'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(b->'queue') LOOP
  -- Only the original actor may invoke general execution review.
  SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='awaiting_issue' AND request_id::text=item->>'requestId' AND anchor_visit_id::text=item->>'visitId' AND snapshot_sha256=encode(sha256(convert_to(snapshot::text,'UTF8')),'hex');
  IF FOUND THEN item:=item||jsonb_build_object('issueId',q.id); END IF;
  rows_out:=rows_out||jsonb_build_array(item);
 END LOOP;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='complete' ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState','complete','verifiedNumber',n));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $$;
REVOKE ALL ON FUNCTION public.daftra_p0914_workspace() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0914_workspace() TO authenticated;
CREATE FUNCTION public.daftra_p0914_readiness()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE s public.daftra_integration_settings%ROWTYPE; a boolean; scoped bigint;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
 OR public.has_screen_permission('daftraSettings','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 SELECT enabled INTO STRICT a FROM petatoe_p0913.activation WHERE singleton;
 SELECT count(*) INTO scoped FROM petatoe_p0913.paid_service_contract_review c WHERE petatoe_p0913.service_contract_eligible(c.crm_id,c.product_id,c.quantity,c.gross_unit,c.source_id,c.store_id,1);
 RETURN jsonb_build_object('code','P0914_READINESS','mode',s.requested_mode,'revision',s.revision,'activationEnabled',a,'liveReady',false,'dispatchAllowed',false,'scopedContracts',scoped,'pendingIssues',(SELECT count(*) FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue'),'pendingAppointments',(SELECT count(*) FROM public.installation_execution_visits WHERE status='بانتظار التأكيد'),'completedIssues',(SELECT count(*) FROM public.daftra_invoice_issue_requests WHERE status='complete'),'blockers',jsonb_build_array('DISPATCH_RUNTIME_NOT_VERIFIED','GENERAL_FINALIZATION_NOT_VERIFIED','LIVE_ACTIVATION_LOCKED'));
END $$;
REVOKE ALL ON FUNCTION public.daftra_p0914_readiness() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0914_readiness() TO authenticated;
COMMIT;