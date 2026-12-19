-- P09.25G: invoice dated at actual creation; execution/receipt dates stay immutable.
-- No previous multi-service plans exist. Keep existing one-request scoped authorization.
DO $guard$ BEGIN IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE snapshot->>'roundingContract'='MULTI_SERVICE_EXACT_4DP') OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger WHERE plan#>>'{intent,roundingContract}'='MULTI_SERVICE_EXACT_4DP') OR EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_approval) THEN RAISE EXCEPTION 'P0925G_BASELINE_CHANGED'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION petatoe_p0913.multi_service_scope_safe(p_request uuid, p_visit uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_approval a
 JOIN public.daftra_integration_settings s ON s.singleton AND s.revision=a.settings_revision AND s.requested_mode='manual'
 JOIN public.installation_requests r ON r.id=a.request_id
 JOIN public.installation_execution_visits v ON v.id=a.visit_id AND v.installation_request_id=r.id
 JOIN public.installation_request_collection co ON co.installation_request_id=r.id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.user_profiles u ON u.id=a.actor_id AND u.is_active AND u.role='super_admin'
 WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.issue_date=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
 AND EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline t JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete' JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint WHERE t.branch_id=1 AND t.staff_id=3 AND t.role_id=4 AND t.settings_revision=a.settings_revision AND t.expires_at>clock_timestamp()+interval '2 minutes' AND t.observed_at>clock_timestamp()-interval '13 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb)
 AND a.execution_date=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date
 AND v.status IN ('بانتظار التأكيد','مؤكدة') AND (SELECT count(*) FROM public.installation_execution_visits x WHERE x.installation_request_id=r.id)=1
 AND r.tax_rate=15 AND r.discount_amount=0 AND r.total_services_amount>0 AND r.tax_amount=round(r.total_services_amount*.15,2) AND r.final_amount=r.total_services_amount+r.tax_amount
 AND (SELECT count(*) FROM public.installation_request_services x WHERE x.installation_request_id=r.id) BETWEEN 2 AND 20
 AND (SELECT count(*) FROM public.installation_request_services x WHERE x.installation_request_id=r.id)=(SELECT count(*) FROM public.installation_execution_visit_services x WHERE x.visit_id=v.id)
 AND r.total_services_amount=(SELECT sum(x.unit_price*x.quantity) FROM public.installation_request_services x WHERE x.installation_request_id=r.id)
 AND NOT EXISTS(SELECT 1 FROM public.installation_request_services rs WHERE rs.installation_request_id=r.id AND
  (rs.quantity NOT BETWEEN 1 AND 999999 OR rs.quantity<>trunc(rs.quantity) OR rs.unit_price<=0 OR rs.unit_price<>round(rs.unit_price,2)
   OR NOT EXISTS(SELECT 1 FROM public.installation_execution_visit_services vs WHERE vs.visit_id=v.id AND vs.request_service_id=rs.id AND vs.scheduled_quantity=rs.quantity AND (vs.executed_quantity IS NULL OR vs.executed_quantity=rs.quantity))
   OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d JOIN petatoe_p0913.unit_catalog_observation uo ON uo.product_id=d.daftra_id WHERE d.kind='item' AND d.crm_id=rs.service_type_id AND d.branch_id=1 AND d.crm_active
   AND d.observation->'production_review' @> '{"track_stock":false,"type":2,"catalog_verified":true,"tax1":1,"vat_rate":15,"tax_included":true,"price_authority":"crm_executed_appointment","tracking_type":"quantity_only"}'::jsonb AND uo.observation='no_factor_returned' AND petatoe_p0913.approved_base_unit(d.daftra_id) IS NULL)))
 AND co.collection_status='محصل بالكامل' AND co.amount_collected=r.final_amount AND nullif(btrim(co.invoice_number),'') IS NULL
 AND (co.collected_at AT TIME ZONE 'Asia/Riyadh')::date=a.execution_date
 AND co.payment_method='تحويل بنكي' AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review pr WHERE pr.local_method=co.payment_method AND (pr.remote_method IS DISTINCT FROM 'bank' OR pr.treasury_id IS DISTINCT FROM 2::bigint))
 AND (SELECT count(*) FROM public.installation_collection_receipt_evidence e WHERE e.request_id=r.id)=1
 AND EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=r.id AND e.anchor_visit_id=v.id AND e.visit_ids=ARRAY[v.id] AND e.amount=co.amount_collected AND e.payment_method=co.payment_method AND e.collected_at=co.collected_at))
