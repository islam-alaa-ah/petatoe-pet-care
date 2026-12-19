-- P09.27C: separate invoice finalization from deferred warehouse dispatch.
-- Apply with the expanded release disabled. No business records are modified.
DO $p0927_guard$ BEGIN
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger WHERE state IN ('reserved','sent_unknown','hold','remote_verified')) OR EXISTS(SELECT 1 FROM petatoe_p0913.expanded_dispatch_activation WHERE enabled) THEN RAISE EXCEPTION 'P0927_ACTIVE_ISSUE_OR_RELEASE'; END IF;
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='petatoe_p0913.finalize_verified_paid_service(uuid,uuid,uuid,bigint,text,bigint,text,bigint,bigint,bigint,jsonb)'::regprocedure) IS DISTINCT FROM 'd0e08b523bba130a8db4493672c5ecfc' THEN RAISE EXCEPTION 'P0927_BASELINE_finalize_verified_paid_service'; END IF;
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='petatoe_p0913.inventory_proof_matches(jsonb,jsonb)'::regprocedure) IS DISTINCT FROM '814f2f4af12b850d1c4fb766fc1295cf' THEN RAISE EXCEPTION 'P0927_BASELINE_inventory_proof_matches'; END IF;
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='petatoe_p0913.record_inventory_finalization(uuid,uuid,jsonb,jsonb)'::regprocedure) IS DISTINCT FROM '4712537fe44b5eeca147d4798e0111e7' THEN RAISE EXCEPTION 'P0927_BASELINE_record_inventory_finalization'; END IF;
END $p0927_guard$;
CREATE TABLE petatoe_p0913.inventory_dispatch_pending (
 issue uuid PRIMARY KEY REFERENCES petatoe_p12.finalization_evidence(issue),
 operation uuid NOT NULL UNIQUE REFERENCES public.daftra_p0906_operation_ledger(id),
 remote_invoice bigint NOT NULL UNIQUE CHECK(remote_invoice>0),
 store_id bigint NOT NULL CHECK(store_id IN (2,3)),
 observed_delivery_status text CHECK(observed_delivery_status IN ('1','2','3','4','5')),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE petatoe_p0913.inventory_dispatch_pending ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE petatoe_p0913.inventory_dispatch_pending FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.inventory_proof_matches(p_plan jsonb, p_proof jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE li jsonb; stock_lines jsonb; ev jsonb; ids jsonb; expected jsonb;
BEGIN
 li:=p_plan#>'{intent,lines}';
 IF jsonb_typeof(li) IS DISTINCT FROM 'array' OR jsonb_array_length(li) NOT BETWEEN 1 AND 100 OR p_plan#>>'{intent,branchId}' IS DISTINCT FROM '1' OR jsonb_typeof(p_proof) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
 IF p_proof->'inventoryDispatchPending'='true'::jsonb AND p_plan->>'schemaVersion' IS DISTINCT FROM '2' THEN RETURN false; END IF;
 -- Existing v1 is deliberately non-stock only. Check current authoritative mapping instead of trusting a proof flag alone.
 IF p_plan->>'schemaVersion'='3' THEN
  RETURN coalesce(jsonb_array_length(li)=1 AND li->0->'stock'='false'::jsonb AND li->0->>'expectedType'='2' AND p_proof->'fixedDiscountVerified'='true'::jsonb AND p_proof->'stockNotRequired'='true'::jsonb AND NOT(p_proof ? 'inventoryEvidence') AND EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id::text=li->0->>'productId' AND d.observation->'production_review' @> '{"track_stock":false,"catalog_verified":true,"type":2}'::jsonb),false);
 END IF;
 IF p_plan->>'schemaVersion'='1' THEN
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(li) x WHERE NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id::text=x->>'productId' AND d.observation->'production_review' @> '{"track_stock":false,"catalog_verified":true}'::jsonb) OR x->'stock'='true'::jsonb) THEN RETURN false; END IF;
  RETURN coalesce(p_proof->'stockNotRequired'='true'::jsonb AND NOT(p_proof ? 'inventoryEvidence'),false);
 END IF;
 IF p_plan->>'schemaVersion' IS DISTINCT FROM '2' OR EXISTS(SELECT 1 FROM jsonb_array_elements(li) x WHERE jsonb_typeof(x->'stock') IS DISTINCT FROM 'boolean' OR coalesce(x->>'productId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(x->>'quantity','') !~ '^[1-9][0-9]{0,5}$' OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id::text=x->>'productId' AND d.observation->'production_review' @> jsonb_build_object('catalog_verified',true,'track_stock',x->'stock'))) THEN RETURN false; END IF;
 -- Invoice and stock dispatch are separate contracts. This marker NEVER proves stock posting.
 IF p_proof->'inventoryDispatchPending'='true'::jsonb THEN
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(li) x WHERE x->'stock'='true'::jsonb)
   OR EXISTS(SELECT 1 FROM jsonb_array_elements(li) x WHERE x->'stock'='true'::jsonb AND x->>'expectedType' IS DISTINCT FROM '1')
   OR coalesce(p_plan#>>'{intent,storeId}','') NOT IN ('2','3')
   OR petatoe_p0913.expanded_route_store((p_plan#>>'{intent,sourceId}')::bigint,p_plan#>>'{intent,routeName}')::text IS DISTINCT FROM p_plan#>>'{intent,storeId}'
   OR p_proof->'stockNotRequired' IS DISTINCT FROM 'false'::jsonb OR p_proof->'inventoryPostingVerified' IS DISTINCT FROM 'false'::jsonb
   OR p_proof ? 'inventoryEvidence' OR p_proof ? 'expandedCoverageVerified' OR p_proof ? 'expandedCoverageSha256'
   OR p_proof->>'inventoryStoreId' IS DISTINCT FROM p_plan#>>'{intent,storeId}'
   OR NOT(p_proof ? 'remoteDeliveryStatus') OR (p_proof->'remoteDeliveryStatus' IS DISTINCT FROM 'null'::jsonb AND (jsonb_typeof(p_proof->'remoteDeliveryStatus') IS DISTINCT FROM 'string' OR coalesce(p_proof->>'remoteDeliveryStatus','') NOT IN ('1','2','3','4','5')))
   OR coalesce(p_proof->>'remoteInvoice','') !~ '^[1-9][0-9]{0,14}$'
  THEN RETURN false; END IF;
  RETURN true;
 END IF;
 IF p_proof->'expandedCoverageVerified' IS DISTINCT FROM 'true'::jsonb OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.expanded_stock_admin_baseline b WHERE b.settings_revision=(SELECT revision FROM public.daftra_integration_settings WHERE singleton) AND b.evidence_sha256=p_proof->>'expandedCoverageSha256' AND b.observed_at<=statement_timestamp() AND b.expires_at>statement_timestamp()) THEN RETURN false; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('productId',product_id,'quantity',qty) ORDER BY product_id),'[]'::jsonb) INTO expected FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(li) x WHERE x->'stock'='true'::jsonb GROUP BY 1) d;
 IF jsonb_array_length(expected)=0 THEN RETURN coalesce(p_proof->'stockNotRequired'='true'::jsonb AND NOT(p_proof ? 'inventoryEvidence'),false); END IF;
 ev:=p_proof->'inventoryEvidence';ids:=ev->'movementIds';stock_lines:=ev->'stockLines';
 IF p_proof->'stockNotRequired' IS DISTINCT FROM 'false'::jsonb OR p_proof->'inventoryPostingVerified' IS DISTINCT FROM 'true'::jsonb OR jsonb_typeof(ev) IS DISTINCT FROM 'object' OR ev->'independentCoverageVerified' IS DISTINCT FROM 'true'::jsonb OR ev->>'branchId' IS DISTINCT FROM '1' OR ev->>'storeId' IS DISTINCT FROM p_plan#>>'{intent,storeId}' OR ev->>'remoteInvoice' IS DISTINCT FROM p_proof->>'remoteInvoice' OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockJournalId','') !~ '^[1-9][0-9]{0,14}$' OR ev->>'stockJournalId' IN (p_proof->>'invoiceJournal',p_proof->>'paymentJournal') OR coalesce(ev->>'stockCost','') !~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' OR (ev->>'stockCost')::numeric<=0 OR stock_lines IS DISTINCT FROM expected OR jsonb_typeof(ids) IS DISTINCT FROM 'array' OR jsonb_array_length(ids) NOT BETWEEN jsonb_array_length(expected) AND 100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ids) x WHERE jsonb_typeof(x) IS DISTINCT FROM 'string' OR (x#>>'{}') !~ '^[1-9][0-9]{0,14}$') OR (SELECT count(DISTINCT x) FROM jsonb_array_elements(ids) x)<>jsonb_array_length(ids) THEN RETURN false; END IF;
 RETURN true;
