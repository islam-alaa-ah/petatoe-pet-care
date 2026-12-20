-- P09.27C2A: read-only, authenticated warehouse scope for one verified invoice.
CREATE FUNCTION public.daftra_p0927_inventory_scope(p_issue uuid)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $p0927_scope$
DECLARE out_json jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
 OR public.has_screen_permission('daftraInventory','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0927_WAREHOUSE_DENIED' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object('code','P0927_INVENTORY_SCOPE','issueId',p.issue,'remoteInvoice',p.remote_invoice::text,'invoiceNumber',i.invoice_number,'invoiceDate',i.invoice_date::text,'storeId',p.store_id::text,
  'intent',jsonb_build_object('branchId',l.plan#>>'{intent,branchId}','storeId',l.plan#>>'{intent,storeId}','sourceId',l.plan#>>'{intent,sourceId}','reference',l.plan#>>'{intent,reference}','lines',l.plan#>'{intent,lines}'),'writeAllowed',false)
 INTO out_json
 FROM petatoe_p0913.inventory_dispatch_pending p
 JOIN petatoe_p12.finalization_evidence f ON f.issue=p.issue AND f.operation=p.operation AND f.remote_invoice=p.remote_invoice AND f.electronic_status='Valid'
 JOIN public.daftra_p0906_operation_ledger l ON l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice
 JOIN public.daftra_invoice_issue_requests q ON q.id=p.issue AND q.status='complete'
 JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice
 WHERE p.issue=p_issue AND l.plan->>'schemaVersion'='2' AND l.plan->>'issueRequestId'=q.id::text AND l.plan->>'snapshotSha256'=q.snapshot_sha256
 AND q.snapshot_sha256=encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 AND l.plan#>>'{intent,branchId}'='1' AND l.plan#>>'{intent,storeId}'=p.store_id::text
 AND (l.plan#>>'{intent,sourceId}',p.store_id::text) IN (('1','2'),('2','3'))
 AND coalesce(l.plan#>>'{intent,invoiceDate}',l.plan#>>'{intent,executionDate}')=i.invoice_date::text
 AND EXISTS(SELECT 1 FROM jsonb_array_elements(l.plan#>'{intent,lines}') x WHERE x->'stock'='true'::jsonb);
 RETURN coalesce(out_json,jsonb_build_object('code','P0927_INVENTORY_SCOPE_HOLD','writeAllowed',false));
END $p0927_scope$;
REVOKE ALL ON FUNCTION public.daftra_p0927_inventory_scope(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0927_inventory_scope(uuid) TO authenticated;