$function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.build_expanded_plan(p_issue uuid, p_request uuid, p_visit uuid, p_visits uuid[], s jsonb, p_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE x jsonb; c record; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; src bigint; dst bigint; route_name text; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid; unit_basis jsonb; stock boolean; multi boolean; issue_day date; amounts jsonb;
BEGIN
 IF p_hash IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR s->>'planSchemaVersion' IS DISTINCT FROM '2' OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR (s->>'requestDiscount')::numeric IS DISTINCT FROM 0::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 20 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')<>1 THEN RAISE EXCEPTION 'P0919F_PLAN_HOLD'; END IF;
 day:=(s->>'executionDate')::date;
 multi:=s->>'roundingContract' IS NOT DISTINCT FROM 'MULTI_SERVICE_EXACT_4DP';
 IF s ? 'roundingContract' OR s ? 'issueDate' THEN issue_day:=(s->>'issueDate')::date;IF NOT multi OR issue_day IS NULL OR issue_day<>day+1 OR date_trunc('month',issue_day::timestamp)<>date_trunc('month',day::timestamp) OR jsonb_array_length(s->'lines') NOT BETWEEN 2 AND 20 OR cardinality(p_visits)<>1 THEN RAISE EXCEPTION 'P0925F_PLAN_DATES_HOLD';END IF;END IF;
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
 IF NOT multi AND round(gross_unit*qty/1.15,2)<>net_unit*qty THEN RAISE EXCEPTION 'P0919F_ROUNDING'; END IF;
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00'),'netUnit',to_char(net_unit,'FM999999999999990.00'),'stock',stock,'expectedType',c.review->>'type','approvedUnitBasis',unit_basis));
 END LOOP;
 IF multi THEN amounts:=petatoe_p0913.multi_service_amounts(lines);lines:=amounts->'lines';gross_total:=(amounts->>'gross')::numeric;IF net_total IS DISTINCT FROM (amounts->>'net')::numeric THEN RAISE EXCEPTION 'P0925F_PLAN_TOTAL';END IF;END IF;
 receipt:=s->'receipts'->0;
 IF multi AND receipt->>'paymentMethod' IS DISTINCT FROM 'تحويل بنكي' THEN RAISE EXCEPTION 'P0925F_PAYMENT_HOLD';END IF;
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
 RETURN jsonb_build_object('schemaVersion',2,'environment','production','requestId',p_request,'anchorVisitId',p_visit,'issueRequestId',p_issue,'snapshotSha256',p_hash,'intent',jsonb_build_object('reference','PETATOE-'||ref,'executionDate',day::text,'branchId','1','clientId',customer::text,'storeId',dst::text,'sourceId',src::text,'routeName',btrim(route_name),'gross',to_char(gross_total,'FM999999999999990.00'),'net',to_char(net_total,'FM999999999999990.00'),'vat',to_char(gross_total-net_total,'FM999999999999990.00'),'lines',lines)||CASE WHEN multi THEN jsonb_build_object('roundingContract','MULTI_SERVICE_EXACT_4DP','issueDate',issue_day::text,'invoiceDate',issue_day::text) ELSE '{}'::jsonb END,'paymentEvents',jsonb_build_array(jsonb_build_object('paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',day::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(gross_total,'FM999999999999990.00'))));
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
 IF p_proof->'stockNotRequired'='false'::jsonb THEN
  PERFORM petatoe_p0913.record_inventory_finalization(q.id,l.id,l.plan,p_proof);
 END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'complete');
 UPDATE public.daftra_invoice_issue_requests SET status='complete' WHERE id=q.id AND status='awaiting_issue';
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_FINALIZE_QUEUE_HOLD'; END IF;
 DELETE FROM petatoe_p0913.local_finalize_permit WHERE tx=pg_current_xact_id();
 RETURN jsonb_build_object('state','complete','localInvoiceId',local_id,'remoteId',p_remote_invoice,'replay',false,'dispatchAllowed',false);
END $function$;
