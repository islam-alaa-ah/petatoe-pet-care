-- P09.19D: inventory evidence contract and immutable unit observations.
-- Existing v1 non-stock contract stays in force; v2 inventory finalization is NOT authorized here.
BEGIN;
CREATE TABLE petatoe_p0913.unit_catalog_observation(
 product_id bigint PRIMARY KEY CHECK(product_id>0),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 observation text NOT NULL CHECK(observation IN ('no_factor_returned','template_base_unit_observed')),
 unit_template_id bigint,
 default_retail_factor_id bigint,
 unit_factors jsonb,
 crm_unit_approved boolean NOT NULL DEFAULT false CHECK(NOT crm_unit_approved),
 CHECK((observation='no_factor_returned' AND unit_template_id IS NULL AND default_retail_factor_id IS NULL AND unit_factors IS NULL) OR (observation='template_base_unit_observed' AND unit_template_id=1 AND default_retail_factor_id=0 AND jsonb_typeof(unit_factors)='array'))
);
ALTER TABLE petatoe_p0913.unit_catalog_observation ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.unit_catalog_observation FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO petatoe_p0913.unit_catalog_observation(product_id,observation,unit_template_id,default_retail_factor_id,unit_factors)
SELECT i,CASE WHEN i IN(189,270,275) THEN 'template_base_unit_observed' ELSE 'no_factor_returned' END,
 CASE WHEN i IN(189,270,275) THEN 1 END,CASE WHEN i IN(189,270,275) THEN 0 END,
 CASE WHEN i IN(189,270,275) THEN '[{"id":0,"factor":1,"name":"عبوه"},{"id":1,"factor":12,"name":"شده"},{"id":2,"factor":144,"name":"كرتونة"}]'::jsonb END
FROM generate_series(181,277) i WHERE i<>274;
DO $verify$ BEGIN
 IF (SELECT count(*) FROM petatoe_p0913.unit_catalog_observation)<>96 OR EXISTS(SELECT 1 FROM petatoe_p0913.unit_catalog_observation u WHERE NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_active AND d.branch_id=1 AND d.daftra_id=u.product_id)) THEN RAISE EXCEPTION 'P0919D_UNIT_MAP_CHANGED'; END IF;
