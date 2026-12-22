-- Preserve creator, reservation actor, consumed ticket actor, and actual transition actor separately.
DO $check$ BEGIN
IF replace(pg_get_functiondef('petatoe_p0913.claim_reserved(uuid,uuid,uuid,text,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $b0$CREATE OR REPLACE FUNCTION petatoe_p0913.claim_reserved(p_issue uuid, p_actor uuid, p_operation uuid, p_fingerprint text, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; r jsonb; a petatoe_p0913.dispatch_claim%ROWTYPE; enabled_now boolean; expected_plan jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_ISOLATION'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR NOT ((enabled_now AND s.requested_mode='live') OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 r:=petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 IF r->>'operationId' IS DISTINCT FROM p_operation::text OR r->>'fingerprint' IS DISTINCT FROM p_fingerprint OR r->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'P0913_RESERVATION_CONFLICT'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 expected_plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF (expected_plan->>'schemaVersion'='3' OR expected_plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4')) AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
 IF l.kind<>'invoice' OR l.state<>'reserved' OR l.revision<>0 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR l.plan IS DISTINCT FROM expected_plan THEN RAISE EXCEPTION 'P0913_LEDGER'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim WHERE operation_id=l.id OR issue_id=q.id) THEN RAISE EXCEPTION 'P0913_NO_REPLAY'; END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,0,l.fingerprint,p_actor,'claim');
 INSERT INTO petatoe_p0913.dispatch_claim(operation_id,issue_id,actor_id,fingerprint,settings_revision) VALUES(l.id,q.id,p_actor,l.fingerprint,p_revision) RETURNING * INTO a;
 RETURN jsonb_build_object('operationId',a.operation_id,'ticket',a.ticket,'fingerprint',a.fingerprint,'state','sent_unknown','dispatchAllowed',false,'consumeRequired',true);
END $function$
$b0$ THEN RAISE EXCEPTION 'P0932G_BASELINE_0';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.consume_ticket(uuid,uuid,uuid,uuid,text,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $b1$CREATE OR REPLACE FUNCTION petatoe_p0913.consume_ticket(p_issue uuid, p_operation uuid, p_actor uuid, p_ticket uuid, p_fingerprint text, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; c petatoe_p0913.dispatch_claim%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; verified jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR NOT ((s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled FOR SHARE)) OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 SELECT * INTO STRICT c FROM petatoe_p0913.dispatch_claim WHERE operation_id=p_operation FOR UPDATE;
 IF c.issue_id IS DISTINCT FROM p_issue OR c.actor_id IS DISTINCT FROM p_actor OR c.ticket IS DISTINCT FROM p_ticket OR c.fingerprint IS DISTINCT FROM p_fingerprint OR c.settings_revision IS DISTINCT FROM p_revision OR c.consumed_at IS NOT NULL OR c.claimed_at<=clock_timestamp()-interval '20 seconds' THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 IF l.kind<>'invoice' OR l.state<>'sent_unknown' OR l.revision<>1 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR coalesce(l.plan#>>'{intent,issueDate}',l.plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_SCOPE_CHANGED'; END IF;
 IF (l.plan->>'schemaVersion'='3' OR l.plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4')) AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
 verified:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF verified->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR verified->>'operationId' IS DISTINCT FROM l.id::text OR verified->>'fingerprint' IS DISTINCT FROM l.fingerprint THEN RAISE EXCEPTION 'P0913_PLAN_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 UPDATE petatoe_p0913.dispatch_claim SET consumed_at=clock_timestamp() WHERE operation_id=p_operation AND consumed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 RETURN jsonb_build_object('consumed',true,'operationId',l.id,'fingerprint',l.fingerprint,'plan',l.plan);
END $function$
$b1$ THEN RAISE EXCEPTION 'P0932G_BASELINE_1';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.controlled_issue_allowed(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $b2$CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_issue_allowed(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.id=p_issue AND q.status='awaiting_issue' AND q.actor_id=p_actor
 AND petatoe_p0913.controlled_scope_allowed(p_actor,q.request_id,q.anchor_visit_id,p_revision,q.snapshot->>'scopeSha256'))
$function$
$b2$ THEN RAISE EXCEPTION 'P0932G_BASELINE_2';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.controlled_scope_allowed(uuid,uuid,uuid,bigint,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $b3$CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_scope_allowed(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_scope text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision
 WHERE c.singleton AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) AND c.actor_id=p_actor AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.settings_revision=p_revision AND c.scope_sha256=p_scope
 AND (c.plan_schema_version IN (1,3) OR (c.plan_schema_version=2 AND ((c.service_only AND (petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR (petatoe_p0913.multi_service_scope_safe(p_request,p_visit) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor AND a.execution_date=c.execution_date)))) OR (NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision)))))
 AND (c.execution_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR (c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision) AND c.execution_date<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',c.execution_date::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND (c.authorized_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) OR (c.service_only AND c.plan_schema_version=2 AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor AND a.execution_date=c.execution_date AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date))) AND c.expires_at>clock_timestamp()
 AND petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit))
$function$
$b3$ THEN RAISE EXCEPTION 'P0932G_BASELINE_3';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.finalize_verified_collection(uuid,uuid,uuid,bigint,text,bigint,text,bigint,bigint,bigint,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $b4$CREATE OR REPLACE FUNCTION petatoe_p0913.finalize_verified_collection(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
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
 IF q.actor_id IS DISTINCT FROM p_actor OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 snap:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF l.kind<>'invoice' OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint
 OR snap->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR snap->>'operationId' IS DISTINCT FROM l.id::text
 OR snap->>'fingerprint' IS DISTINCT FROM l.fingerprint OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text
 OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 OR l.plan->>'requestId' IS DISTINCT FROM q.request_id::text OR l.plan->>'anchorVisitId' IS DISTINCT FROM q.anchor_visit_id::text
 THEN RAISE EXCEPTION 'P0913_FINALIZE_SCOPE'; END IF;
 IF q.status='complete' THEN RAISE EXCEPTION 'P0928_COLLECTION_REPLAY_USE_STATUS';END IF;
 IF q.status<>'awaiting_issue' OR l.state<>'remote_verified' OR l.revision IS DISTINCT FROM p_revision OR l.remote_id IS DISTINCT FROM p_remote_invoice
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LEDGER_HOLD'; END IF;
 -- The only caller is an owner-only future trusted adapter. This proof contract is NOT remote proof by itself.
 IF p_remote_invoice IS NULL OR p_remote_invoice<=0 OR p_remote_payment IS NOT NULL OR p_payment_journal IS NOT NULL OR p_invoice_journal IS NULL OR p_invoice_journal<=0 OR p_invoice_number IS NULL OR p_invoice_number !~ '^[A-Za-z0-9/_-]{1,64}$' OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,'remoteInvoice',p_remote_invoice,'invoiceNumber',p_invoice_number,'invoiceJournal',p_invoice_journal,'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true,'accountMappingVerified',true,'taxDetailMatch',true,'issueDateVerified',true)) IS NOT TRUE THEN RAISE EXCEPTION 'P0928_COLLECTION_PROOF_HOLD';END IF;
 intent:=l.plan->'intent';
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) OR NOT petatoe_p0913.collection_proof_matches(l.plan,p_proof) OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan THEN RAISE EXCEPTION 'P0928_COLLECTION_CONTRACT_HOLD';END IF;

 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR (petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE invoice_number=p_invoice_number))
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
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',p_actor,'p0928_collection_v4');
 INSERT INTO petatoe_p0913.collection_finalization(issue,gross,collected,outstanding,payment_count) VALUES(q.id,(intent->>'gross')::numeric,(intent->>'collected')::numeric,(intent->>'outstanding')::numeric,jsonb_array_length(p_proof->'payments'));
 INSERT INTO petatoe_p0913.collection_payment_evidence(issue,event_id,payment_intent,remote_payment,payment_journal,proof) SELECT q.id,(x->>'eventId')::bigint,(x->>'paymentIntentId')::uuid,(x->>'remotePayment')::bigint,(x->>'paymentJournal')::bigint,x FROM jsonb_array_elements(p_proof->'payments') x;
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
END $function$
$b4$ THEN RAISE EXCEPTION 'P0932G_BASELINE_4';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.finalize_verified_paid_service(uuid,uuid,uuid,bigint,text,bigint,text,bigint,bigint,bigint,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $b5$CREATE OR REPLACE FUNCTION petatoe_p0913.finalize_verified_paid_service(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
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
 IF q.actor_id IS DISTINCT FROM p_actor OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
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
 IF intent->>'roundingContract' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP') AND (p_proof->'issueDateVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate') THEN RAISE EXCEPTION 'P0925F_ISSUE_DATE_PROOF_HOLD';END IF;
 IF l.plan->>'environment' IS DISTINCT FROM 'production' OR coalesce(l.plan->>'schemaVersion','') NOT IN ('1','2','3')
 OR intent->>'branchId' IS DISTINCT FROM '1' OR jsonb_typeof(intent->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(intent->'lines') NOT BETWEEN 1 AND 100
 OR jsonb_typeof(l.plan->'paymentEvents') IS DISTINCT FROM 'array' OR jsonb_array_length(l.plan->'paymentEvents')<>1
 OR ((l.plan->>'schemaVersion') IN ('1','2') AND intent->>'headerDiscount' IS NOT NULL)
 OR (l.plan->>'schemaVersion'='3' AND (p_proof->'fixedDiscountVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'discountKind' IS DISTINCT FROM 'fixed_gross_amount' OR (intent->>'headerDiscount')::numeric IS DISTINCT FROM (q.snapshot->>'requestDiscount')::numeric)) OR NOT coalesce(pay->>'method'='manual_payment_20' OR (l.plan->>'schemaVersion'='2' AND pay->>'method'='bank' AND q.snapshot->'receipts'->0->>'paymentMethod'='تحويل بنكي' AND (intent->>'roundingContract'='EXPANDED_PAID_EXACT_4DP' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(intent->'lines') j WHERE j->'stock' IS DISTINCT FROM 'false'::jsonb OR j->>'expectedType' IS DISTINCT FROM '2'))),false) OR pay->>'treasuryId' IS DISTINCT FROM '2'
 OR (pay->>'amount')::numeric IS DISTINCT FROM (intent->>'gross')::numeric OR (intent->>'net')::numeric IS DISTINCT FROM (q.snapshot->>'net')::numeric
 OR (intent->>'gross')::numeric IS DISTINCT FROM (q.snapshot->>'gross')::numeric OR (intent->>'executionDate')::date IS DISTINCT FROM (q.snapshot->>'executionDate')::date
 OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan
 THEN RAISE EXCEPTION 'P0913_FINALIZE_CONTRACT_HOLD'; END IF;
 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR (petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE invoice_number=p_invoice_number))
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
END $function$
$b5$ THEN RAISE EXCEPTION 'P0932G_BASELINE_5';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.guard_issue_completion()'::regprocedure),chr(13),'') IS DISTINCT FROM $b6$CREATE OR REPLACE FUNCTION petatoe_p0913.guard_issue_completion()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
END $function$
$b6$ THEN RAISE EXCEPTION 'P0932G_BASELINE_6';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.invoice_issue_p0932c(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b7$CREATE OR REPLACE FUNCTION petatoe_p0913.invoice_issue_p0932c(p_actor uuid, p_issue uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT petatoe_p0913.invoice_actor_p0932c(p_actor) AND EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.id=p_issue AND q.actor_id=p_actor AND petatoe_p0913.actor_visit_scope_p0932c(p_actor,q.request_id,q.visit_ids))
 $function$
$b7$ THEN RAISE EXCEPTION 'P0932G_BASELINE_7';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.invoice_queue_blocks(uuid,bigint,boolean)'::regprocedure),chr(13),'') IS DISTINCT FROM $b8$CREATE OR REPLACE FUNCTION petatoe_p0913.invoice_queue_blocks(p_request uuid, p_revision bigint, p_expanded boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 new_customer uuid;
 new_remote bigint;
 prior_remote bigint;
 ledger jsonb;
 today date:=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') THEN RETURN false; END IF;
 IF p_expanded IS NOT TRUE OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) THEN RETURN true; END IF;
 SELECT r.customer_id,c.daftra_id INTO new_customer,new_remote
 FROM public.installation_requests r
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 WHERE r.id=p_request;
 IF NOT FOUND OR new_remote IS NULL THEN RETURN true; END IF;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue' LOOP
  IF q.request_id=p_request OR q.snapshot->>'customerId'=new_customer::text
    OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
    OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
    OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
    OR q.snapshot->>'issueDate' IS NULL
    OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s
      WHERE s.request_id=q.request_id AND s.anchor_visit_id=q.anchor_visit_id
      AND s.expires_at>statement_timestamp()) THEN RETURN true; END IF;
  SELECT c.daftra_id INTO prior_remote FROM public.daftra_customer_links c
  WHERE c.crm_id::text=q.snapshot->>'customerId' AND c.branch_id=1;
  IF NOT FOUND OR prior_remote IS NULL OR prior_remote=new_remote THEN RETURN true; END IF;
  ledger:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
  IF ledger->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND (
    ledger#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text OR
    ledger#>>'{plan,snapshotSha256}' IS DISTINCT FROM q.snapshot_sha256 OR
    ledger#>>'{plan,intent,clientId}' IS DISTINCT FROM prior_remote::text
  ) THEN RETURN true; END IF;

  IF ledger->>'reason'='STORED_PLAN_INTEGRITY_PASS'
    AND ledger->>'ledgerState' IN ('sent_unknown','hold','remote_verified')
    AND EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c
      WHERE c.issue_id=q.id AND c.operation_id::text=ledger->>'operationId'
      AND c.actor_id=q.actor_id AND c.settings_revision=p_revision
      AND c.fingerprint=ledger->>'fingerprint'
      AND (c.consumed_at IS NOT NULL OR c.claimed_at<=statement_timestamp()-interval '20 seconds'))
  THEN CONTINUE; END IF;

  IF q.snapshot->>'issueDate'<today::text
    AND (ledger->>'reason'='NO_EXISTING_OPERATION' OR (
      ledger->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND ledger->>'ledgerState'='reserved'
      AND ledger->>'ledgerRevision'='0'))
    AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
  THEN CONTINUE; END IF;
  RETURN true;
 END LOOP;
 RETURN false;
END
$function$
$b8$ THEN RAISE EXCEPTION 'P0932G_BASELINE_8';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.preview_paid_service(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $b9$CREATE OR REPLACE FUNCTION petatoe_p0913.preview_paid_service(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE;
 r jsonb; l jsonb; plan jsonb; ids uuid[]; sk text; fp text; enabled_now boolean; b jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR SHARE;
 IF q.actor_id IS DISTINCT FROM p_actor OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 b:=jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',enabled_now,'queueState',q.status,'dispatchAllowed',false,'reservationAllowed',false);
 l:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF q.status='complete' THEN
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text
    OR NOT EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence e WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint)
  THEN RETURN b||jsonb_build_object('reason','COMPLETED_EVIDENCE_HOLD'); END IF;
  RETURN b||jsonb_build_object('reason','ALREADY_COMPLETE','snapshot',l);
 END IF;
 IF q.status<>'awaiting_issue' OR l->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
  RETURN b||jsonb_build_object('reason','EXISTING_OPERATION_REVIEW');
 END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RETURN b||jsonb_build_object('reason','REQUEST_BUSY'); END IF;
 r:=petatoe_p0913.read_issue(q.id);
 IF (r @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR coalesce((r->>'lineCount')::int,0)<1 OR r->>'lineCount' IS DISTINCT FROM r->>'matchedLineCount' THEN RETURN b||jsonb_build_object('reason','LOCAL_READINESS_HOLD'); END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RETURN b||jsonb_build_object('reason','LOCAL_REFERENCE_HOLD'); END IF;
 IF coalesce(q.snapshot->>'issueDate',q.snapshot->>'executionDate')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RETURN b||jsonb_build_object('reason','EXECUTION_DATE_HOLD'); END IF;
 BEGIN
  plan:=petatoe_p0913.build_paid_service_plan(q.id);
 EXCEPTION WHEN OTHERS THEN
  RETURN b||jsonb_build_object('reason',CASE WHEN SQLERRM IN ('P0913_ITEM_REVIEW_REQUIRED','P0913_UNSUPPORTED_PLAN','P0913_LINE_AMOUNT','P0913_LINE_ROUNDING','P0913_FINANCIAL_TOTAL') THEN SQLERRM WHEN SQLSTATE IN ('P0002','P0003') THEN 'MAPPING_MISSING_OR_AMBIGUOUS' ELSE 'PLAN_BUILD_HOLD' END);
 END;
 SELECT array_agg(DISTINCT x ORDER BY x) INTO ids FROM unnest(q.visit_ids) x;
 sk:=petatoe_p0913.correction_invoice_scope(ids,p_issue::text);
 fp:=encode(sha256(convert_to(jsonb_build_object('kind','invoice','scope',sk,'plan',plan)::text,'UTF8')),'hex');
 RETURN b||jsonb_build_object('reason','LOCAL_PLAN_PREVIEW','snapshot',jsonb_build_object('reason','UNRESERVED_PLAN_PREVIEW','scopeKey',sk,'fingerprint',fp,'plan',plan),'remoteEvidenceVerified',false);
END $function$
$b9$ THEN RAISE EXCEPTION 'P0932G_BASELINE_9';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.renew_unsent_invoice_day(bigint,timestamp with time zone)'::regprocedure),chr(13),'') IS DISTINCT FROM $b10$CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_day(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 o public.daftra_p0906_operation_ledger%ROWTYPE;
 pending_id uuid;
 reserved_op uuid;
 state jsonb;
 new_snapshot jsonb;
 ready jsonb;
 new_plan jsonb;
 old_day date;
 execution_day date;
 target_day date:=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
 new_sha text;
 deleted integer;
BEGIN
 -- Serialize with authorization, reserve and claim before considering a stale issue.
 PERFORM 1 FROM public.daftra_integration_settings s WHERE s.singleton AND s.revision=p_revision FOR UPDATE;
 IF NOT FOUND OR NOT petatoe_p0913.controlled_mode_active(p_revision)
    OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
    OR NOT petatoe_p0913.controlled_coverage_fresh()
    OR p_observed_at IS NULL OR p_observed_at>clock_timestamp()
    OR p_observed_at<=clock_timestamp()-interval '2 minutes'
    OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline b
       WHERE b.settings_revision=p_revision AND b.observed_at=p_observed_at)
    OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.expires_at>clock_timestamp())
 THEN RETURN NULL; END IF;
 FOR pending_id IN
  SELECT r.id FROM public.daftra_invoice_issue_requests r
  WHERE r.status='awaiting_issue' AND r.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4'
    AND r.snapshot->>'modeRevision'=p_revision::text
    AND left(r.snapshot->>'executionDate',7)=left(target_day::text,7)
    AND r.snapshot->>'issueDate'<target_day::text
    AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
  ORDER BY r.created_at,r.id
 LOOP
  BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests r WHERE r.id=pending_id FOR UPDATE;
   old_day:=(q.snapshot->>'issueDate')::date; execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day>old_day OR old_day>=target_day
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',target_day::timestamp)
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR petatoe_p0913.invoice_issue_p0932c(q.actor_id,q.id) IS NOT TRUE
     OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0))
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
     OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id)
   THEN CONTINUE; END IF;

   state:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
   reserved_op:=NULL;
   IF state->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
    IF (state->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND state->>'ledgerState'='reserved'
     AND state->>'ledgerRevision'='0' AND state#>>'{plan,issueRequestId}'=q.id::text
     AND state#>>'{plan,snapshotSha256}'=q.snapshot_sha256) IS NOT TRUE THEN CONTINUE; END IF;
    reserved_op:=(state->>'operationId')::uuid;
    SELECT * INTO STRICT o FROM public.daftra_p0906_operation_ledger WHERE id=reserved_op FOR UPDATE;
    IF o.actor_id<>q.actor_id OR o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
    THEN CONTINUE; END IF;
    UPDATE public.daftra_p0906_operation_ledger SET state='cancelled',revision=1,updated_at=clock_timestamp() WHERE id=o.id;
    INSERT INTO public.daftra_p0906_operation_audit(operation_id,revision,event,actor_id,fingerprint)
    VALUES(o.id,1,'cancelled',q.actor_id,o.fingerprint);
    DELETE FROM public.daftra_p0906_operation_visits WHERE operation_id=o.id AND visit_id=ANY(q.visit_ids);
    GET DIAGNOSTICS deleted=ROW_COUNT;
    IF deleted<>cardinality(q.visit_ids) THEN RAISE EXCEPTION 'P0930_RENEW_MEMBERSHIP'; END IF;
   END IF;

   new_snapshot:=jsonb_set(q.snapshot,'{issueDate}',to_jsonb(target_day));
   new_sha:=encode(sha256(convert_to(new_snapshot::text,'UTF8')),'hex');
   UPDATE public.daftra_invoice_issue_requests SET snapshot=new_snapshot,snapshot_sha256=new_sha WHERE id=q.id;
   ready:=petatoe_p0913.read_issue(q.id);
   IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
      OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount'
   THEN RAISE EXCEPTION 'P0930_RENEW_SOURCE_CHANGED'; END IF;
   new_plan:=petatoe_p0913.build_paid_service_plan(q.id);
   IF new_plan#>>'{intent,issueDate}' IS DISTINCT FROM target_day::text
     OR new_plan#>>'{intent,invoiceDate}' IS DISTINCT FROM target_day::text
     OR new_plan->>'snapshotSha256' IS DISTINCT FROM new_sha
     OR new_plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
   THEN RAISE EXCEPTION 'P0930_RENEW_PLAN'; END IF;
   INSERT INTO petatoe_p0913.issue_date_renewals(issue_id,old_issue_date,new_issue_date,old_snapshot_sha256,new_snapshot_sha256,cancelled_operation)
   VALUES(q.id,old_day,target_day,q.snapshot_sha256,new_sha,reserved_op);

   INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
   VALUES(true,q.request_id,q.anchor_visit_id,q.actor_id,p_revision,new_snapshot->>'scopeSha256',execution_day,p_observed_at,p_observed_at+interval '15 minutes',2,false)
   ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,
     actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,
     execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,
     plan_schema_version=2,service_only=false;
   RETURN q.id;
  EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception THEN
   -- Leave this issue unchanged and let other independently valid issues proceed.
   CONTINUE;
  END;
 END LOOP;
 RETURN NULL;
END;
$function$
$b10$ THEN RAISE EXCEPTION 'P0932G_BASELINE_10';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.renew_unsent_invoice_scope(bigint,timestamp with time zone)'::regprocedure),chr(13),'') IS DISTINCT FROM $b11$CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_scope(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 o public.daftra_p0906_operation_ledger%ROWTYPE;
 candidate uuid; state jsonb; ready jsonb; plan jsonb; reserved_id uuid;
 today date:=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
 execution_day date;
BEGIN
 -- Same serialization used by the existing day renewal and dispatch.
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton AND revision=p_revision FOR UPDATE;
 IF NOT FOUND OR NOT petatoe_p0913.controlled_mode_active(p_revision)
 OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled)
 OR NOT petatoe_p0913.controlled_coverage_fresh()
 OR p_observed_at IS NULL OR p_observed_at>clock_timestamp() OR p_observed_at<=clock_timestamp()-interval '2 minutes'
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline b WHERE b.settings_revision=p_revision AND b.observed_at=p_observed_at)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RETURN NULL; END IF;
 FOR candidate IN
   SELECT r.id FROM public.daftra_invoice_issue_requests r
   WHERE r.status='awaiting_issue' AND r.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4'
     AND r.snapshot->>'modeRevision'=p_revision::text AND r.snapshot->>'planSchemaVersion'='2'
     AND r.snapshot->>'issueDate'=today::text AND left(r.snapshot->>'executionDate',7)=left(today::text,7)
     AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
   ORDER BY r.created_at,r.id
 LOOP
 BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=candidate FOR UPDATE;
   execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day IS NULL OR execution_day>today
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',today::timestamp)
     OR q.snapshot->>'issueDate' IS DISTINCT FROM today::text
     OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2'
     OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
     OR coalesce(q.snapshot->>'scopeSha256','') !~ '^[a-f0-9]{64}$'
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR petatoe_p0913.invoice_issue_p0932c(q.actor_id,q.id) IS NOT TRUE
     OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0))
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
     OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id)
   THEN CONTINUE; END IF;
   state:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
   reserved_id:=NULL;
   IF state->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
     IF (state->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND state->>'ledgerState'='reserved'
       AND state->>'ledgerRevision'='0' AND state#>>'{plan,issueRequestId}'=q.id::text
       AND state#>>'{plan,snapshotSha256}'=q.snapshot_sha256) IS NOT TRUE THEN CONTINUE; END IF;
     reserved_id:=(state->>'operationId')::uuid;
     SELECT * INTO STRICT o FROM public.daftra_p0906_operation_ledger WHERE id=reserved_id FOR UPDATE;
     IF o.actor_id<>q.actor_id OR o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
       OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
     THEN CONTINUE; END IF;
   END IF;
   ready:=petatoe_p0913.read_issue(q.id);
   IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
     OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount' THEN CONTINUE; END IF;
   plan:=petatoe_p0913.build_paid_service_plan(q.id);
   IF plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256
     OR plan#>>'{intent,issueDate}' IS DISTINCT FROM today::text OR plan#>>'{intent,invoiceDate}' IS DISTINCT FROM today::text
     OR plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR (reserved_id IS NOT NULL AND plan IS DISTINCT FROM o.plan)
   THEN CONTINUE; END IF;
   INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
   VALUES(true,q.request_id,q.anchor_visit_id,q.actor_id,p_revision,q.snapshot->>'scopeSha256',execution_day,p_observed_at,p_observed_at+interval '15 minutes',2,false)
   ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,plan_schema_version=2,service_only=false;
   IF NOT petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,p_revision) THEN RAISE EXCEPTION 'P09_RENEW_SCOPE_VERIFY_HOLD'; END IF;
   RETURN q.id;
 EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception OR no_data_found OR too_many_rows THEN CONTINUE;
 END;
 END LOOP;
 RETURN NULL;
