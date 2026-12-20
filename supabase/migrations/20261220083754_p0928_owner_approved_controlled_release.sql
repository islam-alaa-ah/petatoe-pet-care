-- Owner acceptance 2026-12-20: six real invoices and regression evidence
-- permit controlled general release; subsequent real transactions validate further cases.
-- No changes to authorization, invoice/receipt evidence, reservation, or stock gates.
DO $release$
DECLARE s public.daftra_integration_settings%ROWTYPE; n integer;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 PERFORM 1 FROM petatoe_p0913.controlled_mode WHERE singleton FOR UPDATE;
 PERFORM 1 FROM petatoe_p0913.expanded_dispatch_activation WHERE singleton FOR UPDATE;
 IF s.requested_mode IS DISTINCT FROM 'manual' OR s.revision IS DISTINCT FROM 6::bigint
 OR NOT petatoe_p0913.controlled_mode_active(s.revision)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled)
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.expanded_dispatch_activation WHERE singleton AND NOT enabled AND settings_revision IS NULL)
 OR NOT petatoe_p0913.controlled_coverage_fresh()
 OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp())
 OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status<>'complete')
 OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger WHERE state IN ('reserved','sent_unknown','remote_verified','hold'))
 OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE state='sent_unknown')
 THEN RAISE EXCEPTION 'P0928_RELEASE_PRECHECK_HOLD'; END IF;
 SELECT count(*) INTO n FROM public.daftra_invoice_issue_requests q JOIN petatoe_p12.finalization_evidence f ON f.issue=q.id JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation AND l.state='complete' AND l.remote_id=f.remote_invoice WHERE q.status='complete' AND petatoe_p0913.build_paid_service_plan(q.id)=l.plan AND f.remote_payment IS NOT NULL AND f.payment_journal IS NOT NULL;
 IF n<>6 THEN RAISE EXCEPTION 'P0928_RELEASE_HISTORY_HOLD';END IF;
 IF (SELECT count(*) FROM public.daftra_p0906_catalog_candidates WHERE kind='item' AND crm_active)<>96 OR (SELECT count(*) FROM public.daftra_p0906_catalog_candidates WHERE kind='item' AND crm_active AND observation->'production_review' @> '{"catalog_verified":true}')<>96 THEN RAISE EXCEPTION 'P0928_RELEASE_CATALOG_HOLD';END IF;
END $release$;
ALTER TABLE petatoe_p0913.expanded_dispatch_activation DROP CONSTRAINT expanded_dispatch_acceptance_hold;
UPDATE petatoe_p0913.expanded_dispatch_activation SET enabled=true,settings_revision=6 WHERE singleton AND NOT enabled AND settings_revision IS NULL;
DO $verify$
BEGIN
 IF NOT petatoe_p0913.expanded_dispatch_active(6) OR petatoe_p0913.expanded_dispatch_active(5) OR petatoe_p0913.expanded_dispatch_active(7)
 OR NOT petatoe_p0913.controlled_mode_active(6)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled)
 OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status<>'complete')
 THEN RAISE EXCEPTION 'P0928_RELEASE_VERIFY_HOLD'; END IF;
END $verify$;