END $verify$;
CREATE TABLE petatoe_p0913.inventory_finalization_evidence(
 issue uuid PRIMARY KEY REFERENCES petatoe_p12.finalization_evidence(issue),
 operation uuid UNIQUE NOT NULL REFERENCES public.daftra_p0906_operation_ledger(id),
 remote_invoice bigint UNIQUE NOT NULL CHECK(remote_invoice>0),
 requisition bigint UNIQUE NOT NULL CHECK(requisition>0),
 stock_journal bigint UNIQUE NOT NULL CHECK(stock_journal>0),
 store_id bigint NOT NULL CHECK(store_id>0),
 stock_cost numeric NOT NULL CHECK(stock_cost>0),
 proof jsonb NOT NULL CHECK(jsonb_typeof(proof)='object'),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE petatoe_p0913.inventory_finalization_movements(
 movement_id bigint PRIMARY KEY CHECK(movement_id>0),
 issue uuid NOT NULL REFERENCES petatoe_p0913.inventory_finalization_evidence(issue)
);
ALTER TABLE petatoe_p0913.inventory_finalization_evidence ENABLE ROW LEVEL SECURITY;
ALTER TABLE petatoe_p0913.inventory_finalization_movements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.inventory_finalization_evidence,petatoe_p0913.inventory_finalization_movements FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.inventory_proof_matches(p_plan jsonb,p_proof jsonb)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $$
DECLARE li jsonb; stock_lines jsonb; ev jsonb; ids jsonb; expected jsonb;
BEGIN
 li:=p_plan#>'{intent,lines}';
 IF jsonb_typeof(li) IS DISTINCT FROM 'array' OR jsonb_array_length(li) NOT BETWEEN 1 AND 100 OR p_plan#>>'{intent,branchId}' IS DISTINCT FROM '1' OR jsonb_typeof(p_proof) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
 -- Existing v1 is deliberately non-stock only. Check current authoritative mapping instead of trusting a proof flag alone.
 IF p_plan->>'schemaVersion'='1' THEN
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(li) x WHERE NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id::text=x->>'productId' AND d.observation->'production_review' @> '{"track_stock":false,"catalog_verified":true}'::jsonb) OR x->'stock'='true'::jsonb) THEN RETURN false; END IF;
  RETURN coalesce(p_proof->'stockNotRequired'='true'::jsonb AND NOT(p_proof ? 'inventoryEvidence'),false);
 END IF;
 IF p_plan->>'schemaVersion' IS DISTINCT FROM '2' OR EXISTS(SELECT 1 FROM jsonb_array_elements(li) x WHERE jsonb_typeof(x->'stock') IS DISTINCT FROM 'boolean' OR coalesce(x->>'productId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(x->>'quantity','') !~ '^[1-9][0-9]{0,5}$' OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id::text=x->>'productId' AND d.observation->'production_review' @> jsonb_build_object('catalog_verified',true,'track_stock',x->'stock'))) THEN RETURN false; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('productId',product_id,'quantity',qty) ORDER BY product_id),'[]'::jsonb) INTO expected FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(li) x WHERE x->'stock'='true'::jsonb GROUP BY 1) d;
 IF jsonb_array_length(expected)=0 THEN RETURN coalesce(p_proof->'stockNotRequired'='true'::jsonb AND NOT(p_proof ? 'inventoryEvidence'),false); END IF;
 ev:=p_proof->'inventoryEvidence';ids:=ev->'movementIds';stock_lines:=ev->'stockLines';
 IF p_proof->'stockNotRequired' IS DISTINCT FROM 'false'::jsonb OR p_proof->'inventoryPostingVerified' IS DISTINCT FROM 'true'::jsonb OR jsonb_typeof(ev) IS DISTINCT FROM 'object' OR ev->'independentCoverageVerified' IS DISTINCT FROM 'true'::jsonb OR ev->>'branchId' IS DISTINCT FROM '1' OR ev->>'storeId' IS DISTINCT FROM p_plan#>>'{intent,storeId}' OR ev->>'remoteInvoice' IS DISTINCT FROM p_proof->>'remoteInvoice' OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockJournalId','') !~ '^[1-9][0-9]{0,14}$' OR ev->>'stockJournalId' IN (p_proof->>'invoiceJournal',p_proof->>'paymentJournal') OR coalesce(ev->>'stockCost','') !~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' OR (ev->>'stockCost')::numeric<=0 OR stock_lines IS DISTINCT FROM expected OR jsonb_typeof(ids) IS DISTINCT FROM 'array' OR jsonb_array_length(ids) NOT BETWEEN jsonb_array_length(expected) AND 100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ids) x WHERE jsonb_typeof(x) IS DISTINCT FROM 'string' OR (x#>>'{}') !~ '^[1-9][0-9]{0,14}$') OR (SELECT count(DISTINCT x) FROM jsonb_array_elements(ids) x)<>jsonb_array_length(ids) THEN RETURN false; END IF;
 RETURN true;
EXCEPTION WHEN OTHERS THEN RETURN false;
END $$;
REVOKE ALL ON FUNCTION petatoe_p0913.inventory_proof_matches(jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.record_inventory_finalization(p_issue uuid,p_operation uuid,p_plan jsonb,p_proof jsonb)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
DECLARE e jsonb:=p_proof->'inventoryEvidence';
BEGIN
 IF NOT petatoe_p0913.inventory_proof_matches(p_plan,p_proof) OR p_proof->'stockNotRequired' IS DISTINCT FROM 'false'::jsonb OR NOT EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation WHERE f.issue=p_issue AND f.operation=p_operation AND l.plan=p_plan AND f.remote_invoice=(p_proof->>'remoteInvoice')::bigint AND l.state='remote_verified') THEN RAISE EXCEPTION 'P0919D_RECORD_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.invoice_journal=(e->>'stockJournalId')::bigint OR f.payment_journal=(e->>'stockJournalId')::bigint) THEN RAISE EXCEPTION 'P0919D_JOURNAL_COLLISION'; END IF;
 INSERT INTO petatoe_p0913.inventory_finalization_evidence(issue,operation,remote_invoice,requisition,stock_journal,store_id,stock_cost,proof)
 VALUES(p_issue,p_operation,(e->>'remoteInvoice')::bigint,(e->>'requisitionId')::bigint,(e->>'stockJournalId')::bigint,(e->>'storeId')::bigint,(e->>'stockCost')::numeric,e);
 INSERT INTO petatoe_p0913.inventory_finalization_movements(movement_id,issue) SELECT (x#>>'{}')::bigint,p_issue FROM jsonb_array_elements(e->'movementIds') x;
END $$;
REVOKE ALL ON FUNCTION petatoe_p0913.record_inventory_finalization(uuid,uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.finalize_verified_paid_service(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
 'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true)) IS NOT TRUE
 THEN RAISE EXCEPTION 'P0913_FINALIZE_PROOF_HOLD'; END IF;
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) THEN RAISE EXCEPTION 'P0919D_INVENTORY_PROOF_HOLD'; END IF;
 intent:=l.plan->'intent'; pay:=l.plan->'paymentEvents'->0;
 IF l.plan->>'environment' IS DISTINCT FROM 'production' OR l.plan->>'schemaVersion' IS DISTINCT FROM '1'
 OR intent->>'branchId' IS DISTINCT FROM '1' OR jsonb_typeof(intent->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(intent->'lines') NOT BETWEEN 1 AND 100
 OR jsonb_typeof(l.plan->'paymentEvents') IS DISTINCT FROM 'array' OR jsonb_array_length(l.plan->'paymentEvents')<>1
 OR intent->>'headerDiscount' IS NOT NULL OR pay->>'method' IS DISTINCT FROM 'manual_payment_20' OR pay->>'treasuryId' IS DISTINCT FROM '2'
 OR (pay->>'amount')::numeric IS DISTINCT FROM (intent->>'gross')::numeric OR (intent->>'net')::numeric IS DISTINCT FROM (q.snapshot->>'net')::numeric
 OR (intent->>'gross')::numeric IS DISTINCT FROM (q.snapshot->>'gross')::numeric OR (intent->>'executionDate')::date IS DISTINCT FROM (q.snapshot->>'executionDate')::date
 OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan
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
 IF p_proof->'stockNotRequired'='false'::jsonb THEN
  PERFORM petatoe_p0913.record_inventory_finalization(q.id,l.id,l.plan,p_proof);
 END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'complete');
 UPDATE public.daftra_invoice_issue_requests SET status='complete' WHERE id=q.id AND status='awaiting_issue';
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_FINALIZE_QUEUE_HOLD'; END IF;
 DELETE FROM petatoe_p0913.local_finalize_permit WHERE tx=pg_current_xact_id();
 RETURN jsonb_build_object('state','complete','localInvoiceId',local_id,'remoteId',p_remote_invoice,'replay',false,'dispatchAllowed',false);
END $function$
;
CREATE OR REPLACE FUNCTION public.daftra_p0915_commit_verified(p_actor uuid, p_issue uuid, p_settings_revision bigint, p_operation uuid, p_fingerprint text, p_ledger_revision bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 IF jsonb_typeof(p_proof) IS DISTINCT FROM 'object' OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true,'accountMappingVerified',true,'taxDetailMatch',true)) IS NOT TRUE THEN RAISE EXCEPTION 'P0915_PROOF_HOLD'; END IF;
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) THEN RAISE EXCEPTION 'P0919D_INVENTORY_PROOF_HOLD'; END IF;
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
END $function$
;
COMMIT;