END
$function$
$b11$ THEN RAISE EXCEPTION 'P0932G_BASELINE_11';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.reserve_issue(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $b12$CREATE OR REPLACE FUNCTION petatoe_p0913.reserve_issue(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; readiness jsonb; plan jsonb; reserved jsonb; stored jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR s.requested_mode NOT IN ('manual','simulation','live') THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 readiness:=petatoe_p0913.read_issue(p_issue);
 IF (readiness @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE OR coalesce((readiness->>'lineCount')::int,0)<1 OR readiness->>'lineCount' IS DISTINCT FROM readiness->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 IF petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF coalesce(plan#>>'{intent,issueDate}',plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 IF plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4') AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0925F_CONTROLLED_ONLY';END IF;
 reserved:=public.daftra_p0906_ledger_reserve('invoice',NULL,p_actor,plan,q.visit_ids);
 stored:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF stored->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR stored->'plan' IS DISTINCT FROM plan OR stored->>'operationId' IS DISTINCT FROM reserved->>'id' OR stored->>'fingerprint' IS DISTINCT FROM reserved->>'fingerprint' THEN RAISE EXCEPTION 'P0913_RESERVATION_INTEGRITY'; END IF;
 RETURN jsonb_build_object('operationId',reserved->'id','fingerprint',reserved->'fingerprint','state',reserved->'state','replay',reserved->'replay','dispatchAllowed',false);
END $function$
$b12$ THEN RAISE EXCEPTION 'P0932G_BASELINE_12';END IF;
IF replace(pg_get_functiondef('public.daftra_p0913_execution_port(uuid,uuid,text,bigint,uuid,text,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b13$CREATE OR REPLACE FUNCTION public.daftra_p0913_execution_port(p_actor uuid, p_issue uuid, p_action text, p_revision bigint, p_operation uuid DEFAULT NULL::uuid, p_fingerprint text DEFAULT NULL::text, p_ticket uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; a boolean;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT (petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) OR (p_action IN ('status','audit') AND (petatoe_p0913.correction_actor_p0932c(p_actor,p_issue) OR petatoe_p0913.return_actor_p0932c(p_actor,p_issue) OR petatoe_p0913.later_actor_p0932c(p_actor,p_issue)))) THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT a FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor AND NOT (q.status='complete' AND p_action IN ('status','audit') AND (petatoe_p0913.correction_actor_p0932c(p_actor,p_issue) OR petatoe_p0913.return_actor_p0932c(p_actor,p_issue) OR petatoe_p0913.later_actor_p0932c(p_actor,p_issue))) THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action='status' THEN RETURN jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision),'ledger',CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END); END IF;
 IF p_action='audit' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_AUDIT_INPUT'; END IF;
  e:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text OR e#>>'{plan,snapshotSha256}' IS DISTINCT FROM q.snapshot_sha256 OR e->>'ledgerState' NOT IN ('remote_verified','complete') OR e->>'remoteId' IS NULL THEN
   RETURN jsonb_build_object('reason','REMOTE_ID_NOT_VERIFIED','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'dispatchAllowed',false);
  END IF;
  RETURN jsonb_build_object('reason','AUDIT_SCOPE_READY','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'snapshot',e,'dispatchAllowed',false,
   'finalization',(SELECT jsonb_build_object('remoteInvoice',f.remote_invoice,'remotePayment',f.remote_payment,'invoiceJournal',f.invoice_journal,'paymentJournal',f.payment_journal,'electronicStatus',f.electronic_status)||CASE WHEN f.executed_by='p0928_collection_v4' THEN jsonb_build_object('collection',(SELECT jsonb_build_object('gross',c.gross,'collected',c.collected,'outstanding',c.outstanding,'paymentCount',c.payment_count,'payments',(SELECT coalesce(jsonb_agg(p.proof ORDER BY p.event_id),'[]'::jsonb) FROM petatoe_p0913.collection_payment_evidence p WHERE p.issue=f.issue)) FROM petatoe_p0913.collection_finalization c WHERE c.issue=f.issue)) ELSE '{}'::jsonb END
    FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id AND f.operation=(e->>'operationId')::uuid AND f.remote_invoice=(e->>'remoteId')::bigint AND f.approved_actor=q.actor_id));
 END IF;
 IF p_action='preview' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_PREVIEW_INPUT'; END IF;
  RETURN petatoe_p0913.preview_paid_service(q.id,p_actor,p_revision)||jsonb_build_object('controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision));
 END IF;
 IF NOT ((s.requested_mode='live' AND a) OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF p_action='reserve' THEN RETURN petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 ELSIF p_action='claim' THEN RETURN petatoe_p0913.claim_reserved(p_issue,p_actor,p_operation,p_fingerprint,p_revision);
 ELSIF p_action='consume' THEN RETURN petatoe_p0913.consume_ticket(p_issue,p_operation,p_actor,p_ticket,p_fingerprint,p_revision);
 END IF;
 RAISE EXCEPTION 'P0913_ACTION';
END $function$
$b13$ THEN RAISE EXCEPTION 'P0932G_BASELINE_13';END IF;
IF replace(pg_get_functiondef('public.daftra_p0914_workspace()'::regprocedure),chr(13),'') IS DISTINCT FROM $b14$CREATE OR REPLACE FUNCTION public.daftra_p0914_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; item jsonb; q public.daftra_invoice_issue_requests%ROWTYPE; rows_out jsonb:='[]'; completed jsonb:='[]'; l jsonb; n text;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active)
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_DENIED' USING ERRCODE='42501'; END IF;
 b:=public.daftra_p09_workspace_r2();
 IF b->>'code' IS DISTINCT FROM 'P090607_INVOICE_WORKSPACE' OR b->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'P0914_WORKSPACE_HOLD'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(b->'queue') LOOP
  -- Only the original actor may invoke general execution review.
  SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='awaiting_issue' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) AND request_id::text=item->>'requestId' AND anchor_visit_id::text=item->>'visitId' AND snapshot_sha256=encode(sha256(convert_to(snapshot::text,'UTF8')),'hex');
  IF FOUND AND petatoe_p0913.invoice_issue_p0932c(auth.uid(),q.id) THEN item:=item||jsonb_build_object('issueId',q.id,'controlledLive',petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,(b->>'revision')::bigint)); END IF;
  rows_out:=rows_out||jsonb_build_array(item);
 END LOOP;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE status='complete' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND (i.status='صادرة' OR (i.status='ملغاة' AND l->>'historical'='true')) AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'canExecute',(petatoe_p0913.invoice_issue_p0932c(auth.uid(),q.id) OR (petatoe_p0913.correction_actor_p0932c(auth.uid(),q.id) OR petatoe_p0913.return_actor_p0932c(auth.uid(),q.id) OR petatoe_p0913.later_actor_p0932c(auth.uid(),q.id))),'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState',CASE WHEN l->>'historical'='true' THEN 'reversed' ELSE 'complete' END,'verifiedNumber',n,'refundId',l->>'refund'));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $function$
$b14$ THEN RAISE EXCEPTION 'P0932G_BASELINE_14';END IF;
IF replace(pg_get_functiondef('public.daftra_p0915_commit_verified(uuid,uuid,bigint,uuid,text,bigint,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $b15$CREATE OR REPLACE FUNCTION public.daftra_p0915_commit_verified(p_actor uuid, p_issue uuid, p_settings_revision bigint, p_operation uuid, p_fingerprint text, p_ledger_revision bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; out_json jsonb; proof jsonb; inv bigint; pay bigint; ij bigint; pj bigint; num text;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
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
 IF l.plan#>>'{intent,roundingContract}'='EXPANDED_COLLECTION_V4' THEN
  IF NOT petatoe_p0913.collection_proof_matches(l.plan,p_proof) OR jsonb_typeof(p_proof->'remoteInvoice') IS DISTINCT FROM 'number' OR coalesce(p_proof->>'remoteInvoice','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_proof->>'invoiceNumber','') !~ '^[A-Za-z0-9/_-]{1,64}$' THEN RAISE EXCEPTION 'P0928_COLLECTION_PROOF_IDS';END IF;
  inv:=(p_proof->>'remoteInvoice')::bigint;ij:=(p_proof->>'invoiceJournal')::bigint;num:=p_proof->>'invoiceNumber';
  PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.operation<>l.id AND (f.remote_invoice=inv OR f.invoice_journal=ij OR f.payment_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.remote_payment=(x->>'remotePayment')::bigint OR f.invoice_journal=(x->>'paymentJournal')::bigint OR f.payment_journal=(x->>'paymentJournal')::bigint))) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence f WHERE f.issue<>q.id AND (f.payment_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.event_id=(x->>'eventId')::bigint OR f.payment_intent=(x->>'paymentIntentId')::uuid OR f.remote_payment=(x->>'remotePayment')::bigint OR f.payment_journal=(x->>'paymentJournal')::bigint))) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence f WHERE f.stock_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.stock_journal=(x->>'paymentJournal')::bigint)) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions f WHERE f.stock_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.stock_journal=(x->>'paymentJournal')::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_COLLISION';END IF;
  IF l.state='remote_verified' THEN IF l.remote_id IS DISTINCT FROM inv THEN RAISE EXCEPTION 'P0915_REMOTE_CONFLICT';END IF;
  ELSE PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'verify',inv);SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;END IF;
  proof:=p_proof||jsonb_build_object('ledgerRevision',l.revision);
  out_json:=petatoe_p0913.finalize_verified_collection(q.id,p_actor,l.id,l.revision,l.fingerprint,inv,num,NULL,ij,NULL,proof);
  SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation;
  IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM inv OR out_json->>'state' IS DISTINCT FROM 'complete' THEN RAISE EXCEPTION 'P0915_LOCAL_COMMIT_HOLD';END IF;
  RETURN out_json||jsonb_build_object('operationId',l.id,'revision',l.revision,'localLinkVerified',true);
 END IF;
 IF NOT (SELECT bool_and(jsonb_typeof(p_proof->k)='number' AND (p_proof->>k) ~ '^[1-9][0-9]{0,14}$') FROM unnest(ARRAY['remoteInvoice','remotePayment','invoiceJournal','paymentJournal']) k) THEN RAISE EXCEPTION 'P0915_PROOF_IDS'; END IF;
 inv:=(p_proof->>'remoteInvoice')::bigint;pay:=(p_proof->>'remotePayment')::bigint;ij:=(p_proof->>'invoiceJournal')::bigint;pj:=(p_proof->>'paymentJournal')::bigint;num:=p_proof->>'invoiceNumber';
 IF inv IS NULL OR pay IS NULL OR ij IS NULL OR pj IS NULL OR ij=pj OR num IS NULL OR num !~ '^[A-Za-z0-9/_-]{1,64}$' THEN RAISE EXCEPTION 'P0915_PROOF_IDS'; END IF;
 -- Serializes competing remote document link claims across different requests.
 PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
 IF EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence f WHERE f.issue<>q.id AND (f.remote_payment=pay OR f.payment_journal IN (ij,pj))) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions f WHERE f.stock_journal IN (ij,pj)) THEN RAISE EXCEPTION 'P0928_COLLECTION_COLLISION';END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence f WHERE f.operation<>l.id AND f.stock_journal IN (ij,pj)) THEN RAISE EXCEPTION 'P0919F_STOCK_JOURNAL_COLLISION'; END IF;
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
$b15$ THEN RAISE EXCEPTION 'P0932G_BASELINE_15';END IF;
IF replace(pg_get_functiondef('public.daftra_p0919f_stock_coverage(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $b16$CREATE OR REPLACE FUNCTION public.daftra_p0919f_stock_coverage(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b petatoe_p0913.expanded_stock_admin_baseline%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0919F_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2' OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text OR p_revision IS DISTINCT FROM (SELECT revision FROM public.daftra_integration_settings WHERE singleton) THEN RAISE EXCEPTION 'P0919F_COVERAGE_SCOPE'; END IF;
 SELECT * INTO b FROM petatoe_p0913.expanded_stock_admin_baseline WHERE settings_revision=p_revision AND observed_at<=statement_timestamp() AND expires_at>statement_timestamp() ORDER BY observed_at DESC,id DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('adminVerified',false,'reason','STOCK_ADMIN_EVIDENCE_MISSING'); END IF;
 IF b.evidence_sha256 IS DISTINCT FROM encode(sha256(convert_to(jsonb_build_object('revision',b.settings_revision,'identity',b.username_sha256,'stores',b.stores,'observedAt',b.observed_at)::text,'UTF8')),'hex') THEN RETURN jsonb_build_object('adminVerified',false,'reason','STOCK_ADMIN_EVIDENCE_INTEGRITY_HOLD'); END IF;
 RETURN jsonb_build_object('adminVerified',true,'branchId',1,'staffId',3,'roleId',4,'observedAt',b.observed_at,'expiresAt',b.expires_at,'usernameSha256',b.username_sha256,'evidenceSha256',b.evidence_sha256,'stores',b.stores);
END $function$
$b16$ THEN RAISE EXCEPTION 'P0932G_BASELINE_16';END IF;
IF replace(pg_get_functiondef('public.daftra_p0922_progress_write(uuid,uuid,uuid,text,integer,text,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $b17$CREATE OR REPLACE FUNCTION public.daftra_p0922_progress_write(p_actor uuid, p_issue uuid, p_run uuid, p_action text, p_stage integer, p_state text, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_run IS NULL OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE OR NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status IN ('awaiting_issue','complete')) THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action NOT IN ('issue','resume') OR p_stage NOT BETWEEN 1 AND 7 OR p_state NOT IN ('running','hold','complete') OR (p_state='hold') IS DISTINCT FROM (p_reason IS NOT NULL) OR (p_reason IS NOT NULL AND p_reason !~ '^[A-Z0-9_]{1,90}$') THEN RAISE EXCEPTION 'PROGRESS_INPUT'; END IF;
 INSERT INTO petatoe_p0913.issue_progress(issue_id,run_id,action,stage,state,reason) VALUES(p_issue,p_run,p_action,p_stage,p_state,p_reason)
 ON CONFLICT(issue_id,run_id) DO UPDATE SET stage=excluded.stage,state=excluded.state,reason=excluded.reason,updated_at=clock_timestamp()
 WHERE issue_progress.state='running' AND issue_progress.action=excluded.action AND excluded.stage>=issue_progress.stage;
 RETURN FOUND;
END $function$
$b17$ THEN RAISE EXCEPTION 'P0932G_BASELINE_17';END IF;
IF replace(pg_get_functiondef('public.daftra_p0930_replacement_history(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $b18$CREATE OR REPLACE FUNCTION public.daftra_p0930_replacement_history(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; history jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN
   RAISE EXCEPTION 'P0930_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests
 WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF NOT EXISTS(SELECT 1 FROM public.daftra_integration_settings WHERE singleton AND revision=p_revision)
   OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
   OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN
   RAISE EXCEPTION 'P0930_SCOPE_CHANGED';
 END IF;
 WITH RECURSIVE lineage AS (
   SELECT c.* FROM petatoe_p0913.correction_cycles c WHERE c.replacement_issue=q.id AND c.request_id=q.request_id AND c.state='released'
   UNION ALL
   SELECT c.* FROM petatoe_p0913.correction_cycles c JOIN lineage n ON n.previous_cycle=c.id
   WHERE c.request_id=q.request_id AND c.generation=n.generation-1 AND c.state='released'
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('invoiceId',c.original_remote::text,'refundId',c.remote_refund::text,
    'gross',to_char(c.gross,'FM999999999999990.00'),'payments',coalesce((
      SELECT jsonb_agg(jsonb_build_array(v.invoice_id,v.payment_id) ORDER BY v.payment_id) FROM (
        SELECT c.original_remote::text AS invoice_id,r.original_payment::text AS payment_id FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id
        UNION ALL
        SELECT c.remote_refund::text,r.reverse_payment::text FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id
      ) v), '[]'::jsonb)) ORDER BY c.generation),'[]'::jsonb)
 INTO history FROM lineage c;
 RETURN history;
END $function$
$b18$ THEN RAISE EXCEPTION 'P0932G_BASELINE_18';END IF;
IF replace(pg_get_functiondef('public.p10_known_customer_documents_original(uuid,uuid,bigint)'::regprocedure),chr(13),'') IS DISTINCT FROM $b19$CREATE OR REPLACE FUNCTION public.p10_known_customer_documents_original(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; client bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN
   RAISE EXCEPTION 'P0930_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests
 WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF NOT petatoe_p0913.controlled_mode_active(p_revision) OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
    OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
    OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
    OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 THEN RAISE EXCEPTION 'P0930_SCOPE_CHANGED'; END IF;
 SELECT d.daftra_id INTO STRICT client
 FROM public.daftra_customer_links d WHERE d.crm_id=(q.snapshot->>'customerId')::uuid AND d.branch_id=1;

 RETURN (WITH prior AS (
   SELECT a.id,f.remote_invoice,f.remote_payment,l.plan
   FROM public.daftra_invoice_issue_requests a
   JOIN petatoe_p12.finalization_evidence f ON f.issue=a.id
   JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation AND l.state='complete' AND l.remote_id=f.remote_invoice
   JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.status='صادرة' AND NOT i.is_without_invoice
   WHERE a.id<>q.id AND a.request_id<>q.request_id AND a.status='complete'
     AND a.snapshot->>'customerId'=q.snapshot->>'customerId' AND f.electronic_status='Valid'
     AND l.plan#>>'{intent,clientId}'=client::text AND l.plan->>'issueRequestId'=a.id::text
     AND l.plan->>'snapshotSha256'=a.snapshot_sha256
 ), receipt AS (
   SELECT p.remote_invoice,p.remote_payment AS id,p.plan#>'{paymentEvents,0}' AS proof
   FROM prior p WHERE p.remote_payment IS NOT NULL
   UNION ALL
   SELECT p.remote_invoice,e.remote_payment,e.proof FROM prior p
   JOIN petatoe_p0913.collection_payment_evidence e ON e.issue=p.id
   UNION ALL
   SELECT p.remote_invoice,e.remote_payment,
     jsonb_build_object('reference','PETATOE-PAY-'||e.id::text,'method',e.method,'treasuryId',e.treasury_id::text,'amount',e.amount,'date',e.paid_date::text)
   FROM prior p JOIN petatoe_p0913.later_collection_receipts e ON e.issue=p.id WHERE e.state='complete'
 )
 SELECT jsonb_build_object(
  'invoices',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.remote_invoice::text,'reference',p.plan#>>'{intent,reference}',
    'day',coalesce(p.plan#>>'{intent,invoiceDate}',p.plan#>>'{intent,executionDate}'),'gross',p.plan#>>'{intent,gross}')) FROM prior p),'[]'::jsonb),
  'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('invoiceId',r.remote_invoice::text,'id',r.id::text,'reference',r.proof->>'reference',
    'method',r.proof->>'method','treasuryId',r.proof->>'treasuryId','amount',r.proof->>'amount','day',r.proof->>'date')) FROM receipt r),'[]'::jsonb)
 ));
END;
$function$
$b19$ THEN RAISE EXCEPTION 'P0932G_BASELINE_19';END IF;
END $check$;
CREATE FUNCTION petatoe_p0913.controlled_shared_scope_p0932f(p_actor uuid, p_authorizer uuid, p_request uuid, p_visit uuid, p_revision bigint, p_scope text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision
 WHERE c.singleton AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) AND c.actor_id=p_authorizer AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.settings_revision=p_revision AND c.scope_sha256=p_scope
 AND (c.plan_schema_version IN (1,3) OR (c.plan_schema_version=2 AND ((c.service_only AND (petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR (petatoe_p0913.multi_service_scope_safe(p_request,p_visit) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_authorizer AND a.execution_date=c.execution_date)))) OR (NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision)))))
 AND (c.execution_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR (c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(p_revision) AND c.execution_date<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',c.execution_date::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND (c.authorized_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) OR (c.service_only AND c.plan_schema_version=2 AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_authorizer AND a.execution_date=c.execution_date AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date))) AND c.expires_at>clock_timestamp()
 AND petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit))
$function$;
REVOKE ALL ON FUNCTION petatoe_p0913.controlled_shared_scope_p0932f(uuid,uuid,uuid,uuid,bigint,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION petatoe_p0913.claim_reserved(p_issue uuid, p_actor uuid, p_operation uuid, p_fingerprint text, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; r jsonb; a petatoe_p0913.dispatch_claim%ROWTYPE; enabled_now boolean; expected_plan jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_ISOLATION'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR NOT ((enabled_now AND s.requested_mode='live') OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 r:=petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 IF r->>'operationId' IS DISTINCT FROM p_operation::text OR r->>'fingerprint' IS DISTINCT FROM p_fingerprint OR r->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'P0913_RESERVATION_CONFLICT'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 expected_plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF (expected_plan->>'schemaVersion'='3' OR expected_plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4')) AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
 IF l.kind<>'invoice' OR l.state<>'reserved' OR l.revision<>0 OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=0 AND a.event='reserved' AND a.fingerprint=l.fingerprint AND a.actor_id=l.actor_id) OR l.fingerprint IS DISTINCT FROM p_fingerprint OR l.plan IS DISTINCT FROM expected_plan THEN RAISE EXCEPTION 'P0913_LEDGER'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim WHERE operation_id=l.id OR issue_id=q.id) THEN RAISE EXCEPTION 'P0913_NO_REPLAY'; END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,0,l.fingerprint,p_actor,'claim');
 INSERT INTO petatoe_p0913.dispatch_claim(operation_id,issue_id,actor_id,fingerprint,settings_revision) VALUES(l.id,q.id,p_actor,l.fingerprint,p_revision) RETURNING * INTO a;
 RETURN jsonb_build_object('operationId',a.operation_id,'ticket',a.ticket,'fingerprint',a.fingerprint,'state','sent_unknown','dispatchAllowed',false,'consumeRequired',true);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.consume_ticket(p_issue uuid, p_operation uuid, p_actor uuid, p_ticket uuid, p_fingerprint text, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; c petatoe_p0913.dispatch_claim%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; verified jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR NOT ((s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled FOR SHARE)) OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 SELECT * INTO STRICT c FROM petatoe_p0913.dispatch_claim WHERE operation_id=p_operation FOR UPDATE;
 IF c.issue_id IS DISTINCT FROM p_issue OR c.actor_id IS DISTINCT FROM p_actor OR c.ticket IS DISTINCT FROM p_ticket OR c.fingerprint IS DISTINCT FROM p_fingerprint OR c.settings_revision IS DISTINCT FROM p_revision OR c.consumed_at IS NOT NULL OR c.claimed_at<=clock_timestamp()-interval '20 seconds' THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 IF l.kind<>'invoice' OR l.state<>'sent_unknown' OR l.revision<>1 OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=0 AND a.event='reserved' AND a.fingerprint=l.fingerprint AND a.actor_id=l.actor_id) OR l.fingerprint IS DISTINCT FROM p_fingerprint OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR coalesce(l.plan#>>'{intent,issueDate}',l.plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_SCOPE_CHANGED'; END IF;
 IF (l.plan->>'schemaVersion'='3' OR l.plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4')) AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
 verified:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF verified->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR verified->>'operationId' IS DISTINCT FROM l.id::text OR verified->>'fingerprint' IS DISTINCT FROM l.fingerprint THEN RAISE EXCEPTION 'P0913_PLAN_HOLD'; END IF;
 IF petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 UPDATE petatoe_p0913.dispatch_claim SET consumed_at=clock_timestamp() WHERE operation_id=p_operation AND consumed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 RETURN jsonb_build_object('consumed',true,'operationId',l.id,'fingerprint',l.fingerprint,'plan',l.plan);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_issue_allowed(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.id=p_issue AND q.status='awaiting_issue' AND petatoe_p0913.invoice_issue_p0932c(p_actor,q.id)
 AND petatoe_p0913.controlled_shared_scope_p0932f(p_actor,q.actor_id,q.request_id,q.anchor_visit_id,p_revision,q.snapshot->>'scopeSha256'))
$function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.finalize_verified_collection(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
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
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 snap:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF l.kind<>'invoice' OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=0 AND a.event='reserved' AND a.fingerprint=l.fingerprint AND a.actor_id=l.actor_id) OR l.fingerprint IS DISTINCT FROM p_fingerprint
 OR snap->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR snap->>'operationId' IS DISTINCT FROM l.id::text
 OR snap->>'fingerprint' IS DISTINCT FROM l.fingerprint OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text
 OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 OR l.plan->>'requestId' IS DISTINCT FROM q.request_id::text OR l.plan->>'anchorVisitId' IS DISTINCT FROM q.anchor_visit_id::text
 THEN RAISE EXCEPTION 'P0913_FINALIZE_SCOPE'; END IF;
 IF q.status='complete' THEN RAISE EXCEPTION 'P0928_COLLECTION_REPLAY_USE_STATUS';END IF;
 IF q.status<>'awaiting_issue' OR l.state<>'remote_verified' OR l.revision IS DISTINCT FROM p_revision OR l.remote_id IS DISTINCT FROM p_remote_invoice
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL AND EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=1 AND a.event='sent_unknown' AND a.actor_id=c.actor_id AND a.fingerprint=l.fingerprint))
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LEDGER_HOLD'; END IF;
 -- The only caller is an owner-only future trusted adapter. This proof contract is NOT remote proof by itself.
 IF p_remote_invoice IS NULL OR p_remote_invoice<=0 OR p_remote_payment IS NOT NULL OR p_payment_journal IS NOT NULL OR p_invoice_journal IS NULL OR p_invoice_journal<=0 OR p_invoice_number IS NULL OR p_invoice_number !~ '^[A-Za-z0-9/_-]{1,64}$' OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,'remoteInvoice',p_remote_invoice,'invoiceNumber',p_invoice_number,'invoiceJournal',p_invoice_journal,'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true,'accountMappingVerified',true,'taxDetailMatch',true,'issueDateVerified',true)) IS NOT TRUE THEN RAISE EXCEPTION 'P0928_COLLECTION_PROOF_HOLD';END IF;
 intent:=l.plan->'intent';
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) OR NOT petatoe_p0913.collection_proof_matches(l.plan,p_proof) OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan THEN RAISE EXCEPTION 'P0928_COLLECTION_CONTRACT_HOLD';END IF;

 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR (petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE invoice_number=p_invoice_number))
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
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',q.actor_id,'p0928_collection_v4');
 INSERT INTO petatoe_p0913.collection_finalization(issue,gross,collected,outstanding,payment_count) VALUES(q.id,(intent->>'gross')::numeric,(intent->>'collected')::numeric,(intent->>'outstanding')::numeric,jsonb_array_length(p_proof->'payments'));
 INSERT INTO petatoe_p0913.collection_payment_evidence(issue,event_id,payment_intent,remote_payment,payment_journal,proof) SELECT q.id,(x->>'eventId')::bigint,(x->>'paymentIntentId')::uuid,(x->>'remotePayment')::bigint,(x->>'paymentJournal')::bigint,x FROM jsonb_array_elements(p_proof->'payments') x;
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
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 snap:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF l.kind<>'invoice' OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=0 AND a.event='reserved' AND a.fingerprint=l.fingerprint AND a.actor_id=l.actor_id) OR l.fingerprint IS DISTINCT FROM p_fingerprint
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
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL AND EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=1 AND a.event='sent_unknown' AND a.actor_id=c.actor_id AND a.fingerprint=l.fingerprint))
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
 IF intent->>'roundingContract' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP') AND (p_proof->'issueDateVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate') THEN RAISE EXCEPTION 'P0925F_ISSUE_DATE_PROOF_HOLD';END IF;
 IF l.plan->>'environment' IS DISTINCT FROM 'production' OR coalesce(l.plan->>'schemaVersion','') NOT IN ('1','2','3')
 OR intent->>'branchId' IS DISTINCT FROM '1' OR jsonb_typeof(intent->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(intent->'lines') NOT BETWEEN 1 AND 100
 OR jsonb_typeof(l.plan->'paymentEvents') IS DISTINCT FROM 'array' OR jsonb_array_length(l.plan->'paymentEvents')<>1
 OR ((l.plan->>'schemaVersion') IN ('1','2') AND intent->>'headerDiscount' IS NOT NULL)
 OR (l.plan->>'schemaVersion'='3' AND (p_proof->'fixedDiscountVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'discountKind' IS DISTINCT FROM 'fixed_gross_amount' OR (intent->>'headerDiscount')::numeric IS DISTINCT FROM (q.snapshot->>'requestDiscount')::numeric)) OR NOT coalesce(pay->>'method'='manual_payment_20' OR (l.plan->>'schemaVersion'='2' AND pay->>'method'='bank' AND q.snapshot->'receipts'->0->>'paymentMethod'='تحويل بنكي' AND (intent->>'roundingContract'='EXPANDED_PAID_EXACT_4DP' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(intent->'lines') j WHERE j->'stock' IS DISTINCT FROM 'false'::jsonb OR j->>'expectedType' IS DISTINCT FROM '2'))),false) OR pay->>'treasuryId' IS DISTINCT FROM '2'
 OR (pay->>'amount')::numeric IS DISTINCT FROM (intent->>'gross')::numeric OR (intent->>'net')::numeric IS DISTINCT FROM (q.snapshot->>'net')::numeric
 OR (intent->>'gross')::numeric IS DISTINCT FROM (q.snapshot->>'gross')::numeric OR (intent->>'executionDate')::date IS DISTINCT FROM (q.snapshot->>'executionDate')::date
 OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan
 THEN RAISE EXCEPTION 'P0913_FINALIZE_CONTRACT_HOLD'; END IF;
 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR (petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE invoice_number=p_invoice_number))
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
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',q.actor_id,'p0913_owner_verified_paid_service');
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
CREATE OR REPLACE FUNCTION petatoe_p0913.guard_issue_completion()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
    AND l.plan->>'issueRequestId'=NEW.id::text AND l.plan->>'snapshotSha256'=NEW.snapshot_sha256
    AND EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=0 AND a.event='reserved' AND a.actor_id=l.actor_id AND a.fingerprint=l.fingerprint)
    AND EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c JOIN public.daftra_p0906_operation_audit a ON a.operation_id=c.operation_id AND a.revision=1 AND a.event='sent_unknown' AND a.actor_id=c.actor_id AND a.fingerprint=c.fingerprint WHERE c.issue_id=NEW.id AND c.operation_id=l.id AND c.consumed_at IS NOT NULL AND c.fingerprint=l.fingerprint)
    AND EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=l.revision AND a.event='complete' AND a.fingerprint=l.fingerprint)
    AND i.installation_request_id=NEW.request_id AND i.installation_execution_visit_id=ANY(NEW.visit_ids)
    AND i.status='صادرة' AND i.is_without_invoice=false
  ) THEN RAISE EXCEPTION 'P0913_COMPLETION_EVIDENCE_REQUIRED'; END IF;
 END IF;
 RETURN NEW;
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.invoice_issue_p0932c(p_actor uuid, p_issue uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT petatoe_p0913.invoice_actor_p0932c(p_actor) AND EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.id=p_issue AND (q.actor_id=p_actor OR (q.status='awaiting_issue' AND q.snapshot_sha256=encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')) OR petatoe_p0913.completed_invoice_scope_p0932f(p_actor,q.id)) AND petatoe_p0913.actor_visit_scope_p0932c(p_actor,q.request_id,q.visit_ids))
 $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.invoice_queue_blocks(p_request uuid, p_revision bigint, p_expanded boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 new_customer uuid;
 new_remote bigint;
 prior_remote bigint;
 ledger jsonb;
 today date:=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') THEN RETURN false; END IF;
 IF p_expanded IS NOT TRUE OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) THEN RETURN true; END IF;
 SELECT r.customer_id,c.daftra_id INTO new_customer,new_remote
 FROM public.installation_requests r
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 WHERE r.id=p_request;
 IF NOT FOUND OR new_remote IS NULL THEN RETURN true; END IF;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue' LOOP
  IF q.request_id=p_request OR q.snapshot->>'customerId'=new_customer::text
    OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
    OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
    OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
    OR q.snapshot->>'issueDate' IS NULL
    OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s
      WHERE s.request_id=q.request_id AND s.anchor_visit_id=q.anchor_visit_id
      AND s.expires_at>statement_timestamp()) THEN RETURN true; END IF;
  SELECT c.daftra_id INTO prior_remote FROM public.daftra_customer_links c
  WHERE c.crm_id::text=q.snapshot->>'customerId' AND c.branch_id=1;
  IF NOT FOUND OR prior_remote IS NULL OR prior_remote=new_remote THEN RETURN true; END IF;
  ledger:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
  IF ledger->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND (
    ledger#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text OR
    ledger#>>'{plan,snapshotSha256}' IS DISTINCT FROM q.snapshot_sha256 OR
    ledger#>>'{plan,intent,clientId}' IS DISTINCT FROM prior_remote::text
  ) THEN RETURN true; END IF;

  IF ledger->>'reason'='STORED_PLAN_INTEGRITY_PASS'
    AND ledger->>'ledgerState' IN ('sent_unknown','hold','remote_verified')
    AND EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c
      WHERE c.issue_id=q.id AND c.operation_id::text=ledger->>'operationId'
      AND c.settings_revision=p_revision AND EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=c.operation_id AND a.revision=1 AND a.event='sent_unknown' AND a.actor_id=c.actor_id AND a.fingerprint=c.fingerprint)
      AND c.fingerprint=ledger->>'fingerprint'
      AND (c.consumed_at IS NOT NULL OR c.claimed_at<=statement_timestamp()-interval '20 seconds'))
  THEN CONTINUE; END IF;

  IF q.snapshot->>'issueDate'<today::text
    AND (ledger->>'reason'='NO_EXISTING_OPERATION' OR (
      ledger->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND ledger->>'ledgerState'='reserved'
      AND ledger->>'ledgerRevision'='0'))
    AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
  THEN CONTINUE; END IF;
  RETURN true;
 END LOOP;
 RETURN false;
