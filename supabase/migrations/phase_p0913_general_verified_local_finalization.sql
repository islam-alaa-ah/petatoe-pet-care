-- P09.13 general verified local finalization, owner-only until trusted remote verifier is wired.
-- Does not activate live, send an invoice, modify pilot data, or grant new client privileges.
BEGIN;
CREATE TABLE petatoe_p0913.local_finalize_permit(
 tx xid8 PRIMARY KEY,
 issue uuid NOT NULL,
 operation uuid NOT NULL,
 request_id uuid NOT NULL,
 canonical_visit uuid NOT NULL,
 actor uuid NOT NULL,
 customer_id uuid NOT NULL,
 invoice_number text NOT NULL,
 invoice_date date NOT NULL,
 net numeric NOT NULL,
 remote_invoice bigint NOT NULL
);
ALTER TABLE petatoe_p0913.local_finalize_permit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.local_finalize_permit FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.p090607b_protect_queued_request()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE old_row jsonb; new_row jsonb; row_data jsonb; rids uuid[]:=ARRAY[]::uuid[]; rid uuid; selected_mode text; row_visit uuid; row_service uuid; row_report uuid;
BEGIN
 IF TG_TABLE_SCHEMA<>'public' OR TG_TABLE_NAME NOT IN ('installation_requests','installation_request_services','installation_request_collection','installation_execution_visits','installation_execution_visit_services','installation_completion_reports','sales_invoices') THEN RAISE EXCEPTION 'P090607B_GUARD_WRONG_TABLE'; END IF;
 IF TG_OP<>'INSERT' THEN old_row:=to_jsonb(OLD); END IF;
 IF TG_OP<>'DELETE' THEN new_row:=to_jsonb(NEW); END IF;
 FOREACH row_data IN ARRAY ARRAY[old_row,new_row] LOOP
  IF row_data IS NULL THEN CONTINUE; END IF;
  IF TG_TABLE_NAME='installation_requests' THEN rids:=array_append(rids,(row_data->>'id')::uuid);
  ELSIF TG_TABLE_NAME='installation_execution_visit_services' THEN
   row_visit:=(row_data->>'visit_id')::uuid; row_service:=(row_data->>'request_service_id')::uuid;
   SELECT v.installation_request_id INTO rid FROM public.installation_execution_visits v WHERE v.id=row_visit; rids:=array_append(rids,rid);
   SELECT v.installation_request_id INTO rid FROM public.installation_request_services v WHERE v.id=row_service; rids:=array_append(rids,rid);
  ELSE
   rids:=array_append(rids,(row_data->>'installation_request_id')::uuid);
   IF TG_TABLE_NAME='sales_invoices' THEN
    row_visit:=(row_data->>'installation_execution_visit_id')::uuid; row_report:=(row_data->>'completion_report_id')::uuid;
    SELECT v.installation_request_id INTO rid FROM public.installation_execution_visits v WHERE v.id=row_visit; rids:=array_append(rids,rid);
    SELECT v.installation_request_id INTO rid FROM public.installation_completion_reports v WHERE v.id=row_report; rids:=array_append(rids,rid);
   END IF;
  END IF;
 END LOOP;
 SELECT coalesce(array_agg(DISTINCT x ORDER BY x),ARRAY[]::uuid[]) INTO rids FROM unnest(rids) x WHERE x IS NOT NULL;
 IF cardinality(rids)>0 THEN
  SELECT requested_mode INTO STRICT selected_mode FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
  -- Share-lock the stable control row even on ordinary manual writes. Older snapshots fail closed on arm/disarm.
  PERFORM 1 FROM public.p090607c_internal_pilot WHERE singleton FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'P090607C_CONTROL_MISSING' USING ERRCODE='55000'; END IF;
  -- Only the owner-only finalizer can insert a transaction-bound permit.
  -- All other tables, operations and requests keep the original guard.
  IF cardinality(rids)=1 AND EXISTS(
    SELECT 1 FROM petatoe_p0913.local_finalize_permit f
    JOIN public.daftra_invoice_issue_requests q ON q.id=f.issue
    JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation
    WHERE f.tx=pg_current_xact_id() AND f.request_id=rids[1] AND q.request_id=f.request_id
      AND q.status='awaiting_issue' AND l.state='remote_verified'
      AND l.plan->>'issueRequestId'=q.id::text AND l.remote_id=f.remote_invoice
      AND f.actor=auth.uid()
      AND ((TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT'
        AND new_row->>'installation_request_id'=f.request_id::text
        AND new_row->>'installation_execution_visit_id'=f.canonical_visit::text
        AND new_row->>'invoice_number'=f.invoice_number
        AND (new_row->>'invoice_amount')::numeric=f.net
        AND (new_row->>'invoice_date')::date=f.invoice_date
        AND new_row->>'customer_id'=f.customer_id::text
        AND new_row->>'source_type'='installation' AND new_row->>'status'='صادرة'
        AND new_row->>'is_without_invoice'='false')
      OR (TG_TABLE_NAME='installation_request_collection' AND TG_OP='UPDATE'
        AND old_row->>'installation_request_id'=f.request_id::text
        AND nullif(btrim(old_row->>'invoice_number'),'') IS NULL
        AND new_row->>'invoice_number'=f.invoice_number
        AND (old_row-ARRAY['invoice_number','updated_at'])=(new_row-ARRAY['invoice_number','updated_at'])))
  ) THEN
    RETURN NEW;
  END IF;
  -- No direct creation of an issued Daftra-linked installation invoice in live mode.
  -- The eventual verified local completion path requires its own reviewed atomic release;
  -- no arbitrary session flag or client-supplied exception is allowed here.
  IF selected_mode='live' AND TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT' AND (new_row->>'is_without_invoice') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'P090607B_LIVE_DIRECT_INVOICE_LOCKED' USING ERRCODE='55000'; END IF;
  -- Re-read after acquiring the same request lock used by the atomic handoff.
  FOREACH rid IN ARRAY rids LOOP
   IF selected_mode='live' OR EXISTS(SELECT 1 FROM public.p090607c_internal_pilot p WHERE p.singleton AND p.request_id=rid) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=rid AND q.status IN ('awaiting_issue','complete')) THEN
    IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P090607B_ISOLATION_HOLD' USING ERRCODE='55000'; END IF;
    IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||rid::text,0)) THEN RAISE EXCEPTION 'P090607B_REQUEST_BUSY' USING ERRCODE='55P03'; END IF;
    IF TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT' AND (new_row->>'is_without_invoice') IS DISTINCT FROM 'true' AND EXISTS(SELECT 1 FROM public.p090607c_internal_pilot p WHERE p.singleton AND p.request_id=rid AND p.enabled AND p.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P090607C_PILOT_MANUAL_INVOICE_LOCKED' USING ERRCODE='55000'; END IF;
    IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=rid AND q.status IN ('awaiting_issue','complete')) THEN RAISE EXCEPTION 'P090607B_ISSUE_REQUEST_LOCKED' USING ERRCODE='55000'; END IF;
   END IF;
  END LOOP;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $function$
