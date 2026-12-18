-- P09.15 trusted atomic remote-to-local commit. No browser financial write grants.
BEGIN;
CREATE FUNCTION public.daftra_p0915_commit_verified(p_actor uuid,p_issue uuid,p_settings_revision bigint,p_operation uuid,p_fingerprint text,p_ledger_revision bigint,p_proof jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; out_json jsonb; proof jsonb; inv bigint; pay bigint; ij bigint; pj bigint; num text;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_settings_revision THEN RAISE EXCEPTION 'P0915_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0915_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 e:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e->>'operationId' IS DISTINCT FROM l.id::text OR e->>'fingerprint' IS DISTINCT FROM p_fingerprint OR l.actor_id IS DISTINCT FROM p_actor OR l.revision IS DISTINCT FROM p_ledger_revision OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0915_SCOPE'; END IF;
 -- Completed documents are read-only; no proof flags needed to read an existing verified link.
 IF l.state='complete' AND q.status='complete' THEN
  IF p_proof IS NOT NULL THEN RAISE EXCEPTION 'P0915_REPLAY_INPUT'; END IF;
  SELECT jsonb_build_object('state','complete','operationId',l.id,'revision',l.revision,'remoteId',f.remote_invoice,'localInvoiceId',f.local_invoice,'localLinkVerified',true,'replay',true,'dispatchAllowed',false)
  INTO STRICT out_json FROM petatoe_p12.finalization_evidence f JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice
  WHERE f.issue=q.id AND f.operation=l.id AND f.remote_invoice=l.remote_id AND f.electronic_status='Valid'
   AND EXISTS(SELECT 1 FROM public.installation_request_collection c WHERE c.installation_request_id=q.request_id AND c.invoice_number=i.invoice_number);
  RETURN out_json;
 END IF;
 IF q.status<>'awaiting_issue' OR l.state NOT IN ('sent_unknown','hold','remote_verified') OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL) THEN RAISE EXCEPTION 'P0915_UNCLAIMED'; END IF;
 -- Service-role adapter is the trust boundary; browser cannot submit proof.
 IF jsonb_typeof(p_proof) IS DISTINCT FROM 'object' OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'stockNotRequired',true,'electronicStatus','Valid','linkedDocumentsVerified',true,'accountMappingVerified',true,'taxDetailMatch',true)) IS NOT TRUE THEN RAISE EXCEPTION 'P0915_PROOF_HOLD'; END IF;
 IF NOT (SELECT bool_and(jsonb_typeof(p_proof->k)='number' AND (p_proof->>k) ~ '^[1-9][0-9]{0,14}$') FROM unnest(ARRAY['remoteInvoice','remotePayment','invoiceJournal','paymentJournal']) k) THEN RAISE EXCEPTION 'P0915_PROOF_IDS'; END IF;
 inv:=(p_proof->>'remoteInvoice')::bigint;pay:=(p_proof->>'remotePayment')::bigint;ij:=(p_proof->>'invoiceJournal')::bigint;pj:=(p_proof->>'paymentJournal')::bigint;num:=p_proof->>'invoiceNumber';
 IF inv IS NULL OR pay IS NULL OR ij IS NULL OR pj IS NULL OR ij=pj OR num IS NULL OR num !~ '^[A-Za-z0-9/_-]{1,64}$' THEN RAISE EXCEPTION 'P0915_PROOF_IDS'; END IF;
 -- Serializes competing remote document link claims across different requests.
 PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
 IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.operation<>l.id AND (f.remote_invoice=inv OR f.remote_payment=pay OR f.invoice_journal IN (ij,pj) OR f.payment_journal IN (ij,pj))) THEN RAISE EXCEPTION 'P0915_REMOTE_DOCUMENT_ALREADY_LINKED'; END IF;
 IF l.state='remote_verified' THEN
  IF l.remote_id IS DISTINCT FROM inv THEN RAISE EXCEPTION 'P0915_REMOTE_CONFLICT'; END IF;
 ELSE
  PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'verify',inv);
  SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 END IF;
 proof:=p_proof||jsonb_build_object('ledgerRevision',l.revision);
 out_json:=petatoe_p0913.finalize_verified_paid_service(q.id,p_actor,l.id,l.revision,l.fingerprint,inv,num,pay,ij,pj,proof);
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation;
 IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM inv OR out_json->>'state' IS DISTINCT FROM 'complete' THEN RAISE EXCEPTION 'P0915_LOCAL_COMMIT_HOLD'; END IF;
 RETURN out_json||jsonb_build_object('operationId',l.id,'revision',l.revision,'localLinkVerified',true);
END $$;
REVOKE ALL ON FUNCTION public.daftra_p0915_commit_verified(uuid,uuid,bigint,uuid,text,bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0915_commit_verified(uuid,uuid,bigint,uuid,text,bigint,jsonb) TO service_role;
COMMIT;