END
$function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.preview_paid_service(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE;
 r jsonb; l jsonb; plan jsonb; ids uuid[]; sk text; fp text; enabled_now boolean; b jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR SHARE;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 b:=jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',enabled_now,'queueState',q.status,'dispatchAllowed',false,'reservationAllowed',false);
 l:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF q.status='complete' THEN
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text
    OR NOT EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence e WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint)
  THEN RETURN b||jsonb_build_object('reason','COMPLETED_EVIDENCE_HOLD'); END IF;
  RETURN b||jsonb_build_object('reason','ALREADY_COMPLETE','snapshot',l);
 END IF;
 IF q.status<>'awaiting_issue' OR l->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
  RETURN b||jsonb_build_object('reason','EXISTING_OPERATION_REVIEW');
 END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RETURN b||jsonb_build_object('reason','REQUEST_BUSY'); END IF;
 r:=petatoe_p0913.read_issue(q.id);
 IF (r @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR coalesce((r->>'lineCount')::int,0)<1 OR r->>'lineCount' IS DISTINCT FROM r->>'matchedLineCount' THEN RETURN b||jsonb_build_object('reason','LOCAL_READINESS_HOLD'); END IF;
 IF petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RETURN b||jsonb_build_object('reason','LOCAL_REFERENCE_HOLD'); END IF;
 IF coalesce(q.snapshot->>'issueDate',q.snapshot->>'executionDate')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RETURN b||jsonb_build_object('reason','EXECUTION_DATE_HOLD'); END IF;
 BEGIN
  plan:=petatoe_p0913.build_paid_service_plan(q.id);
 EXCEPTION WHEN OTHERS THEN
  RETURN b||jsonb_build_object('reason',CASE WHEN SQLERRM IN ('P0913_ITEM_REVIEW_REQUIRED','P0913_UNSUPPORTED_PLAN','P0913_LINE_AMOUNT','P0913_LINE_ROUNDING','P0913_FINANCIAL_TOTAL') THEN SQLERRM WHEN SQLSTATE IN ('P0002','P0003') THEN 'MAPPING_MISSING_OR_AMBIGUOUS' ELSE 'PLAN_BUILD_HOLD' END);
 END;
 SELECT array_agg(DISTINCT x ORDER BY x) INTO ids FROM unnest(q.visit_ids) x;
 sk:=petatoe_p0913.correction_invoice_scope(ids,p_issue::text);
 fp:=encode(sha256(convert_to(jsonb_build_object('kind','invoice','scope',sk,'plan',plan)::text,'UTF8')),'hex');
 RETURN b||jsonb_build_object('reason','LOCAL_PLAN_PREVIEW','snapshot',jsonb_build_object('reason','UNRESERVED_PLAN_PREVIEW','scopeKey',sk,'fingerprint',fp,'plan',plan),'remoteEvidenceVerified',false);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_day(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 o public.daftra_p0906_operation_ledger%ROWTYPE;
 pending_id uuid;
 reserved_op uuid;
 state jsonb;
 new_snapshot jsonb;
 ready jsonb;
 new_plan jsonb;
 old_day date;
 execution_day date;
 target_day date:=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
 new_sha text;
 deleted integer;
BEGIN
 -- Serialize with authorization, reserve and claim before considering a stale issue.
 PERFORM 1 FROM public.daftra_integration_settings s WHERE s.singleton AND s.revision=p_revision FOR UPDATE;
 IF NOT FOUND OR NOT petatoe_p0913.controlled_mode_active(p_revision)
    OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
    OR NOT petatoe_p0913.controlled_coverage_fresh()
    OR p_observed_at IS NULL OR p_observed_at>clock_timestamp()
    OR p_observed_at<=clock_timestamp()-interval '2 minutes'
    OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline b
       WHERE b.settings_revision=p_revision AND b.observed_at=p_observed_at)
    OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.expires_at>clock_timestamp())
 THEN RETURN NULL; END IF;
 FOR pending_id IN
  SELECT r.id FROM public.daftra_invoice_issue_requests r
  WHERE r.status='awaiting_issue' AND r.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4'
    AND r.snapshot->>'modeRevision'=p_revision::text
    AND left(r.snapshot->>'executionDate',7)=left(target_day::text,7)
    AND r.snapshot->>'issueDate'<target_day::text
    AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
  ORDER BY r.created_at,r.id
 LOOP
  BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests r WHERE r.id=pending_id FOR UPDATE;
   old_day:=(q.snapshot->>'issueDate')::date; execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day>old_day OR old_day>=target_day
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',target_day::timestamp)
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR petatoe_p0913.invoice_issue_p0932c(q.actor_id,q.id) IS NOT TRUE
     OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0))
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
     OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id)
   THEN CONTINUE; END IF;

   state:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
   reserved_op:=NULL;
   IF state->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
    IF (state->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND state->>'ledgerState'='reserved'
     AND state->>'ledgerRevision'='0' AND state#>>'{plan,issueRequestId}'=q.id::text
     AND state#>>'{plan,snapshotSha256}'=q.snapshot_sha256) IS NOT TRUE THEN CONTINUE; END IF;
    reserved_op:=(state->>'operationId')::uuid;
    SELECT * INTO STRICT o FROM public.daftra_p0906_operation_ledger WHERE id=reserved_op FOR UPDATE;
    IF o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
    THEN CONTINUE; END IF;
    UPDATE public.daftra_p0906_operation_ledger SET state='cancelled',revision=1,updated_at=clock_timestamp() WHERE id=o.id;
    INSERT INTO public.daftra_p0906_operation_audit(operation_id,revision,event,actor_id,fingerprint)
    VALUES(o.id,1,'cancelled',o.actor_id,o.fingerprint);
    DELETE FROM public.daftra_p0906_operation_visits WHERE operation_id=o.id AND visit_id=ANY(q.visit_ids);
    GET DIAGNOSTICS deleted=ROW_COUNT;
    IF deleted<>cardinality(q.visit_ids) THEN RAISE EXCEPTION 'P0930_RENEW_MEMBERSHIP'; END IF;
   END IF;

   new_snapshot:=jsonb_set(q.snapshot,'{issueDate}',to_jsonb(target_day));
   new_sha:=encode(sha256(convert_to(new_snapshot::text,'UTF8')),'hex');
   UPDATE public.daftra_invoice_issue_requests SET snapshot=new_snapshot,snapshot_sha256=new_sha WHERE id=q.id;
   ready:=petatoe_p0913.read_issue(q.id);
   IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
      OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount'
   THEN RAISE EXCEPTION 'P0930_RENEW_SOURCE_CHANGED'; END IF;
   new_plan:=petatoe_p0913.build_paid_service_plan(q.id);
   IF new_plan#>>'{intent,issueDate}' IS DISTINCT FROM target_day::text
     OR new_plan#>>'{intent,invoiceDate}' IS DISTINCT FROM target_day::text
     OR new_plan->>'snapshotSha256' IS DISTINCT FROM new_sha
     OR new_plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
   THEN RAISE EXCEPTION 'P0930_RENEW_PLAN'; END IF;
   INSERT INTO petatoe_p0913.issue_date_renewals(issue_id,old_issue_date,new_issue_date,old_snapshot_sha256,new_snapshot_sha256,cancelled_operation)
   VALUES(q.id,old_day,target_day,q.snapshot_sha256,new_sha,reserved_op);

   INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
   VALUES(true,q.request_id,q.anchor_visit_id,q.actor_id,p_revision,new_snapshot->>'scopeSha256',execution_day,p_observed_at,p_observed_at+interval '15 minutes',2,false)
   ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,
     actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,
     execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,
     plan_schema_version=2,service_only=false;
   RETURN q.id;
  EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception THEN
   -- Leave this issue unchanged and let other independently valid issues proceed.
   CONTINUE;
  END;
 END LOOP;
 RETURN NULL;
END;
$function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_scope(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 o public.daftra_p0906_operation_ledger%ROWTYPE;
 candidate uuid; state jsonb; ready jsonb; plan jsonb; reserved_id uuid;
 today date:=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
 execution_day date;
BEGIN
 -- Same serialization used by the existing day renewal and dispatch.
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton AND revision=p_revision FOR UPDATE;
 IF NOT FOUND OR NOT petatoe_p0913.controlled_mode_active(p_revision)
 OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled)
 OR NOT petatoe_p0913.controlled_coverage_fresh()
 OR p_observed_at IS NULL OR p_observed_at>clock_timestamp() OR p_observed_at<=clock_timestamp()-interval '2 minutes'
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline b WHERE b.settings_revision=p_revision AND b.observed_at=p_observed_at)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RETURN NULL; END IF;
 FOR candidate IN
   SELECT r.id FROM public.daftra_invoice_issue_requests r
   WHERE r.status='awaiting_issue' AND r.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4'
     AND r.snapshot->>'modeRevision'=p_revision::text AND r.snapshot->>'planSchemaVersion'='2'
     AND r.snapshot->>'issueDate'=today::text AND left(r.snapshot->>'executionDate',7)=left(today::text,7)
     AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
   ORDER BY r.created_at,r.id
 LOOP
 BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=candidate FOR UPDATE;
   execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day IS NULL OR execution_day>today
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',today::timestamp)
     OR q.snapshot->>'issueDate' IS DISTINCT FROM today::text
     OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2'
     OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
     OR coalesce(q.snapshot->>'scopeSha256','') !~ '^[a-f0-9]{64}$'
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR petatoe_p0913.invoice_issue_p0932c(q.actor_id,q.id) IS NOT TRUE
     OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0))
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
     OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id)
   THEN CONTINUE; END IF;
   state:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
   reserved_id:=NULL;
   IF state->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
     IF (state->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND state->>'ledgerState'='reserved'
       AND state->>'ledgerRevision'='0' AND state#>>'{plan,issueRequestId}'=q.id::text
       AND state#>>'{plan,snapshotSha256}'=q.snapshot_sha256) IS NOT TRUE THEN CONTINUE; END IF;
     reserved_id:=(state->>'operationId')::uuid;
     SELECT * INTO STRICT o FROM public.daftra_p0906_operation_ledger WHERE id=reserved_id FOR UPDATE;
     IF o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
       OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
     THEN CONTINUE; END IF;
   END IF;
   ready:=petatoe_p0913.read_issue(q.id);
   IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
     OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount' THEN CONTINUE; END IF;
   plan:=petatoe_p0913.build_paid_service_plan(q.id);
   IF plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256
     OR plan#>>'{intent,issueDate}' IS DISTINCT FROM today::text OR plan#>>'{intent,invoiceDate}' IS DISTINCT FROM today::text
     OR plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR (reserved_id IS NOT NULL AND plan IS DISTINCT FROM o.plan)
   THEN CONTINUE; END IF;
   INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
   VALUES(true,q.request_id,q.anchor_visit_id,q.actor_id,p_revision,q.snapshot->>'scopeSha256',execution_day,p_observed_at,p_observed_at+interval '15 minutes',2,false)
   ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,plan_schema_version=2,service_only=false;
   IF NOT petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,p_revision) THEN RAISE EXCEPTION 'P09_RENEW_SCOPE_VERIFY_HOLD'; END IF;
   RETURN q.id;
 EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception OR no_data_found OR too_many_rows THEN CONTINUE;
 END;
 END LOOP;
 RETURN NULL;