;
-- Complete status is now allowed only with a matching immutable ledger and local evidence.
CREATE FUNCTION petatoe_p0913.guard_issue_completion() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
BEGIN
 IF TG_OP='DELETE' THEN
   IF OLD.status='complete' THEN RAISE EXCEPTION 'P0913_COMPLETE_IMMUTABLE'; END IF;
   RETURN OLD;
 END IF;
 IF TG_OP='UPDATE' AND OLD.status='complete' THEN RAISE EXCEPTION 'P0913_COMPLETE_IMMUTABLE'; END IF;
 IF NEW.status='complete' THEN
  IF TG_OP<>'UPDATE' OR OLD.status<>'awaiting_issue'
  OR (to_jsonb(OLD)-'status') IS DISTINCT FROM (to_jsonb(NEW)-'status')
  OR NOT EXISTS(
   SELECT 1 FROM petatoe_p12.finalization_evidence e
   JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation
   JOIN public.sales_invoices i ON i.id=e.local_invoice
   WHERE e.issue=NEW.id AND e.approved_actor=NEW.actor_id AND e.electronic_status='Valid'
    AND l.state='complete' AND l.kind='invoice' AND l.remote_id=e.remote_invoice
    AND l.plan->>'issueRequestId'=NEW.id::text AND l.actor_id=NEW.actor_id
    AND i.installation_request_id=NEW.request_id AND i.installation_execution_visit_id=ANY(NEW.visit_ids)
    AND i.status='صادرة' AND i.is_without_invoice=false
  ) THEN RAISE EXCEPTION 'P0913_COMPLETION_EVIDENCE_REQUIRED'; END IF;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION petatoe_p0913.guard_issue_completion() FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE public.daftra_invoice_issue_requests DROP CONSTRAINT daftra_invoice_issue_requests_status_check;
