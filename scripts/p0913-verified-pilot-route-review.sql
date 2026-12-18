-- P09.13: approve only the source/store and card route proven by the completed production pilot.
-- No invoice, collection, catalog flag, ledger, activation or permission is changed.
BEGIN;
DO $review$
DECLARE e petatoe_p12.finalization_evidence%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; proof jsonb;
BEGIN
 IF NOT EXISTS (SELECT 1 FROM public.daftra_integration_settings WHERE singleton AND requested_mode='manual' AND revision=4 FOR SHARE)
 OR NOT EXISTS (SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND NOT enabled FOR SHARE) THEN RAISE EXCEPTION 'P0913_MODE_CHANGED'; END IF;
 SELECT * INTO STRICT e FROM petatoe_p12.finalization_evidence WHERE remote_invoice=1847 AND remote_payment=1844 AND invoice_journal=4455 AND payment_journal=4456 AND electronic_status='Valid';
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=e.issue AND status='complete' AND actor_id=e.approved_actor;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=e.operation AND state='complete' AND revision=3 AND remote_id=1847;
 IF NOT EXISTS (SELECT 1 FROM public.user_profiles WHERE id=e.approved_actor AND is_active AND role='super_admin')
 OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text
 OR l.plan#>>'{intent,sourceId}' IS DISTINCT FROM '2'
 OR l.plan#>>'{intent,storeId}' IS DISTINCT FROM '3'
 OR l.plan#>>'{intent,branchId}' IS DISTINCT FROM '1'
 OR l.plan#>>'{paymentEvents,0,method}' IS DISTINCT FROM 'manual_payment_20'
 OR l.plan#>>'{paymentEvents,0,treasuryId}' IS DISTINCT FROM '2'
 OR q.snapshot#>>'{receipts,0,paymentMethod}' IS DISTINCT FROM 'بطاقة'
 OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates WHERE kind='source' AND branch_id=1 AND daftra_id=2 AND crm_name='VAN B - SXB 6066')
 THEN RAISE EXCEPTION 'P0913_EVIDENCE_CHANGED'; END IF;
 proof:=jsonb_build_object('basis','completed_pilot_and_current_daftra_readback','prior_approval_actor',e.approved_actor,'approval_scope','route_identity_only','pilot_invoice',1847,'pilot_payment',1844,'invoice_journal',4455,'payment_journal',4456,'electronic_status','Valid','branch',1);
 INSERT INTO petatoe_p0913.route_review(source_id,store_id,evidence,approved_by)
 VALUES(2,3,proof||jsonb_build_object('store_name','VAN B - SXB 6066','store_active',true),e.approved_actor)
 ON CONFLICT(source_id) DO NOTHING;
 INSERT INTO petatoe_p0913.payment_route_review(local_method,remote_method,treasury_id,evidence,approved_by)
 VALUES('بطاقة','manual_payment_20',2,proof||jsonb_build_object('gateway_id',20,'gateway_label','شبكة','gateway_active',true,'treasury_active',true),e.approved_actor)
 ON CONFLICT(local_method) DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.route_review WHERE source_id=2 AND store_id=3 AND evidence->>'basis'='completed_pilot_and_current_daftra_readback')
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review WHERE local_method='بطاقة' AND remote_method='manual_payment_20' AND treasury_id=2 AND evidence->>'basis'='completed_pilot_and_current_daftra_readback')
 THEN RAISE EXCEPTION 'P0913_ROUTE_CONFLICT'; END IF;
END
$review$;
COMMIT;