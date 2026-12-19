-- P09.25A bank transfer support, existing v2 non-stock services only.
-- Evidence: active Daftra bank gateway 3 -> treasury 2; two posted historical receipts match treasury account and balance. No customer/financial records or raw evidence in this public file.
CREATE OR REPLACE FUNCTION petatoe_p0913.build_expanded_plan(p_issue uuid, p_request uuid, p_visit uuid, p_visits uuid[], s jsonb, p_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE x jsonb; c record; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; src bigint; dst bigint; route_name text; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid; unit_basis jsonb; stock boolean;
BEGIN
 IF p_hash IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR s->>'planSchemaVersion' IS DISTINCT FROM '2' OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR (s->>'requestDiscount')::numeric IS DISTINCT FROM 0::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 20 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')<>1 THEN RAISE EXCEPTION 'P0919F_PLAN_HOLD'; END IF;
 day:=(s->>'executionDate')::date;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ids FROM unnest(p_visits) v;
 IF coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR cardinality(ids) IS DISTINCT FROM cardinality(p_visits) OR NOT p_visit=ANY(ids) THEN RAISE EXCEPTION 'P0919F_VISITS'; END IF;
 SELECT d.daftra_id INTO STRICT customer FROM public.daftra_customer_links d WHERE d.crm_id=(s->>'customerId')::uuid AND d.branch_id=1;
 SELECT d.daftra_id,a.name INTO STRICT src,route_name FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 AND d.crm_active WHERE h.installation_team_id=(s->>'teamId')::uuid AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day);
 dst:=petatoe_p0913.expanded_route_store(src,route_name);
 IF dst IS NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src AND r.store_id<>dst) THEN RAISE EXCEPTION 'P0919F_ROUTE'; END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(s->'lines') LOOP
 SELECT d.daftra_id,d.observation->'production_review' review INTO STRICT c FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(x->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active;
 IF NOT coalesce(c.review @> '{"tax1":1,"vat_rate":15,"tax_included":true,"price_authority":"crm_executed_appointment","catalog_verified":true,"tracking_type":"quantity_only"}'::jsonb,false) OR jsonb_typeof(c.review->'track_stock') IS DISTINCT FROM 'boolean' OR coalesce(c.review->>'type','') NOT IN ('1','2') THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 stock:=(c.review->>'track_stock')::boolean;
 IF stock AND c.review->>'type'<>'1' THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 unit_basis:=petatoe_p0913.approved_base_unit(c.daftra_id);
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.unit_catalog_observation u WHERE u.product_id=c.daftra_id AND (u.observation='no_factor_returned' OR (u.crm_unit_approved AND unit_basis IS NOT NULL))) THEN RAISE EXCEPTION 'P0919F_UNIT'; END IF;
 qty:=(x->>'quantity')::numeric; net_unit:=(x->>'unitPrice')::numeric;
 IF qty IS NULL OR qty NOT BETWEEN 1 AND 999999 OR qty<>trunc(qty) OR net_unit IS NULL OR net_unit NOT BETWEEN .01 AND 10000000 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0919F_LINE_AMOUNT'; END IF;
 gross_unit:=round(net_unit*1.15,2);
 IF round(gross_unit*qty/1.15,2)<>net_unit*qty THEN RAISE EXCEPTION 'P0919F_ROUNDING'; END IF;
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00'),'netUnit',to_char(net_unit,'FM999999999999990.00'),'stock',stock,'expectedType',c.review->>'type','approvedUnitBasis',unit_basis));
 END LOOP;
 receipt:=s->'receipts'->0;
 -- P09.25: explicit bank route only for non-stock service plans. The route was
 -- independently verified from active gateway 3 / treasury 2 / posted bank receipts.
 -- This is a contract change, not authorization to open the expanded dispatch gate.
 IF receipt->>'paymentMethod'='تحويل بنكي' THEN
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(lines) j WHERE j->'stock' IS DISTINCT FROM 'false'::jsonb OR j->>'expectedType' IS DISTINCT FROM '2') THEN RAISE EXCEPTION 'P0925_BANK_SERVICE_ONLY_HOLD'; END IF;
  IF EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='تحويل بنكي' AND (r.remote_method IS DISTINCT FROM 'bank' OR r.treasury_id IS DISTINCT FROM 2::bigint)) THEN RAISE EXCEPTION 'P0925_BANK_ROUTE_CONFLICT'; END IF;
  pr.remote_method:='bank'; pr.treasury_id:=2;
 ELSE
  SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=receipt->>'paymentMethod';
  IF pr.remote_method IS DISTINCT FROM 'manual_payment_20' THEN RAISE EXCEPTION 'P0919F_PAYMENT_ROUTE'; END IF;
 END IF;
 IF pr.treasury_id IS DISTINCT FROM 2::bigint OR net_total IS DISTINCT FROM (s->>'net')::numeric OR gross_total IS DISTINCT FROM (s->>'gross')::numeric OR gross_total IS DISTINCT FROM (receipt->>'amount')::numeric OR gross_total-net_total<>round(net_total*.15,2) OR ((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day OR coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]*$' THEN RAISE EXCEPTION 'P0919F_FINANCIAL_TOTAL'; END IF;
 ref:=encode(sha256(convert_to(array_to_string(ids,','),'UTF8')),'hex');pay:=md5('p090607e:payment:'||p_issue::text||':'||(receipt->>'eventId'))::uuid;
 RETURN jsonb_build_object('schemaVersion',2,'environment','production','requestId',p_request,'anchorVisitId',p_visit,'issueRequestId',p_issue,'snapshotSha256',p_hash,'intent',jsonb_build_object('reference','PETATOE-'||ref,'executionDate',day::text,'branchId','1','clientId',customer::text,'storeId',dst::text,'sourceId',src::text,'routeName',btrim(route_name),'gross',to_char(gross_total,'FM999999999999990.00'),'net',to_char(net_total,'FM999999999999990.00'),'vat',to_char(gross_total-net_total,'FM999999999999990.00'),'lines',lines),'paymentEvents',jsonb_build_array(jsonb_build_object('paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',day::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(gross_total,'FM999999999999990.00'))));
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
END $function$;