ALTER TABLE public.daftra_invoice_issue_requests ADD CONSTRAINT daftra_invoice_issue_requests_status_check CHECK(status IN ('awaiting_issue','complete'));
CREATE TRIGGER p0913_complete_evidence_guard BEFORE INSERT OR UPDATE OR DELETE ON public.daftra_invoice_issue_requests FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.guard_issue_completion();
CREATE FUNCTION petatoe_p0913.finalize_verified_paid_service(
 p_issue uuid,p_actor uuid,p_operation uuid,p_revision bigint,p_fingerprint text,
 p_remote_invoice bigint,p_invoice_number text,p_remote_payment bigint,
 p_invoice_journal bigint,p_payment_journal bigint,p_proof jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE;
 e petatoe_p12.finalization_evidence%ROWTYPE; snap jsonb; ready jsonb; intent jsonb; pay jsonb;
 canon uuid; customer uuid; created jsonb; local_id uuid; old_sub text; old_claims text;
 settings_mode text; a public.sales_invoices%ROWTYPE;
BEGIN
 IF p_issue IS NULL OR p_actor IS NULL OR p_operation IS NULL OR current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_FINALIZE_INPUT'; END IF;
 SELECT requested_mode INTO STRICT settings_mode FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 snap:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF l.kind<>'invoice' OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint
 OR snap->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR snap->>'operationId' IS DISTINCT FROM l.id::text
 OR snap->>'fingerprint' IS DISTINCT FROM l.fingerprint OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text
 OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 OR l.plan->>'requestId' IS DISTINCT FROM q.request_id::text OR l.plan->>'anchorVisitId' IS DISTINCT FROM q.anchor_visit_id::text
 THEN RAISE EXCEPTION 'P0913_FINALIZE_SCOPE'; END IF;
 IF q.status='complete' THEN
  SELECT * INTO STRICT e FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND operation=l.id AND remote_invoice=l.remote_id;
  SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=e.local_invoice AND installation_request_id=q.request_id;
  IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM p_remote_invoice OR a.invoice_number IS DISTINCT FROM p_invoice_number
    OR e.remote_payment IS DISTINCT FROM p_remote_payment OR e.invoice_journal IS DISTINCT FROM p_invoice_journal OR e.payment_journal IS DISTINCT FROM p_payment_journal
    OR NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=a.invoice_number)
  THEN RAISE EXCEPTION 'P0913_COMPLETE_CONFLICT'; END IF;
  RETURN jsonb_build_object('state','complete','localInvoiceId',e.local_invoice,'remoteId',e.remote_invoice,'replay',true,'dispatchAllowed',false);
 END IF;
 IF q.status<>'awaiting_issue' OR l.state<>'remote_verified' OR l.revision IS DISTINCT FROM p_revision OR l.remote_id IS DISTINCT FROM p_remote_invoice
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LEDGER_HOLD'; END IF;
 -- The only caller is an owner-only future trusted adapter. This proof contract is NOT remote proof by itself.
 IF p_remote_invoice IS NULL OR p_remote_invoice<=0 OR p_remote_payment IS NULL OR p_remote_payment<=0
 OR p_invoice_journal IS NULL OR p_invoice_journal<=0 OR p_payment_journal IS NULL OR p_payment_journal<=0 OR p_invoice_journal=p_payment_journal
 OR p_invoice_number IS NULL OR p_invoice_number !~ '^[A-Za-z0-9/_-]{1,64}$'
 OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,
 'remoteInvoice',p_remote_invoice,'invoiceNumber',p_invoice_number,'remotePayment',p_remote_payment,'invoiceJournal',p_invoice_journal,'paymentJournal',p_payment_journal,
 'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'stockNotRequired',true,'electronicStatus','Valid','linkedDocumentsVerified',true)) IS NOT TRUE
 THEN RAISE EXCEPTION 'P0913_FINALIZE_PROOF_HOLD'; END IF;
 intent:=l.plan->'intent'; pay:=l.plan->'paymentEvents'->0;
 IF l.plan->>'environment' IS DISTINCT FROM 'production' OR l.plan->>'schemaVersion' IS DISTINCT FROM '1'
 OR intent->>'branchId' IS DISTINCT FROM '1' OR jsonb_typeof(intent->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(intent->'lines') NOT BETWEEN 1 AND 100
 OR jsonb_typeof(l.plan->'paymentEvents') IS DISTINCT FROM 'array' OR jsonb_array_length(l.plan->'paymentEvents')<>1
 OR intent->>'headerDiscount' IS NOT NULL OR pay->>'method' IS DISTINCT FROM 'manual_payment_20' OR pay->>'treasuryId' IS DISTINCT FROM '2'
 OR (pay->>'amount')::numeric IS DISTINCT FROM (intent->>'gross')::numeric OR (intent->>'net')::numeric IS DISTINCT FROM (q.snapshot->>'net')::numeric
 OR (intent->>'gross')::numeric IS DISTINCT FROM (q.snapshot->>'gross')::numeric OR (intent->>'executionDate')::date IS DISTINCT FROM (q.snapshot->>'executionDate')::date
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(intent->'lines') x WHERE NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.branch_id=1 AND d.daftra_id=(x->>'productId')::bigint AND d.crm_active AND d.observation->'production_review' @> '{"track_stock":false,"catalog_verified":true,"unit_conversion_verified":true,"financial_posting_verified":true}'))
 THEN RAISE EXCEPTION 'P0913_FINALIZE_CONTRACT_HOLD'; END IF;
 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id OR (invoice_number=p_invoice_number AND status IS DISTINCT FROM 'ملغاة'))
 OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL)
 OR (SELECT count(*) FROM public.installation_request_collection WHERE installation_request_id=q.request_id)<>1
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LOCAL_HOLD'; END IF;
 SELECT v.id INTO STRICT canon FROM public.installation_execution_visits v WHERE v.id=ANY(q.visit_ids) ORDER BY v.visit_no,v.id::text LIMIT 1;
 SELECT customer_id INTO STRICT customer FROM public.installation_requests WHERE id=q.request_id;
 IF customer IS DISTINCT FROM (q.snapshot->>'customerId')::uuid THEN RAISE EXCEPTION 'P0913_CUSTOMER_SCOPE'; END IF;
 INSERT INTO petatoe_p0913.local_finalize_permit VALUES(pg_current_xact_id(),q.id,l.id,q.request_id,canon,p_actor,customer,p_invoice_number,(intent->>'executionDate')::date,(intent->>'net')::numeric,p_remote_invoice);
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 created:=public.create_sales_invoice_from_installation_visit_safe_v1(q.request_id,q.anchor_visit_id,p_invoice_number,(intent->>'executionDate')::date,false,'daftra-finalize:'||l.id::text);
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 local_id:=(created->>'id')::uuid;
 SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=local_id AND installation_request_id=q.request_id AND installation_execution_visit_id=canon AND invoice_number=p_invoice_number AND invoice_amount=(intent->>'net')::numeric AND invoice_date=(intent->>'executionDate')::date AND status='صادرة' AND NOT is_without_invoice;
 IF NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=p_invoice_number) THEN RAISE EXCEPTION 'P0913_FINALIZE_COLLECTION_HOLD'; END IF;
 INSERT INTO petatoe_p12.finalization_evidence(issue,operation,local_invoice,remote_invoice,remote_payment,invoice_journal,payment_journal,electronic_status,approved_actor,executed_by)
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',p_actor,'p0913_owner_verified_paid_service');
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'complete');
 UPDATE public.daftra_invoice_issue_requests SET status='complete' WHERE id=q.id AND status='awaiting_issue';
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_FINALIZE_QUEUE_HOLD'; END IF;
 DELETE FROM petatoe_p0913.local_finalize_permit WHERE tx=pg_current_xact_id();
 RETURN jsonb_build_object('state','complete','localInvoiceId',local_id,'remoteId',p_remote_invoice,'replay',false,'dispatchAllowed',false);
END $$;
REVOKE ALL ON FUNCTION petatoe_p0913.finalize_verified_paid_service(uuid,uuid,uuid,bigint,text,bigint,text,bigint,bigint,bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
COMMIT;