EXCEPTION WHEN OTHERS THEN RETURN false;
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.record_inventory_finalization(p_issue uuid, p_operation uuid, p_plan jsonb, p_proof jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE e jsonb:=p_proof->'inventoryEvidence';
BEGIN
 IF p_proof->'inventoryDispatchPending'='true'::jsonb OR NOT petatoe_p0913.inventory_proof_matches(p_plan,p_proof) OR p_proof->'stockNotRequired' IS DISTINCT FROM 'false'::jsonb OR NOT EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation WHERE f.issue=p_issue AND f.operation=p_operation AND l.plan=p_plan AND f.remote_invoice=(p_proof->>'remoteInvoice')::bigint AND l.state='remote_verified') THEN RAISE EXCEPTION 'P0919D_RECORD_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.invoice_journal=(e->>'stockJournalId')::bigint OR f.payment_journal=(e->>'stockJournalId')::bigint) THEN RAISE EXCEPTION 'P0919D_JOURNAL_COLLISION'; END IF;
 INSERT INTO petatoe_p0913.inventory_finalization_evidence(issue,operation,remote_invoice,requisition,stock_journal,store_id,stock_cost,proof)
 VALUES(p_issue,p_operation,(e->>'remoteInvoice')::bigint,(e->>'requisitionId')::bigint,(e->>'stockJournalId')::bigint,(e->>'storeId')::bigint,(e->>'stockCost')::numeric,e);
 INSERT INTO petatoe_p0913.inventory_finalization_movements(movement_id,issue) SELECT (x#>>'{}')::bigint,p_issue FROM jsonb_array_elements(e->'movementIds') x;
END $function$;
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
 IF intent->>'roundingContract'='MULTI_SERVICE_EXACT_4DP' AND (p_proof->'issueDateVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate') THEN RAISE EXCEPTION 'P0925F_ISSUE_DATE_PROOF_HOLD';END IF;
 IF l.plan->>'environment' IS DISTINCT FROM 'production' OR coalesce(l.plan->>'schemaVersion','') NOT IN ('1','2','3')
 OR intent->>'branchId' IS DISTINCT FROM '1' OR jsonb_typeof(intent->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(intent->'lines') NOT BETWEEN 1 AND 100
 OR jsonb_typeof(l.plan->'paymentEvents') IS DISTINCT FROM 'array' OR jsonb_array_length(l.plan->'paymentEvents')<>1
 OR ((l.plan->>'schemaVersion') IN ('1','2') AND intent->>'headerDiscount' IS NOT NULL)
 OR (l.plan->>'schemaVersion'='3' AND (p_proof->'fixedDiscountVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'discountKind' IS DISTINCT FROM 'fixed_gross_amount' OR (intent->>'headerDiscount')::numeric IS DISTINCT FROM (q.snapshot->>'requestDiscount')::numeric)) OR NOT coalesce(pay->>'method'='manual_payment_20' OR (l.plan->>'schemaVersion'='2' AND pay->>'method'='bank' AND q.snapshot->'receipts'->0->>'paymentMethod'='تحويل بنكي' AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(intent->'lines') j WHERE j->'stock' IS DISTINCT FROM 'false'::jsonb OR j->>'expectedType' IS DISTINCT FROM '2')),false) OR pay->>'treasuryId' IS DISTINCT FROM '2'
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
 INSERT INTO petatoe_p0913.local_finalize_permit VALUES(pg_current_xact_id(),q.id,l.id,q.request_id,canon,p_actor,customer,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,(intent->>'net')::numeric,p_remote_invoice);
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 created:=public.create_sales_invoice_from_installation_visit_safe_v1(q.request_id,q.anchor_visit_id,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,false,'daftra-finalize:'||l.id::text);
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 local_id:=(created->>'id')::uuid;
 SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=local_id AND installation_request_id=q.request_id AND installation_execution_visit_id=canon AND invoice_number=p_invoice_number AND invoice_amount=(intent->>'net')::numeric AND invoice_date=coalesce(intent->>'invoiceDate',intent->>'executionDate')::date AND status='صادرة' AND NOT is_without_invoice;
 IF NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=p_invoice_number) THEN RAISE EXCEPTION 'P0913_FINALIZE_COLLECTION_HOLD'; END IF;
 INSERT INTO petatoe_p12.finalization_evidence(issue,operation,local_invoice,remote_invoice,remote_payment,invoice_journal,payment_journal,electronic_status,approved_actor,executed_by)
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',p_actor,'p0913_owner_verified_paid_service');
 IF p_proof->'inventoryDispatchPending'='true'::jsonb THEN
  INSERT INTO petatoe_p0913.inventory_dispatch_pending(issue,operation,remote_invoice,store_id,observed_delivery_status)
  VALUES(q.id,l.id,p_remote_invoice,(intent->>'storeId')::bigint,p_proof->>'remoteDeliveryStatus');
 ELSIF p_proof->'stockNotRequired'='false'::jsonb THEN
  PERFORM petatoe_p0913.record_inventory_finalization(q.id,l.id,l.plan,p_proof);
 END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'complete');
 UPDATE public.daftra_invoice_issue_requests SET status='complete' WHERE id=q.id AND status='awaiting_issue';
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_FINALIZE_QUEUE_HOLD'; END IF;
 DELETE FROM petatoe_p0913.local_finalize_permit WHERE tx=pg_current_xact_id();
 RETURN jsonb_build_object('state','complete','localInvoiceId',local_id,'remoteId',p_remote_invoice,'replay',false,'dispatchAllowed',false);
END $function$;
CREATE FUNCTION public.daftra_p0927_inventory_workspace(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $p0927_workspace$
DECLARE out_rows jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
 OR public.has_screen_permission('daftraInventory','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0927_WAREHOUSE_DENIED' USING ERRCODE='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 100000 THEN RAISE EXCEPTION 'P0927_PAGE_HOLD' USING ERRCODE='22023'; END IF;
 SELECT coalesce(jsonb_agg(z.item ORDER BY z.recorded_at DESC,z.issue),'[]'::jsonb) INTO out_rows FROM (
 SELECT p.issue,p.recorded_at,jsonb_build_object(
 'issueId',p.issue,'invoiceNumber',i.invoice_number,'remoteInvoice',p.remote_invoice::text,'requestNumber',q.snapshot->'requestNumber',
 'invoiceDate',i.invoice_date,'executionDate',l.plan#>>'{intent,executionDate}','storeId',p.store_id::text,'routeName',l.plan#>>'{intent,routeName}',
 'observedDeliveryStatus',p.observed_delivery_status,'observedAt',p.recorded_at,
 'dispatchState',CASE WHEN ie.issue IS NOT NULL THEN 'posted_verified' WHEN p.observed_delivery_status='3' THEN 'pending' ELSE 'review_required' END,
 'requisitionId',ie.requisition::text,'stockJournalId',ie.stock_journal::text,
 'lines',(SELECT jsonb_agg(jsonb_build_object('productId',a.product_id,'quantity',a.qty,'name',coalesce((SELECT max(c.crm_name) FROM public.daftra_p0906_catalog_candidates c WHERE c.kind='item' AND c.branch_id=1 AND c.daftra_id::text=a.product_id),a.product_id)) ORDER BY a.product_id) FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(l.plan#>'{intent,lines}') x WHERE x->'stock'='true'::jsonb GROUP BY 1) a)) item
 FROM petatoe_p0913.inventory_dispatch_pending p
 JOIN petatoe_p12.finalization_evidence f ON f.issue=p.issue AND f.operation=p.operation AND f.remote_invoice=p.remote_invoice
 JOIN public.daftra_p0906_operation_ledger l ON l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice
 JOIN public.daftra_invoice_issue_requests q ON q.id=p.issue AND q.status='complete'
 JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice
 LEFT JOIN petatoe_p0913.inventory_finalization_evidence ie ON ie.issue=p.issue AND ie.operation=p.operation AND ie.remote_invoice=p.remote_invoice
 ORDER BY p.recorded_at DESC,p.issue LIMIT p_limit OFFSET p_offset
 ) z;
 RETURN jsonb_build_object('code','P0927_INVENTORY_WORKSPACE','rows',out_rows,'writeAllowed',false,'limit',p_limit,'offset',p_offset);
END $p0927_workspace$;
REVOKE ALL ON FUNCTION public.daftra_p0927_inventory_workspace(integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0927_inventory_workspace(integer,integer) TO authenticated;
