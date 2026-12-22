-- Database-only regression. Proof fields here are fixtures and must never be committed.
BEGIN;
DO $probe$
DECLARE
  q public.daftra_invoice_issue_requests%ROWTYPE;
  l public.daftra_p0906_operation_ledger%ROWTYPE;
  proof jsonb;
  result jsonb;
  actor uuid;
  settings_revision bigint;
BEGIN
  SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id='5bfba3b6-bb8a-43f3-9c96-ee9e090c0a27';
  SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id='37da2270-164f-46a9-bfdf-75784baf265c';
  SELECT c.actor_id INTO STRICT actor FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.consumed_at IS NOT NULL;
  SELECT s.revision INTO STRICT settings_revision FROM public.daftra_integration_settings s WHERE singleton;
  IF q.status <> 'awaiting_issue' OR l.state <> 'sent_unknown' OR l.revision <> 1 OR l.remote_id IS NOT NULL
      OR NOT (l.plan->'paymentEvents' @> '[{"amount":"202.00"}]'::jsonb)
      OR jsonb_array_length(l.plan->'paymentEvents') <> 1
      OR EXISTS (SELECT 1 FROM public.sales_invoices i WHERE i.installation_request_id=q.request_id OR i.invoice_number='101849')
      OR EXISTS (SELECT 1 FROM petatoe_p12.finalization_evidence e WHERE e.operation=l.id OR e.remote_invoice=1862) THEN
    RAISE EXCEPTION 'P0933_FINALIZE_PROBE_BASELINE';
  END IF;
  proof := jsonb_build_object(
    'operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,
    'remoteInvoice',1862,'invoiceNumber','101849','invoiceJournal',4483,
    'payments',jsonb_build_array((l.plan->'paymentEvents'->0)||jsonb_build_object('remotePayment',1858,'paymentJournal',4484)),
    'collected','202.00','outstanding','0.00','remoteReadComplete',true,'contentMatch',true,
    'paymentEvidenceVerified',true,'financialPostingVerified',true,'stockNotRequired',true,
    'inventoryClassificationVerified',true,'electronicStatus','Valid','issueDateVerified',true,
    'issueDate','2026-12-22','invoiceDate','2026-12-22','linkedDocumentsVerified',true,
    'accountMappingVerified',true,'taxDetailMatch',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
  BEGIN
    result := public.daftra_p0915_commit_verified(actor,q.id,settings_revision,l.id,l.fingerprint,l.revision,proof);
    IF (result @> '{"state":"complete","remoteId":1862,"localLinkVerified":true}'::jsonb) IS NOT TRUE
        OR NOT EXISTS (SELECT 1 FROM public.sales_invoices i WHERE i.id=(result->>'localInvoiceId')::uuid AND i.installation_request_id=q.request_id AND i.invoice_number='101849')
        OR NOT EXISTS (SELECT 1 FROM petatoe_p0913.collection_payment_evidence e WHERE e.issue=q.id AND e.remote_payment=1858 AND e.payment_journal=4484) THEN
      RAISE EXCEPTION 'P0933_FINALIZE_PROBE_UNEXPECTED_RESULT';
    END IF;
    SELECT e.revision INTO STRICT l.revision FROM public.daftra_p0906_operation_ledger e WHERE e.id=l.id;
    result := public.daftra_p0915_commit_verified(actor,q.id,settings_revision,l.id,l.fingerprint,l.revision,NULL);
    IF (result @> '{"state":"complete","remoteId":1862,"localLinkVerified":true,"replay":true}'::jsonb) IS NOT TRUE THEN
      RAISE EXCEPTION 'P0933_FINALIZE_PROBE_REPLAY';
    END IF;
    RAISE SQLSTATE 'PT093' USING MESSAGE='P0933_FINALIZE_PROBE_ROLLBACK';
  EXCEPTION WHEN SQLSTATE 'PT093' THEN
    IF SQLERRM <> 'P0933_FINALIZE_PROBE_ROLLBACK' THEN RAISE; END IF;
  END;
  IF NOT EXISTS (SELECT 1 FROM public.daftra_p0906_operation_ledger e WHERE e.id=l.id AND e.state='sent_unknown' AND e.revision=1 AND e.remote_id IS NULL)
      OR NOT EXISTS (SELECT 1 FROM public.daftra_invoice_issue_requests i WHERE i.id=q.id AND i.status='awaiting_issue')
      OR EXISTS (SELECT 1 FROM public.sales_invoices i WHERE i.installation_request_id=q.request_id OR i.invoice_number='101849')
      OR EXISTS (SELECT 1 FROM petatoe_p12.finalization_evidence e WHERE e.operation=l.id OR e.remote_invoice=1862)
      OR EXISTS (SELECT 1 FROM petatoe_p0913.collection_payment_evidence e WHERE e.issue=q.id OR e.remote_payment=1858) THEN
    RAISE EXCEPTION 'P0933_FINALIZE_PROBE_LEAKAGE';
  END IF;
END $probe$;

DO $legacy$
DECLARE
  q public.daftra_invoice_issue_requests%ROWTYPE;
  l public.daftra_p0906_operation_ledger%ROWTYPE;
  e petatoe_p12.finalization_evidence%ROWTYPE;
  number text;
  result jsonb;
BEGIN
  SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id='80a82b76-9f25-4795-967d-2704b27df0bd';
  SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id='63f1da00-ecaf-4511-83d1-d87c5ebfcfd9';
  SELECT * INTO STRICT e FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND operation=l.id;
  SELECT i.invoice_number INTO STRICT number FROM public.sales_invoices i WHERE i.id=e.local_invoice;
  result := petatoe_p0913.finalize_verified_paid_service(
    q.id,q.actor_id,l.id,l.revision,l.fingerprint,e.remote_invoice,number,e.remote_payment,e.invoice_journal,e.payment_journal,NULL);
  IF (result @> jsonb_build_object('state','complete','remoteId',e.remote_invoice,'localInvoiceId',e.local_invoice,'replay',true,'dispatchAllowed',false)) IS NOT TRUE THEN
    RAISE EXCEPTION 'P0933_PAID_SERVICE_REPLAY_FAILED';
  END IF;
END $legacy$;

SELECT 'P0933_FINALIZE_ROLLBACK_PASS' AS result;
ROLLBACK;
