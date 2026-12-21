-- Exact linked-invoice return review, independent of the recent workspace list.
CREATE FUNCTION public.daftra_p0914_return_rows(p_invoice_ids uuid[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE uid uuid:=auth.uid(); s public.daftra_integration_settings%ROWTYPE; x record; l jsonb; result jsonb:='[]'; stock_state text;
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=uid AND is_active AND role='super_admin')
 OR public.has_screen_permission('salesInvoices','edit') IS NOT TRUE
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE
 OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_RETURN_DENIED' USING ERRCODE='42501';END IF;
 IF coalesce(cardinality(p_invoice_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_invoice_ids,NULL::uuid) IS NOT NULL THEN RAISE EXCEPTION 'P0914_RETURN_INPUT' USING ERRCODE='22023';END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 FOR x IN
  SELECT q.id,q.request_id,q.visit_ids,q.snapshot,q.snapshot_sha256,i.id local_id,i.invoice_number,i.request_number local_number,e.operation,e.remote_invoice
  FROM petatoe_p12.finalization_evidence e
  JOIN public.daftra_invoice_issue_requests q ON q.id=e.issue AND q.actor_id=uid AND q.status='complete'
  JOIN public.sales_invoices i ON i.id=e.local_invoice AND i.installation_request_id=q.request_id
  JOIN public.installation_requests r ON r.id=q.request_id
  WHERE e.local_invoice=ANY(p_invoice_ids) AND e.approved_actor=uid AND e.electronic_status='Valid'
  AND i.source_type='installation' AND i.status='صادرة' AND i.is_without_invoice IS FALSE
  AND i.invoice_number IS NOT NULL AND btrim(i.invoice_number)<>''
  AND public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) IS TRUE
  AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released')
  ORDER BY i.id
 LOOP
  IF x.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(x.snapshot::text,'UTF8')),'hex') THEN CONTINUE;END IF;
  l:=public.daftra_p09_internal_invoice_plan(x.visit_ids);
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete'
  OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM x.id::text OR l->>'operationId' IS DISTINCT FROM x.operation::text
  OR l->>'remoteId' IS DISTINCT FROM x.remote_invoice::text THEN CONTINUE;END IF;
  stock_state:=CASE
   WHEN EXISTS(SELECT 1 FROM jsonb_array_elements(l#>'{plan,intent,lines}') z WHERE z->'stock' IS DISTINCT FROM 'false'::jsonb AND NOT(l#>>'{plan,schemaVersion}'='1' AND z->>'productId'='247' AND z->>'quantity'='1' AND NOT(z?'stock')))
   OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_dispatch_pending WHERE issue=x.id)
   OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=x.id)
   OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=x.id)
   THEN 'review_required' ELSE 'nonstock' END;
  result:=result||jsonb_build_array(jsonb_build_object('localInvoiceId',x.local_id,'localRequestNumber',x.local_number,'issueId',x.id,'requestNumber',x.snapshot->'requestNumber','customerName',x.snapshot->'customerName','executionDate',x.snapshot->'executionDate','visitCount',x.snapshot->'visitCount','net',x.snapshot->'net','gross',x.snapshot->'gross','lines',x.snapshot->'lines','status','complete','executionState','complete','verifiedNumber',x.invoice_number,'stockReturnState',stock_state));
 END LOOP;
 RETURN jsonb_build_object('code','P0914_RETURN_ROWS','revision',s.revision,'completed',result,'dispatchAllowed',false);
END $f$;
REVOKE ALL ON FUNCTION public.daftra_p0914_return_rows(uuid[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0914_return_rows(uuid[]) TO authenticated;