END
$function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.reserve_issue(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; readiness jsonb; plan jsonb; reserved jsonb; stored jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR s.requested_mode NOT IN ('manual','simulation','live') THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 readiness:=petatoe_p0913.read_issue(p_issue);
 IF (readiness @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE OR coalesce((readiness->>'lineCount')::int,0)<1 OR readiness->>'lineCount' IS DISTINCT FROM readiness->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 IF petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF coalesce(plan#>>'{intent,issueDate}',plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 IF plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4') AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0925F_CONTROLLED_ONLY';END IF;
 reserved:=public.daftra_p0906_ledger_reserve('invoice',NULL,p_actor,plan,q.visit_ids);
 stored:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF stored->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR stored->'plan' IS DISTINCT FROM plan OR stored->>'operationId' IS DISTINCT FROM reserved->>'id' OR stored->>'fingerprint' IS DISTINCT FROM reserved->>'fingerprint' THEN RAISE EXCEPTION 'P0913_RESERVATION_INTEGRITY'; END IF;
 RETURN jsonb_build_object('operationId',reserved->'id','fingerprint',reserved->'fingerprint','state',reserved->'state','replay',reserved->'replay','dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0913_execution_port(p_actor uuid, p_issue uuid, p_action text, p_revision bigint, p_operation uuid DEFAULT NULL::uuid, p_fingerprint text DEFAULT NULL::text, p_ticket uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; a boolean;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT (petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) OR (p_action IN ('status','audit') AND (petatoe_p0913.correction_actor_p0932c(p_actor,p_issue) OR petatoe_p0913.return_actor_p0932c(p_actor,p_issue) OR petatoe_p0913.later_actor_p0932c(p_actor,p_issue)))) THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT a FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action='status' THEN RETURN jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision),'ledger',CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END); END IF;
 IF p_action='audit' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_AUDIT_INPUT'; END IF;
  e:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text OR e#>>'{plan,snapshotSha256}' IS DISTINCT FROM q.snapshot_sha256 OR e->>'ledgerState' NOT IN ('remote_verified','complete') OR e->>'remoteId' IS NULL THEN
   RETURN jsonb_build_object('reason','REMOTE_ID_NOT_VERIFIED','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'dispatchAllowed',false);
  END IF;
  RETURN jsonb_build_object('reason','AUDIT_SCOPE_READY','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'snapshot',e,'dispatchAllowed',false,
   'finalization',(SELECT jsonb_build_object('remoteInvoice',f.remote_invoice,'remotePayment',f.remote_payment,'invoiceJournal',f.invoice_journal,'paymentJournal',f.payment_journal,'electronicStatus',f.electronic_status)||CASE WHEN f.executed_by='p0928_collection_v4' THEN jsonb_build_object('collection',(SELECT jsonb_build_object('gross',c.gross,'collected',c.collected,'outstanding',c.outstanding,'paymentCount',c.payment_count,'payments',(SELECT coalesce(jsonb_agg(p.proof ORDER BY p.event_id),'[]'::jsonb) FROM petatoe_p0913.collection_payment_evidence p WHERE p.issue=f.issue)) FROM petatoe_p0913.collection_finalization c WHERE c.issue=f.issue)) ELSE '{}'::jsonb END
    FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id AND f.operation=(e->>'operationId')::uuid AND f.remote_invoice=(e->>'remoteId')::bigint AND f.approved_actor=q.actor_id));
 END IF;
 IF p_action='preview' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_PREVIEW_INPUT'; END IF;
  RETURN petatoe_p0913.preview_paid_service(q.id,p_actor,p_revision)||jsonb_build_object('controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision));
 END IF;
 IF NOT ((s.requested_mode='live' AND a) OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF p_action='reserve' THEN RETURN petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 ELSIF p_action='claim' THEN RETURN petatoe_p0913.claim_reserved(p_issue,p_actor,p_operation,p_fingerprint,p_revision);
 ELSIF p_action='consume' THEN RETURN petatoe_p0913.consume_ticket(p_issue,p_operation,p_actor,p_ticket,p_fingerprint,p_revision);
 END IF;
 RAISE EXCEPTION 'P0913_ACTION';
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0914_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; item jsonb; q public.daftra_invoice_issue_requests%ROWTYPE; rows_out jsonb:='[]'; completed jsonb:='[]'; l jsonb; n text;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active)
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_DENIED' USING ERRCODE='42501'; END IF;
 b:=public.daftra_p09_workspace_r2();
 IF b->>'code' IS DISTINCT FROM 'P090607_INVOICE_WORKSPACE' OR b->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'P0914_WORKSPACE_HOLD'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(b->'queue') LOOP
  -- A saved issue is executable only within the authenticated operator's permission and visit scope.
  SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) AND request_id::text=item->>'requestId' AND anchor_visit_id::text=item->>'visitId' AND snapshot_sha256=encode(sha256(convert_to(snapshot::text,'UTF8')),'hex');
  IF FOUND AND petatoe_p0913.invoice_issue_p0932c(auth.uid(),q.id) THEN item:=item||jsonb_build_object('issueId',q.id,'controlledLive',petatoe_p0913.controlled_issue_allowed(auth.uid(),q.id,(b->>'revision')::bigint)); END IF;
  rows_out:=rows_out||jsonb_build_array(item);
 END LOOP;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE status='complete' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND (i.status='صادرة' OR (i.status='ملغاة' AND l->>'historical'='true')) AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'canExecute',(petatoe_p0913.invoice_issue_p0932c(auth.uid(),q.id) OR (petatoe_p0913.correction_actor_p0932c(auth.uid(),q.id) OR petatoe_p0913.return_actor_p0932c(auth.uid(),q.id) OR petatoe_p0913.later_actor_p0932c(auth.uid(),q.id))),'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState',CASE WHEN l->>'historical'='true' THEN 'reversed' ELSE 'complete' END,'verifiedNumber',n,'refundId',l->>'refund'));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0915_commit_verified(p_actor uuid, p_issue uuid, p_settings_revision bigint, p_operation uuid, p_fingerprint text, p_ledger_revision bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; out_json jsonb; proof jsonb; inv bigint; pay bigint; ij bigint; pj bigint; num text;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_settings_revision THEN RAISE EXCEPTION 'P0915_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501';END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0915_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 e:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e->>'operationId' IS DISTINCT FROM l.id::text OR e->>'fingerprint' IS DISTINCT FROM p_fingerprint OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=0 AND a.event='reserved' AND a.fingerprint=l.fingerprint AND a.actor_id=l.actor_id) OR l.revision IS DISTINCT FROM p_ledger_revision OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0915_SCOPE'; END IF;
 -- Completed documents are read-only; no proof flags needed to read an existing verified link.
 IF l.state='complete' AND q.status='complete' THEN
  IF p_proof IS NOT NULL THEN RAISE EXCEPTION 'P0915_REPLAY_INPUT'; END IF;
  SELECT jsonb_build_object('state','complete','operationId',l.id,'revision',l.revision,'remoteId',f.remote_invoice,'localInvoiceId',f.local_invoice,'localLinkVerified',true,'replay',true,'dispatchAllowed',false)
  INTO STRICT out_json FROM petatoe_p12.finalization_evidence f JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice
  WHERE f.issue=q.id AND f.operation=l.id AND f.remote_invoice=l.remote_id AND f.electronic_status='Valid'
   AND EXISTS(SELECT 1 FROM public.installation_request_collection c WHERE c.installation_request_id=q.request_id AND c.invoice_number=i.invoice_number);
  RETURN out_json;
 END IF;
 IF q.status<>'awaiting_issue' OR l.state NOT IN ('sent_unknown','hold','remote_verified') OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL AND EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=1 AND a.event='sent_unknown' AND a.actor_id=c.actor_id AND a.fingerprint=l.fingerprint)) THEN RAISE EXCEPTION 'P0915_UNCLAIMED'; END IF;
 -- Service-role adapter is the trust boundary; browser cannot submit proof.
 IF jsonb_typeof(p_proof) IS DISTINCT FROM 'object' OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true,'accountMappingVerified',true,'taxDetailMatch',true)) IS NOT TRUE THEN RAISE EXCEPTION 'P0915_PROOF_HOLD'; END IF;
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) THEN RAISE EXCEPTION 'P0919D_INVENTORY_PROOF_HOLD'; END IF;
 IF l.plan#>>'{intent,roundingContract}'='EXPANDED_COLLECTION_V4' THEN
  IF NOT petatoe_p0913.collection_proof_matches(l.plan,p_proof) OR jsonb_typeof(p_proof->'remoteInvoice') IS DISTINCT FROM 'number' OR coalesce(p_proof->>'remoteInvoice','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_proof->>'invoiceNumber','') !~ '^[A-Za-z0-9/_-]{1,64}$' THEN RAISE EXCEPTION 'P0928_COLLECTION_PROOF_IDS';END IF;
  inv:=(p_proof->>'remoteInvoice')::bigint;ij:=(p_proof->>'invoiceJournal')::bigint;num:=p_proof->>'invoiceNumber';
  PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.operation<>l.id AND (f.remote_invoice=inv OR f.invoice_journal=ij OR f.payment_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.remote_payment=(x->>'remotePayment')::bigint OR f.invoice_journal=(x->>'paymentJournal')::bigint OR f.payment_journal=(x->>'paymentJournal')::bigint))) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence f WHERE f.issue<>q.id AND (f.payment_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.event_id=(x->>'eventId')::bigint OR f.payment_intent=(x->>'paymentIntentId')::uuid OR f.remote_payment=(x->>'remotePayment')::bigint OR f.payment_journal=(x->>'paymentJournal')::bigint))) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence f WHERE f.stock_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.stock_journal=(x->>'paymentJournal')::bigint)) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions f WHERE f.stock_journal=ij OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_proof->'payments') x WHERE f.stock_journal=(x->>'paymentJournal')::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_COLLISION';END IF;
  IF l.state='remote_verified' THEN IF l.remote_id IS DISTINCT FROM inv THEN RAISE EXCEPTION 'P0915_REMOTE_CONFLICT';END IF;
  ELSE PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'verify',inv);SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;END IF;
  proof:=p_proof||jsonb_build_object('ledgerRevision',l.revision);
  out_json:=petatoe_p0913.finalize_verified_collection(q.id,p_actor,l.id,l.revision,l.fingerprint,inv,num,NULL,ij,NULL,proof);
  SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation;
  IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM inv OR out_json->>'state' IS DISTINCT FROM 'complete' THEN RAISE EXCEPTION 'P0915_LOCAL_COMMIT_HOLD';END IF;
  RETURN out_json||jsonb_build_object('operationId',l.id,'revision',l.revision,'localLinkVerified',true);
 END IF;
 IF NOT (SELECT bool_and(jsonb_typeof(p_proof->k)='number' AND (p_proof->>k) ~ '^[1-9][0-9]{0,14}$') FROM unnest(ARRAY['remoteInvoice','remotePayment','invoiceJournal','paymentJournal']) k) THEN RAISE EXCEPTION 'P0915_PROOF_IDS'; END IF;
 inv:=(p_proof->>'remoteInvoice')::bigint;pay:=(p_proof->>'remotePayment')::bigint;ij:=(p_proof->>'invoiceJournal')::bigint;pj:=(p_proof->>'paymentJournal')::bigint;num:=p_proof->>'invoiceNumber';
 IF inv IS NULL OR pay IS NULL OR ij IS NULL OR pj IS NULL OR ij=pj OR num IS NULL OR num !~ '^[A-Za-z0-9/_-]{1,64}$' THEN RAISE EXCEPTION 'P0915_PROOF_IDS'; END IF;
 -- Serializes competing remote document link claims across different requests.
 PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
 IF EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence f WHERE f.issue<>q.id AND (f.remote_payment=pay OR f.payment_journal IN (ij,pj))) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions f WHERE f.stock_journal IN (ij,pj)) THEN RAISE EXCEPTION 'P0928_COLLECTION_COLLISION';END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence f WHERE f.operation<>l.id AND f.stock_journal IN (ij,pj)) THEN RAISE EXCEPTION 'P0919F_STOCK_JOURNAL_COLLISION'; END IF;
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
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0919f_stock_coverage(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b petatoe_p0913.expanded_stock_admin_baseline%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0919F_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND status='awaiting_issue';
 IF q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2' OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text OR p_revision IS DISTINCT FROM (SELECT revision FROM public.daftra_integration_settings WHERE singleton) THEN RAISE EXCEPTION 'P0919F_COVERAGE_SCOPE'; END IF;
 SELECT * INTO b FROM petatoe_p0913.expanded_stock_admin_baseline WHERE settings_revision=p_revision AND observed_at<=statement_timestamp() AND expires_at>statement_timestamp() ORDER BY observed_at DESC,id DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('adminVerified',false,'reason','STOCK_ADMIN_EVIDENCE_MISSING'); END IF;
 IF b.evidence_sha256 IS DISTINCT FROM encode(sha256(convert_to(jsonb_build_object('revision',b.settings_revision,'identity',b.username_sha256,'stores',b.stores,'observedAt',b.observed_at)::text,'UTF8')),'hex') THEN RETURN jsonb_build_object('adminVerified',false,'reason','STOCK_ADMIN_EVIDENCE_INTEGRITY_HOLD'); END IF;
 RETURN jsonb_build_object('adminVerified',true,'branchId',1,'staffId',3,'roleId',4,'observedAt',b.observed_at,'expiresAt',b.expires_at,'usernameSha256',b.username_sha256,'evidenceSha256',b.evidence_sha256,'stores',b.stores);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0922_progress_write(p_actor uuid, p_issue uuid, p_run uuid, p_action text, p_stage integer, p_state text, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_run IS NULL OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE OR NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND status IN ('awaiting_issue','complete')) THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action NOT IN ('issue','resume') OR p_stage NOT BETWEEN 1 AND 7 OR p_state NOT IN ('running','hold','complete') OR (p_state='hold') IS DISTINCT FROM (p_reason IS NOT NULL) OR (p_reason IS NOT NULL AND p_reason !~ '^[A-Z0-9_]{1,90}$') THEN RAISE EXCEPTION 'PROGRESS_INPUT'; END IF;
 INSERT INTO petatoe_p0913.issue_progress(issue_id,run_id,action,stage,state,reason) VALUES(p_issue,p_run,p_action,p_stage,p_state,p_reason)
 ON CONFLICT(issue_id,run_id) DO UPDATE SET stage=excluded.stage,state=excluded.state,reason=excluded.reason,updated_at=clock_timestamp()
 WHERE issue_progress.state='running' AND issue_progress.action=excluded.action AND excluded.stage>=issue_progress.stage;
 RETURN FOUND;
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0930_replacement_history(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; history jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN
   RAISE EXCEPTION 'P0930_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests
 WHERE id=p_issue AND status='awaiting_issue';
 IF NOT EXISTS(SELECT 1 FROM public.daftra_integration_settings WHERE singleton AND revision=p_revision)
   OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
   OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN
   RAISE EXCEPTION 'P0930_SCOPE_CHANGED';
 END IF;
 WITH RECURSIVE lineage AS (
   SELECT c.* FROM petatoe_p0913.correction_cycles c WHERE c.replacement_issue=q.id AND c.request_id=q.request_id AND c.state='released'
   UNION ALL
   SELECT c.* FROM petatoe_p0913.correction_cycles c JOIN lineage n ON n.previous_cycle=c.id
   WHERE c.request_id=q.request_id AND c.generation=n.generation-1 AND c.state='released'
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('invoiceId',c.original_remote::text,'refundId',c.remote_refund::text,
    'gross',to_char(c.gross,'FM999999999999990.00'),'payments',coalesce((
      SELECT jsonb_agg(jsonb_build_array(v.invoice_id,v.payment_id) ORDER BY v.payment_id) FROM (
        SELECT c.original_remote::text AS invoice_id,r.original_payment::text AS payment_id FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id
        UNION ALL
        SELECT c.remote_refund::text,r.reverse_payment::text FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id
      ) v), '[]'::jsonb)) ORDER BY c.generation),'[]'::jsonb)
 INTO history FROM lineage c;
 RETURN history;
END $function$;
CREATE OR REPLACE FUNCTION public.p10_known_customer_documents_original(p_actor uuid, p_issue uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; client bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN
   RAISE EXCEPTION 'P0930_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests
 WHERE id=p_issue AND status='awaiting_issue';
 IF NOT petatoe_p0913.controlled_mode_active(p_revision) OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
    OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
    OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
    OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 THEN RAISE EXCEPTION 'P0930_SCOPE_CHANGED'; END IF;
 SELECT d.daftra_id INTO STRICT client
 FROM public.daftra_customer_links d WHERE d.crm_id=(q.snapshot->>'customerId')::uuid AND d.branch_id=1;

 RETURN (WITH prior AS (
   SELECT a.id,f.remote_invoice,f.remote_payment,l.plan
   FROM public.daftra_invoice_issue_requests a
   JOIN petatoe_p12.finalization_evidence f ON f.issue=a.id
   JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation AND l.state='complete' AND l.remote_id=f.remote_invoice
   JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.status='صادرة' AND NOT i.is_without_invoice
   WHERE a.id<>q.id AND a.request_id<>q.request_id AND a.status='complete'
     AND a.snapshot->>'customerId'=q.snapshot->>'customerId' AND f.electronic_status='Valid'
     AND l.plan#>>'{intent,clientId}'=client::text AND l.plan->>'issueRequestId'=a.id::text
     AND l.plan->>'snapshotSha256'=a.snapshot_sha256
 ), receipt AS (
   SELECT p.remote_invoice,p.remote_payment AS id,p.plan#>'{paymentEvents,0}' AS proof
   FROM prior p WHERE p.remote_payment IS NOT NULL
   UNION ALL
   SELECT p.remote_invoice,e.remote_payment,e.proof FROM prior p
   JOIN petatoe_p0913.collection_payment_evidence e ON e.issue=p.id
   UNION ALL
   SELECT p.remote_invoice,e.remote_payment,
     jsonb_build_object('reference','PETATOE-PAY-'||e.id::text,'method',e.method,'treasuryId',e.treasury_id::text,'amount',e.amount,'date',e.paid_date::text)
   FROM prior p JOIN petatoe_p0913.later_collection_receipts e ON e.issue=p.id WHERE e.state='complete'
 )
 SELECT jsonb_build_object(
  'invoices',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.remote_invoice::text,'reference',p.plan#>>'{intent,reference}',
    'day',coalesce(p.plan#>>'{intent,invoiceDate}',p.plan#>>'{intent,executionDate}'),'gross',p.plan#>>'{intent,gross}')) FROM prior p),'[]'::jsonb),
  'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('invoiceId',r.remote_invoice::text,'id',r.id::text,'reference',r.proof->>'reference',
    'method',r.proof->>'method','treasuryId',r.proof->>'treasuryId','amount',r.proof->>'amount','day',r.proof->>'date')) FROM receipt r),'[]'::jsonb)
 ));
END;
$function$;
DO $test$ BEGIN
 IF petatoe_p0913.invoice_issue_p0932c(NULL,gen_random_uuid()) IS NOT FALSE OR petatoe_p0913.controlled_shared_scope_p0932f(NULL,NULL,gen_random_uuid(),gen_random_uuid(),0,'') IS NOT FALSE THEN RAISE EXCEPTION 'P0932G_SCOPE';END IF;
 IF has_function_privilege('authenticated','petatoe_p0913.controlled_shared_scope_p0932f(uuid,uuid,uuid,uuid,bigint,text)','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.controlled_shared_scope_p0932f(uuid,uuid,uuid,uuid,bigint,text)','EXECUTE') THEN RAISE EXCEPTION 'P0932G_ACL';END IF;
END $test$;
