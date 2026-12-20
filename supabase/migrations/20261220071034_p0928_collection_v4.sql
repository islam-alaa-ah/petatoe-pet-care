-- P09.28 collection V4: exact receipts and receivables, no release activation.
DO $guard$ BEGIN IF EXISTS(SELECT 1 FROM petatoe_p0913.expanded_dispatch_activation WHERE enabled) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger WHERE state IN ('reserved','sent_unknown','hold','remote_verified')) THEN RAISE EXCEPTION 'P0928_ACTIVE_SCOPE_HOLD';END IF;END $guard$;
ALTER TABLE petatoe_p12.finalization_evidence ALTER COLUMN remote_payment DROP NOT NULL, ALTER COLUMN payment_journal DROP NOT NULL;
ALTER TABLE petatoe_p12.finalization_evidence ADD CONSTRAINT p0928_payment_columns_contract CHECK ((executed_by='p0928_collection_v4' AND remote_payment IS NULL AND payment_journal IS NULL) OR (executed_by<>'p0928_collection_v4' AND remote_payment IS NOT NULL AND payment_journal IS NOT NULL));
CREATE TABLE petatoe_p0913.collection_finalization(
 issue uuid PRIMARY KEY REFERENCES petatoe_p12.finalization_evidence(issue),
 gross numeric(14,2) NOT NULL CHECK(gross>0),collected numeric(14,2) NOT NULL CHECK(collected>=0),outstanding numeric(14,2) NOT NULL CHECK(outstanding>=0),
 payment_count integer NOT NULL CHECK(payment_count BETWEEN 0 AND 20),
 CHECK(gross=collected+outstanding)
);
CREATE TABLE petatoe_p0913.collection_payment_evidence(
 issue uuid NOT NULL REFERENCES petatoe_p0913.collection_finalization(issue),
 event_id bigint PRIMARY KEY CHECK(event_id>0),
 payment_intent uuid NOT NULL UNIQUE,remote_payment bigint NOT NULL UNIQUE CHECK(remote_payment>0),payment_journal bigint NOT NULL UNIQUE CHECK(payment_journal>0),
 proof jsonb NOT NULL CHECK(jsonb_typeof(proof)='object')
);
ALTER TABLE petatoe_p0913.collection_finalization ENABLE ROW LEVEL SECURITY;
ALTER TABLE petatoe_p0913.collection_payment_evidence ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.collection_finalization,petatoe_p0913.collection_payment_evidence FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.build_collection_plan(p_issue uuid,p_request uuid,p_visit uuid,p_visits uuid[],s jsonb,p_hash text)
 RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO '' AS $collection$
DECLARE x jsonb; c record; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; src bigint; dst bigint; route_name text; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid; unit_basis jsonb; stock boolean; issue_day date; amounts jsonb; discount numeric; gross numeric; net numeric; paid numeric:=0; pay_date date; payments jsonb:='[]'; receipt_ids jsonb; seen bigint[]:='{}';
BEGIN
 IF p_hash IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR s->>'planSchemaVersion' IS DISTINCT FROM '2' OR s->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 20 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')>20 THEN RAISE EXCEPTION 'P0928_COLLECTION_PLAN_HOLD';END IF;
 day:=(s->>'executionDate')::date;issue_day:=(s->>'issueDate')::date;
 IF day IS NULL OR issue_day IS NULL OR issue_day<day OR date_trunc('month',issue_day::timestamp)<>date_trunc('month',day::timestamp) THEN RAISE EXCEPTION 'P0928_COLLECTION_DATE_HOLD';END IF;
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
 
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00'),'netUnit',to_char(net_unit,'FM999999999999990.00'),'stock',stock,'expectedType',c.review->>'type','approvedUnitBasis',unit_basis));
 END LOOP;
 amounts:=petatoe_p0913.expanded_paid_amounts(lines);lines:=amounts->'lines';gross_total:=(amounts->>'gross')::numeric;
 IF net_total IS DISTINCT FROM (amounts->>'net')::numeric THEN RAISE EXCEPTION 'P0928_COLLECTION_BASE_HOLD';END IF;
 discount:=(s->>'requestDiscount')::numeric;gross:=gross_total-discount;net:=round(gross/1.15,2);
 IF discount IS NULL OR discount<0 OR discount<>round(discount,2) OR gross<=0 OR net<=0 OR gross-net<=0 OR gross-net<>round(net*.15,2) OR gross IS DISTINCT FROM (s->>'gross')::numeric OR net IS DISTINCT FROM (s->>'net')::numeric THEN RAISE EXCEPTION 'P0928_COLLECTION_TOTAL_HOLD';END IF;
 FOR receipt IN SELECT value FROM jsonb_array_elements(s->'receipts') ORDER BY (value->>'eventId')::bigint LOOP
  IF coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]{0,14}$' OR (receipt->>'eventId')::bigint=ANY(seen) OR jsonb_typeof(receipt->'visitIds') IS DISTINCT FROM 'array' OR jsonb_array_length(receipt->'visitIds')=0 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(receipt->'visitIds') AS a(vid) WHERE NOT(a.vid::uuid=ANY(ids))) THEN RAISE EXCEPTION 'P0928_COLLECTION_EVENT_HOLD';END IF;
  seen:=array_append(seen,(receipt->>'eventId')::bigint);qty:=(receipt->>'amount')::numeric;pay_date:=((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date;
  IF qty IS NULL OR qty<=0 OR qty<>round(qty,2) OR pay_date IS NULL OR pay_date<day OR pay_date>issue_day THEN RAISE EXCEPTION 'P0928_COLLECTION_EVENT_AMOUNT_DATE_HOLD';END IF;
  IF receipt->>'paymentMethod'='تحويل بنكي' THEN
   IF EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='تحويل بنكي' AND (r.remote_method IS DISTINCT FROM 'bank' OR r.treasury_id IS DISTINCT FROM 2::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_CONFLICT';END IF;
   pr.remote_method:='bank';pr.treasury_id:=2;
  ELSIF receipt->>'paymentMethod'='نقدي' THEN
   IF EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='نقدي' AND (r.remote_method IS DISTINCT FROM 'cash' OR r.treasury_id IS DISTINCT FROM 1::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_CONFLICT';END IF;
   pr.remote_method:='cash';pr.treasury_id:=1;
  ELSE
   IF receipt->>'paymentMethod'='بطاقة / شبكة' AND EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='بطاقة / شبكة' AND (r.remote_method IS DISTINCT FROM 'manual_payment_20' OR r.treasury_id IS DISTINCT FROM 2::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_CONFLICT';END IF;
   SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=CASE WHEN receipt->>'paymentMethod'='بطاقة / شبكة' THEN 'بطاقة' ELSE receipt->>'paymentMethod' END;
   IF pr.remote_method IS DISTINCT FROM 'manual_payment_20' OR pr.treasury_id IS DISTINCT FROM 2::bigint THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_HOLD';END IF;
  END IF;
  paid:=paid+qty;pay:=md5('p090607e:payment:'||p_issue::text||':'||(receipt->>'eventId'))::uuid;
  payments:=payments||jsonb_build_array(jsonb_build_object('eventId',receipt->>'eventId','paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',pay_date::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(qty,'FM999999999999990.00')));
 END LOOP;
 SELECT coalesce(jsonb_agg((a.value->>'eventId')::bigint ORDER BY (a.value->>'eventId')::bigint),'[]'::jsonb) INTO receipt_ids FROM jsonb_array_elements(s->'receipts') AS a(value);
 IF receipt_ids IS DISTINCT FROM s->'receiptEventIds' OR paid>gross OR paid IS DISTINCT FROM (s->>'cumulativeCollectionInformational')::numeric THEN RAISE EXCEPTION 'P0928_COLLECTION_EVIDENCE_TOTAL_HOLD';END IF;
 ref:=encode(sha256(convert_to(array_to_string(ids,','),'UTF8')),'hex');
 RETURN jsonb_build_object('schemaVersion',2,'environment','production','requestId',p_request,'anchorVisitId',p_visit,'issueRequestId',p_issue,'snapshotSha256',p_hash,'intent',jsonb_build_object('roundingContract','EXPANDED_COLLECTION_V4','reference','PETATOE-'||ref,'executionDate',day::text,'issueDate',issue_day::text,'invoiceDate',issue_day::text,'branchId','1','clientId',customer::text,'storeId',dst::text,'sourceId',src::text,'routeName',btrim(route_name),'gross',to_char(gross,'FM999999999999990.00'),'net',to_char(net,'FM999999999999990.00'),'vat',to_char(gross-net,'FM999999999999990.00'),'grossBeforeDiscount',to_char(gross_total,'FM999999999999990.00'),'netBeforeDiscount',to_char(net_total,'FM999999999999990.00'),'vatBeforeDiscount',to_char(gross_total-net_total,'FM999999999999990.00'),'discountKind','fixed_gross_amount','headerDiscount',to_char(discount,'FM999999999999990.00'),'collected',to_char(paid,'FM999999999999990.00'),'outstanding',to_char(gross-paid,'FM999999999999990.00'),'lines',lines),'paymentEvents',payments);
END $collection$;
REVOKE ALL ON FUNCTION petatoe_p0913.build_collection_plan(uuid,uuid,uuid,uuid[],jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.collection_proof_matches(p_plan jsonb,p_proof jsonb)
 RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $proof$
DECLARE ev jsonb; ps jsonb; x jsonb; expected jsonb; paid numeric; total numeric; j bigint; n integer;
BEGIN
 ev:=p_plan->'paymentEvents';ps:=p_proof->'payments';
 IF p_plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR p_plan->>'schemaVersion' IS DISTINCT FROM '2' OR jsonb_typeof(ev) IS DISTINCT FROM 'array' OR jsonb_typeof(ps) IS DISTINCT FROM 'array' OR jsonb_array_length(ev)>20 OR jsonb_array_length(ev)<>jsonb_array_length(ps) OR coalesce(p_proof->>'invoiceJournal','') !~ '^[1-9][0-9]{0,14}$' OR jsonb_typeof(p_proof->'invoiceJournal') IS DISTINCT FROM 'number' OR p_proof ? 'remotePayment' OR p_proof ? 'paymentJournal' OR p_proof->>'collected' IS DISTINCT FROM p_plan#>>'{intent,collected}' OR p_proof->>'outstanding' IS DISTINCT FROM p_plan#>>'{intent,outstanding}' THEN RETURN false;END IF;
 j:=(p_proof->>'invoiceJournal')::bigint;paid:=0;total:=(p_plan#>>'{intent,gross}')::numeric;
 FOR n IN 0..jsonb_array_length(ev)-1 LOOP
  x:=ps->n;expected:=ev->n;
  IF jsonb_typeof(x) IS DISTINCT FROM 'object' OR (x-'remotePayment'-'paymentJournal') IS DISTINCT FROM expected OR jsonb_typeof(x->'remotePayment') IS DISTINCT FROM 'number' OR jsonb_typeof(x->'paymentJournal') IS DISTINCT FROM 'number' OR coalesce(x->>'remotePayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(x->>'paymentJournal','') !~ '^[1-9][0-9]{0,14}$' OR (x->>'paymentJournal')::bigint=j OR coalesce(expected->>'eventId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(expected->>'amount','') !~ '^[0-9]{1,12}\.[0-9]{2}$' OR (expected->>'amount')::numeric<=0 THEN RETURN false;END IF;
  paid:=paid+(expected->>'amount')::numeric;
 END LOOP;
 IF (SELECT count(DISTINCT a.value->>'remotePayment') FROM jsonb_array_elements(ps) AS a(value))<>jsonb_array_length(ps) OR (SELECT count(DISTINCT a.value->>'paymentJournal') FROM jsonb_array_elements(ps) AS a(value))<>jsonb_array_length(ps) OR (SELECT count(DISTINCT a.value->>'eventId') FROM jsonb_array_elements(ev) AS a(value))<>jsonb_array_length(ev) OR (SELECT count(DISTINCT a.value->>'paymentIntentId') FROM jsonb_array_elements(ev) AS a(value))<>jsonb_array_length(ev) THEN RETURN false;END IF;
 RETURN coalesce(paid=(p_plan#>>'{intent,collected}')::numeric AND total-paid=(p_plan#>>'{intent,outstanding}')::numeric AND paid BETWEEN 0 AND total,false);
EXCEPTION WHEN OTHERS THEN RETURN false;
END $proof$;
REVOKE ALL ON FUNCTION petatoe_p0913.collection_proof_matches(jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.finalize_verified_collection(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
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
END $function$;
REVOKE ALL ON FUNCTION petatoe_p0913.finalize_verified_collection(uuid,uuid,uuid,bigint,text,bigint,text,bigint,bigint,bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.build_expanded_plan(p_issue uuid, p_request uuid, p_visit uuid, p_visits uuid[], s jsonb, p_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE x jsonb; c record; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; src bigint; dst bigint; route_name text; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid; unit_basis jsonb; stock boolean; multi boolean; general_paid boolean; issue_day date; amounts jsonb;
BEGIN
 IF s->>'roundingContract'='EXPANDED_COLLECTION_V4' THEN RETURN petatoe_p0913.build_collection_plan(p_issue,p_request,p_visit,p_visits,s,p_hash);END IF;
 IF p_hash IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR s->>'planSchemaVersion' IS DISTINCT FROM '2' OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR (s->>'requestDiscount')::numeric IS DISTINCT FROM 0::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 20 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')<>1 THEN RAISE EXCEPTION 'P0919F_PLAN_HOLD'; END IF;
 day:=(s->>'executionDate')::date;
 general_paid:=s->>'roundingContract' IS NOT DISTINCT FROM 'EXPANDED_PAID_EXACT_4DP';
 multi:=s->>'roundingContract' IS NOT DISTINCT FROM 'MULTI_SERVICE_EXACT_4DP' OR general_paid;
 IF s ? 'roundingContract' OR s ? 'issueDate' THEN issue_day:=(s->>'issueDate')::date;IF NOT multi OR issue_day IS NULL OR day IS NULL OR issue_day<day OR date_trunc('month',issue_day::timestamp)<>date_trunc('month',day::timestamp) OR (NOT general_paid AND (jsonb_array_length(s->'lines') NOT BETWEEN 2 AND 20 OR cardinality(p_visits)<>1)) THEN RAISE EXCEPTION 'P0925F_PLAN_DATES_HOLD';END IF;END IF;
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
 IF multi THEN amounts:=CASE WHEN general_paid THEN petatoe_p0913.expanded_paid_amounts(lines) ELSE petatoe_p0913.multi_service_amounts(lines) END;lines:=amounts->'lines';gross_total:=(amounts->>'gross')::numeric;IF net_total IS DISTINCT FROM (amounts->>'net')::numeric THEN RAISE EXCEPTION 'P0925F_PLAN_TOTAL';END IF;END IF;
 receipt:=s->'receipts'->0;
 IF multi AND NOT general_paid AND receipt->>'paymentMethod' IS DISTINCT FROM 'تحويل بنكي' THEN RAISE EXCEPTION 'P0925F_PAYMENT_HOLD';END IF;
 -- P09.25: explicit bank route only for non-stock service plans. The route was
 -- independently verified from active gateway 3 / treasury 2 / posted bank receipts.
 -- This is a contract change, not authorization to open the expanded dispatch gate.
 IF receipt->>'paymentMethod'='تحويل بنكي' THEN
  IF NOT general_paid AND EXISTS(SELECT 1 FROM jsonb_array_elements(lines) j WHERE j->'stock' IS DISTINCT FROM 'false'::jsonb OR j->>'expectedType' IS DISTINCT FROM '2') THEN RAISE EXCEPTION 'P0925_BANK_SERVICE_ONLY_HOLD'; END IF;
  IF EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='تحويل بنكي' AND (r.remote_method IS DISTINCT FROM 'bank' OR r.treasury_id IS DISTINCT FROM 2::bigint)) THEN RAISE EXCEPTION 'P0925_BANK_ROUTE_CONFLICT'; END IF;
  pr.remote_method:='bank'; pr.treasury_id:=2;
 ELSE
  SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=receipt->>'paymentMethod';
  IF pr.remote_method IS DISTINCT FROM 'manual_payment_20' THEN RAISE EXCEPTION 'P0919F_PAYMENT_ROUTE'; END IF;
 END IF;
 IF pr.treasury_id IS DISTINCT FROM 2::bigint OR net_total IS DISTINCT FROM (s->>'net')::numeric OR gross_total IS DISTINCT FROM (s->>'gross')::numeric OR gross_total IS DISTINCT FROM (receipt->>'amount')::numeric OR gross_total-net_total<>round(net_total*.15,2) OR ((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day OR coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]*$' THEN RAISE EXCEPTION 'P0919F_FINANCIAL_TOTAL'; END IF;
 ref:=encode(sha256(convert_to(array_to_string(ids,','),'UTF8')),'hex');pay:=md5('p090607e:payment:'||p_issue::text||':'||(receipt->>'eventId'))::uuid;
 RETURN jsonb_build_object('schemaVersion',2,'environment','production','requestId',p_request,'anchorVisitId',p_visit,'issueRequestId',p_issue,'snapshotSha256',p_hash,'intent',jsonb_build_object('reference','PETATOE-'||ref,'executionDate',day::text,'branchId','1','clientId',customer::text,'storeId',dst::text,'sourceId',src::text,'routeName',btrim(route_name),'gross',to_char(gross_total,'FM999999999999990.00'),'net',to_char(net_total,'FM999999999999990.00'),'vat',to_char(gross_total-net_total,'FM999999999999990.00'),'lines',lines)||CASE WHEN multi THEN jsonb_build_object('roundingContract',s->>'roundingContract','issueDate',issue_day::text,'invoiceDate',issue_day::text) ELSE '{}'::jsonb END,'paymentEvents',jsonb_build_array(jsonb_build_object('paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',day::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(gross_total,'FM999999999999990.00'))));
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_general_issue_request(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); ready jsonb; plan jsonb; s public.daftra_integration_settings%ROWTYPE; r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; prior public.daftra_invoice_issue_requests%ROWTYPE;
 ids uuid[]; after_ids uuid[]; review jsonb; intent_data jsonb; frozen jsonb; line_data jsonb; receipts jsonb; f record; req_id uuid; day date; cname text; collected numeric; multi_issue_date date; expanded_issue_date date; op_key text:=nullif(btrim(p_operation_key),'');
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=uid AND p.is_active AND p.role='super_admin') OR NOT coalesce(public.has_screen_permission('installationCompletion','edit'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','view'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','add'),false) THEN RAISE EXCEPTION 'P090607B_DENIED' USING ERRCODE='42501'; END IF;
 IF p_request IS NULL OR p_visit IS NULL OR op_key IS NULL OR length(op_key)>200 OR p_remaining_action IS DISTINCT FROM 'completed' OR p_expected_scope_sha256 IS NULL OR p_expected_scope_sha256 !~ '^[0-9a-f]{64}$' OR current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P090607B_INVALID_HANDOFF' USING ERRCODE='22023'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_expected_revision OR NOT ((s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled FOR SHARE)) OR petatoe_p0913.controlled_scope_allowed(uid,p_request,p_visit,p_expected_revision,p_expected_scope_sha256)) THEN RAISE EXCEPTION 'P090607B_HANDOFF_NOT_ACTIVATED' USING ERRCODE='55000'; END IF;
 IF op_key IS DISTINCT FROM ('p0913:'||p_expected_scope_sha256) OR p_schedule IS NOT NULL OR length(coalesce(p_notes,''))>4000 THEN RAISE EXCEPTION 'P090607C_UNSUPPORTED_INPUT' USING ERRCODE='22023'; END IF;

 IF coalesce(cardinality(p_expected_visit_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_expected_visit_ids,NULL::uuid) IS NOT NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'P090607B_INVALID_INPUT' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P090607B_INVALID_LINES' USING ERRCODE='22023'; END IF;
 SELECT array_agg(x ORDER BY x) INTO ids FROM unnest(p_expected_visit_ids) x;
 intent_data:=jsonb_build_object('requestId',p_request,'visitId',p_visit,'visitIds',ids,'revision',p_expected_revision,'scopeSha256',p_expected_scope_sha256,'lines',p_lines,'remainingAction',p_remaining_action,'schedule',p_schedule,'notes',p_notes);
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P090607B_REQUEST_BUSY' USING ERRCODE='55P03'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended(uid::text||':'||op_key,0)) THEN RAISE EXCEPTION 'P090607B_OPERATION_BUSY' USING ERRCODE='55P03'; END IF;
 SELECT * INTO prior FROM public.daftra_invoice_issue_requests WHERE actor_id=uid AND operation_key=op_key;
 IF FOUND THEN
  IF prior.intent IS DISTINCT FROM intent_data OR prior.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(prior.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P090607B_REPLAY_CONFLICT'; END IF;
  RETURN jsonb_build_object('id',prior.id,'replay',true,'dispatchAllowed',false);
 END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 PERFORM 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) ORDER BY x.id FOR UPDATE;
 review:=public.daftra_p09_review_issue_handoff(p_request,p_visit,ids,p_lines);
 IF review->'scopeReady' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'P090607B_SCOPE_HOLD: %',review->'blockers'; END IF;

 IF review->>'scopeSha256' IS DISTINCT FROM p_expected_scope_sha256 THEN RAISE EXCEPTION 'P090607B_SOURCE_CHANGED' USING ERRCODE='40001'; END IF;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 SELECT a.issue_date INTO multi_issue_date FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=uid AND a.settings_revision=s.revision AND a.execution_date=day AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.multi_service_scope_safe(p_request,p_visit);
 SELECT (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date INTO expanded_issue_date FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(s.revision) AND day<= (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh'));
 IF day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND multi_issue_date IS NULL AND expanded_issue_date IS NULL THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request) THEN RAISE EXCEPTION 'P0913_EXISTING_FINANCIAL_SCOPE'; END IF;
 PERFORM public.reconcile_installation_collection_stage_for_completion(p_request,p_visit);
 PERFORM public.confirm_installation_actual_quantities_safe_v1(p_request,p_visit,cardinality(ids)>1,p_lines,p_remaining_action,p_schedule,p_notes,op_key);
 SELECT array_agg(x ORDER BY x) INTO after_ids FROM unnest(public.get_installation_execution_group_visit_ids(p_request,p_visit)) x;
 IF EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.installation_request_id=p_request AND NOT(x.id=ANY(ids)) AND x.status NOT IN ('مؤكدة','ملغاة')) THEN RAISE EXCEPTION 'P090607B_UNEXPECTED_REMAINING_VISIT'; END IF;
 IF after_ids IS DISTINCT FROM ids OR EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) AND (x.status IS DISTINCT FROM 'مؤكدة' OR x.confirmed_at IS NULL)) THEN RAISE EXCEPTION 'P090607B_CONFIRMATION_SCOPE_CHANGED'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices q WHERE q.installation_request_id=p_request AND (q.installation_execution_visit_id IS NULL OR q.installation_execution_visit_id=ANY(ids)) AND q.status IS DISTINCT FROM 'ملغاة') THEN RAISE EXCEPTION 'P090607B_UNEXPECTED_LOCAL_INVOICE'; END IF;
 -- Verify that the existing confirmation routine stored exactly the submitted quantities,
 -- including zero lines, before a request is queued. No client price is accepted.
 IF EXISTS(WITH submitted AS (SELECT (x->>'requestServiceId')::uuid sid,(x->>'executedQuantity')::numeric qty FROM jsonb_array_elements(p_lines) x), actual AS (SELECT request_service_id sid,coalesce(sum(executed_quantity),0) qty FROM public.installation_execution_visit_services WHERE visit_id=ANY(ids) GROUP BY request_service_id) SELECT 1 FROM submitted a FULL JOIN actual b USING(sid) WHERE coalesce(a.qty,0) IS DISTINCT FROM coalesce(b.qty,0)) THEN RAISE EXCEPTION 'P090607B_CONFIRMED_QUANTITY_MISMATCH'; END IF;
 IF EXISTS(SELECT 1 FROM public.installation_execution_visit_services x WHERE x.visit_id=ANY(ids) AND x.executed_quantity IS NULL) THEN RAISE EXCEPTION 'P090607B_QUANTITY_NOT_FINAL'; END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request;
 SELECT coalesce(jsonb_agg(jsonb_build_object('serviceId',q.request_service_id,'typeId',rs.service_type_id,'name',coalesce(st.name,''),'quantity',q.qty,'unitPrice',rs.unit_price) ORDER BY q.request_service_id),'[]'::jsonb) INTO line_data FROM (SELECT vs.request_service_id,sum(vs.executed_quantity) qty FROM public.installation_execution_visit_services vs WHERE vs.visit_id=ANY(ids) GROUP BY vs.request_service_id HAVING sum(vs.executed_quantity)>0) q JOIN public.installation_request_services rs ON rs.id=q.request_service_id AND rs.installation_request_id=p_request LEFT JOIN public.installation_service_types st ON st.id=rs.service_type_id;
 IF jsonb_array_length(line_data) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P090607B_EMPTY_CONFIRMED_LINES'; END IF;
 SELECT * INTO STRICT f FROM public.get_installation_execution_group_invoice_financials(p_request,p_visit);
 IF f.invoice_amount IS NULL OR f.final_amount_including_tax IS NULL OR f.invoice_amount<0 OR f.final_amount_including_tax<f.invoice_amount THEN RAISE EXCEPTION 'P090607B_FINANCIAL_TOTAL_INVALID'; END IF;
 SELECT coalesce(c.customer_name,'') INTO cname FROM public.customers c WHERE c.id=r.customer_id;
 SELECT c.amount_collected INTO collected FROM public.installation_request_collection c WHERE c.installation_request_id=p_request;
 SELECT coalesce(jsonb_agg(jsonb_build_object('eventId',e.event_id,'amount',e.amount,'paymentMethod',e.payment_method,'collectedAt',e.collected_at,'visitIds',e.visit_ids) ORDER BY e.event_id),'[]'::jsonb) INTO receipts FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request AND cardinality(e.visit_ids)>0 AND e.visit_ids<@ids;
 IF multi_issue_date IS NOT NULL AND expanded_issue_date IS NULL THEN
  IF petatoe_p0913.reviewed_multi_receipt(p_request,p_visit) IS NULL THEN RAISE EXCEPTION 'P0925H_RECEIPT_HOLD'; END IF;
  receipts:=jsonb_build_array(petatoe_p0913.reviewed_multi_receipt(p_request,p_visit));
 END IF;
 frozen:=jsonb_build_object('requestNumber',r.request_number,'customerId',r.customer_id,'customerName',coalesce(cname,''),'executionDate',day,'teamId',v.installation_team_id,'visitCount',cardinality(ids),'lines',line_data,'net',f.invoice_amount,'gross',f.final_amount_including_tax,'taxRate',r.tax_rate,'requestDiscount',r.discount_amount,'priceBasis','stored_petatoe_unit_price_requires_remote_mapping','cumulativeCollectionInformational',collected,'receiptEventIds',(SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY (x->>'eventId')::bigint),'[]'::jsonb) FROM jsonb_array_elements(receipts) x),'receipts',receipts,'financialApproved',false,'scopeSha256',p_expected_scope_sha256,'modeRevision',s.revision);
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2) THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.service_only AND (petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR (multi_issue_date IS NOT NULL AND petatoe_p0913.multi_service_scope_safe(p_request,p_visit)))) AND NOT petatoe_p0913.expanded_dispatch_active(s.revision) THEN RAISE EXCEPTION 'P0919F_EXPANDED_DISABLED'; END IF;
  frozen:=frozen||jsonb_build_object('planSchemaVersion',2);
  IF expanded_issue_date IS NOT NULL THEN frozen:=frozen||jsonb_build_object('roundingContract','EXPANDED_COLLECTION_V4','issueDate',expanded_issue_date); END IF;
  IF multi_issue_date IS NOT NULL AND expanded_issue_date IS NULL THEN IF NOT petatoe_p0913.multi_service_scope_safe(p_request,p_visit) THEN RAISE EXCEPTION 'P0925F_MULTI_SCOPE_HOLD';END IF; frozen:=frozen||jsonb_build_object('roundingContract','MULTI_SERVICE_EXACT_4DP','issueDate',multi_issue_date); END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=3) THEN
  frozen:=frozen||jsonb_build_object('planSchemaVersion',3,'discountType',r.discount_type,'discountValue',r.discount_value);
 END IF;
 INSERT INTO public.daftra_invoice_issue_requests(request_id,anchor_visit_id,visit_ids,actor_id,operation_key,intent,snapshot,snapshot_sha256) VALUES(p_request,p_visit,ids,uid,op_key,intent_data,frozen,encode(sha256(convert_to(frozen::text,'UTF8')),'hex')) RETURNING id INTO req_id;
 INSERT INTO public.daftra_invoice_issue_request_visits(visit_id,issue_request_id) SELECT x,req_id FROM unnest(ids) x;
 ready:=petatoe_p0913.read_issue(req_id);
 IF (ready @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR coalesce((ready->>'lineCount')::int,0)<1 OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 -- Any failed financial contract rolls back confirmation, receipt reconciliation and queue insertion together.
 plan:=petatoe_p0913.build_paid_service_plan(req_id);
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.actor_id=uid AND c.scope_sha256=p_expected_scope_sha256 AND c.service_only) AND (plan->>'schemaVersion' IS DISTINCT FROM '2' OR (multi_issue_date IS NULL AND jsonb_array_length(plan->'intent'->'lines')<>1) OR (multi_issue_date IS NOT NULL AND (plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'MULTI_SERVICE_EXACT_4DP' OR plan#>>'{intent,issueDate}' IS DISTINCT FROM multi_issue_date::text)) OR EXISTS(SELECT 1 FROM jsonb_array_elements(plan->'intent'->'lines') x WHERE x->'stock' IS DISTINCT FROM 'false'::jsonb OR x->>'expectedType' IS DISTINCT FROM '2')) THEN RAISE EXCEPTION 'P0925_SERVICE_PLAN_HOLD'; END IF;
 IF plan->>'issueRequestId' IS DISTINCT FROM req_id::text OR plan->>'requestId' IS DISTINCT FROM p_request::text OR plan->>'snapshotSha256' IS DISTINCT FROM encode(sha256(convert_to(frozen::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_PLAN_INTEGRITY'; END IF;
 RETURN jsonb_build_object('id',req_id,'replay',false,'dispatchAllowed',false,'planPrepared',true);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.read_issue(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE;
s public.daftra_integration_settings%ROWTYPE;
members uuid[]; canonical uuid[]; group_ids uuid[]; plan jsonb; f record;
client_count bigint; client_id bigint; source_count bigint; source_id bigint;
line_count bigint; matched_count bigint; receipts jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','NOT_FOUND','dispatchAllowed',false); END IF;
 IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN
 RETURN jsonb_build_object('status','SNAPSHOT_HOLD','dispatchAllowed',false); END IF;
 SELECT array_agg(v.visit_id ORDER BY v.visit_id) INTO members FROM public.daftra_invoice_issue_request_visits v WHERE v.issue_request_id=q.id;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO canonical FROM unnest(q.visit_ids) v;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO group_ids FROM unnest(public.get_installation_execution_group_visit_ids(q.request_id,q.anchor_visit_id)) v;
 IF cardinality(canonical) IS DISTINCT FROM cardinality(q.visit_ids) OR canonical IS DISTINCT FROM members OR canonical IS DISTINCT FROM group_ids OR NOT(q.anchor_visit_id=ANY(canonical)) THEN RETURN jsonb_build_object('status','MEMBERSHIP_HOLD','dispatchAllowed',false); END IF;
 IF (SELECT count(*) FROM public.installation_execution_visits v WHERE v.id=ANY(canonical) AND v.installation_request_id=q.request_id AND v.status='مؤكدة' AND v.confirmed_at IS NOT NULL AND (v.completed_at AT TIME ZONE 'Asia/Riyadh')::date=(q.snapshot->>'executionDate')::date AND v.installation_team_id=(q.snapshot->>'teamId')::uuid) IS DISTINCT FROM cardinality(canonical)::bigint THEN RETURN jsonb_build_object('status','VISIT_HOLD','dispatchAllowed',false); END IF;
 SELECT * INTO STRICT f FROM public.get_installation_execution_group_invoice_financials(q.request_id,q.anchor_visit_id);
 SELECT count(*),min(d.daftra_id) INTO client_count,client_id FROM public.installation_requests r JOIN public.daftra_customer_links d ON d.crm_id=r.customer_id AND d.branch_id=1 WHERE r.id=q.request_id AND r.customer_id=(q.snapshot->>'customerId')::uuid;
 SELECT count(*),min(d.daftra_id) INTO source_count,source_id FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 WHERE h.installation_team_id=(q.snapshot->>'teamId')::uuid AND h.effective_from<=(q.snapshot->>'executionDate')::date AND (h.effective_to IS NULL OR h.effective_to>=(q.snapshot->>'executionDate')::date);
 SELECT count(*),count(*) FILTER (WHERE (SELECT count(*) FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(l->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active AND d.daftra_id>0)=1) INTO line_count,matched_count FROM jsonb_array_elements(q.snapshot->'lines') l;
 SELECT coalesce(jsonb_agg(jsonb_build_object('eventId',e.event_id,'amount',e.amount,'paymentMethod',e.payment_method,'collectedAt',e.collected_at,'visitIds',e.visit_ids) ORDER BY e.event_id),'[]'::jsonb) INTO receipts FROM public.installation_collection_receipt_evidence e WHERE e.request_id=q.request_id AND cardinality(e.visit_ids)>0 AND e.visit_ids<@canonical;
 IF q.snapshot->>'roundingContract'='MULTI_SERVICE_EXACT_4DP' THEN
  IF petatoe_p0913.reviewed_multi_receipt(q.request_id,q.anchor_visit_id) IS NULL THEN RETURN jsonb_build_object('status','RECEIPT_HOLD','dispatchAllowed',false); END IF;
  receipts:=jsonb_build_array(petatoe_p0913.reviewed_multi_receipt(q.request_id,q.anchor_visit_id));
 END IF;
 IF q.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4' AND (NOT EXISTS(SELECT 1 FROM public.installation_request_collection c WHERE c.installation_request_id=q.request_id AND c.amount_collected IS NOT DISTINCT FROM (q.snapshot->>'cumulativeCollectionInformational')::numeric) OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=q.request_id AND (cardinality(e.visit_ids)=0 OR NOT e.visit_ids<@canonical))) THEN RETURN jsonb_build_object('status','RECEIPT_HOLD','dispatchAllowed',false);END IF;
 plan:=public.daftra_p09_internal_invoice_plan(canonical);
 RETURN jsonb_build_object('status','READ_ONLY','issueId',q.id,'queueState',q.status,'mode',s.requested_mode,'settingsRevision',s.revision,'snapshotIntegrity',true,'membershipExact',true,'clientMappingMatched',client_count=1,'sourceMappingMatched',source_count=1,'lineCount',line_count,'matchedLineCount',matched_count,'financialTotalsMatch',f.invoice_amount IS NOT DISTINCT FROM (q.snapshot->>'net')::numeric AND f.final_amount_including_tax IS NOT DISTINCT FROM (q.snapshot->>'gross')::numeric,'receiptEvidenceMatch',receipts IS NOT DISTINCT FROM q.snapshot->'receipts','ledgerReason',plan->>'reason','ledgerState',plan->>'ledgerState','ledgerRevision',plan->'ledgerRevision','localInvoiceCount',(SELECT count(*) FROM public.sales_invoices i WHERE i.installation_request_id=q.request_id AND (i.installation_execution_visit_id IS NULL OR i.installation_execution_visit_id=ANY(canonical)) AND i.status IS DISTINCT FROM 'ملغاة'),'dispatchAllowed',false,'reservationAllowed',false,'localConfirmationAllowed',false);
END
$function$;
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
 IF p_plan#>>'{intent,roundingContract}' IN ('EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4') AND p_proof->'inventoryClassificationVerified'='true'::jsonb THEN
  RETURN coalesce(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(li) x WHERE x->'stock' IS DISTINCT FROM 'false'::jsonb) AND p_proof->'stockNotRequired'='true'::jsonb AND NOT(p_proof ? 'inventoryEvidence') AND NOT(p_proof ? 'inventoryPostingVerified') AND NOT(p_proof ? 'inventoryDispatchPending') AND NOT(p_proof ? 'expandedCoverageVerified'),false);
 END IF;
 IF p_proof->'expandedCoverageVerified' IS DISTINCT FROM 'true'::jsonb OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.expanded_stock_admin_baseline b WHERE b.settings_revision=(SELECT revision FROM public.daftra_integration_settings WHERE singleton) AND b.evidence_sha256=p_proof->>'expandedCoverageSha256' AND b.observed_at<=statement_timestamp() AND b.expires_at>statement_timestamp()) THEN RETURN false; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('productId',product_id,'quantity',qty) ORDER BY product_id),'[]'::jsonb) INTO expected FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(li) x WHERE x->'stock'='true'::jsonb GROUP BY 1) d;
 IF jsonb_array_length(expected)=0 THEN RETURN coalesce(p_proof->'stockNotRequired'='true'::jsonb AND NOT(p_proof ? 'inventoryEvidence'),false); END IF;
 ev:=p_proof->'inventoryEvidence';ids:=ev->'movementIds';stock_lines:=ev->'stockLines';
 IF p_proof->'stockNotRequired' IS DISTINCT FROM 'false'::jsonb OR p_proof->'inventoryPostingVerified' IS DISTINCT FROM 'true'::jsonb OR jsonb_typeof(ev) IS DISTINCT FROM 'object' OR ev->'independentCoverageVerified' IS DISTINCT FROM 'true'::jsonb OR ev->>'branchId' IS DISTINCT FROM '1' OR ev->>'storeId' IS DISTINCT FROM p_plan#>>'{intent,storeId}' OR ev->>'remoteInvoice' IS DISTINCT FROM p_proof->>'remoteInvoice' OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockJournalId','') !~ '^[1-9][0-9]{0,14}$' OR ev->>'stockJournalId' IN (p_proof->>'invoiceJournal',p_proof->>'paymentJournal') OR coalesce(ev->>'stockCost','') !~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' OR (ev->>'stockCost')::numeric<=0 OR stock_lines IS DISTINCT FROM expected OR jsonb_typeof(ids) IS DISTINCT FROM 'array' OR jsonb_array_length(ids) NOT BETWEEN jsonb_array_length(expected) AND 100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ids) x WHERE jsonb_typeof(x) IS DISTINCT FROM 'string' OR (x#>>'{}') !~ '^[1-9][0-9]{0,14}$') OR (SELECT count(DISTINCT x) FROM jsonb_array_elements(ids) x)<>jsonb_array_length(ids) THEN RETURN false; END IF;
 RETURN true;
EXCEPTION WHEN OTHERS THEN RETURN false;
END $function$;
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
CREATE OR REPLACE FUNCTION public.daftra_p0913_execution_port(p_actor uuid, p_issue uuid, p_action text, p_revision bigint, p_operation uuid DEFAULT NULL::uuid, p_fingerprint text DEFAULT NULL::text, p_ticket uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; a boolean;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT a FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action='status' THEN RETURN jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision),'ledger',public.daftra_p09_internal_invoice_plan(q.visit_ids)); END IF;
 IF p_action='audit' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_AUDIT_INPUT'; END IF;
  e:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
  IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text OR e#>>'{plan,snapshotSha256}' IS DISTINCT FROM q.snapshot_sha256 OR e->>'ledgerState' NOT IN ('remote_verified','complete') OR e->>'remoteId' IS NULL THEN
   RETURN jsonb_build_object('reason','REMOTE_ID_NOT_VERIFIED','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'dispatchAllowed',false);
  END IF;
  RETURN jsonb_build_object('reason','AUDIT_SCOPE_READY','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'snapshot',e,'dispatchAllowed',false,
   'finalization',(SELECT jsonb_build_object('remoteInvoice',f.remote_invoice,'remotePayment',f.remote_payment,'invoiceJournal',f.invoice_journal,'paymentJournal',f.payment_journal,'electronicStatus',f.electronic_status)||CASE WHEN f.executed_by='p0928_collection_v4' THEN jsonb_build_object('collection',(SELECT jsonb_build_object('gross',c.gross,'collected',c.collected,'outstanding',c.outstanding,'paymentCount',c.payment_count,'payments',(SELECT coalesce(jsonb_agg(p.proof ORDER BY p.event_id),'[]'::jsonb) FROM petatoe_p0913.collection_payment_evidence p WHERE p.issue=f.issue)) FROM petatoe_p0913.collection_finalization c WHERE c.issue=f.issue)) ELSE '{}'::jsonb END
    FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id AND f.operation=(e->>'operationId')::uuid AND f.remote_invoice=(e->>'remoteId')::bigint AND f.approved_actor=p_actor));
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
CREATE OR REPLACE FUNCTION public.daftra_p0927_warehouse_workflow(p_actor uuid, p_issue uuid, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE p petatoe_p0913.inventory_dispatch_pending%ROWTYPE; a petatoe_p0913.warehouse_actions%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; plan jsonb; stock jsonb; ev jsonb; act uuid; kind text; issue_day date; r bigint; j bigint; movement jsonb; output jsonb;
BEGIN
 IF p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') OR p_action NOT IN ('read','request','approve','cancel','verify_dispatch','verify_transfer') OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'WAREHOUSE_AUTH_OR_INPUT' USING ERRCODE='42501'; END IF;
 SELECT * INTO p FROM petatoe_p0913.inventory_dispatch_pending WHERE issue=p_issue FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','P0927_WORKFLOW_SCOPE_HOLD'); END IF;
 SELECT e.* INTO STRICT f FROM petatoe_p12.finalization_evidence e JOIN public.daftra_invoice_issue_requests q ON q.id=e.issue AND q.status='complete' JOIN public.sales_invoices i ON i.id=e.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice WHERE e.issue=p.issue AND e.operation=p.operation AND e.remote_invoice=p.remote_invoice;
 SELECT l.plan,i.invoice_date INTO STRICT plan,issue_day FROM public.daftra_p0906_operation_ledger l JOIN public.sales_invoices i ON i.id=f.local_invoice WHERE l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice AND l.plan->>'issueRequestId'=p.issue::text AND l.plan#>>'{intent,storeId}'=p.store_id::text;
 SELECT jsonb_agg(jsonb_build_object('productId',product_id,'quantity',qty) ORDER BY product_id) INTO stock FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(plan#>'{intent,lines}') x WHERE x->'stock'='true'::jsonb GROUP BY 1) s;
 IF stock IS NULL THEN RAISE EXCEPTION 'WAREHOUSE_STOCK_SCOPE'; END IF;
 IF p_action='request' THEN
  kind:=p_payload->>'kind';ev:=p_payload->'plan';
  IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND state IN ('requested','approved')) OR kind NOT IN ('dispatch','transfer') OR jsonb_typeof(ev) IS DISTINCT FROM 'object' OR ev->>'destinationStore' IS DISTINCT FROM p.store_id::text OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'WAREHOUSE_REQUEST_HOLD'; END IF;
  IF kind='transfer' THEN
   IF coalesce(ev->>'sourceStore','') NOT IN ('1','2','3') OR ev->>'sourceStore'=p.store_id::text OR jsonb_typeof(ev->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(ev->'lines') NOT BETWEEN 1 AND 100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ev->'lines') x WHERE jsonb_typeof(x->'quantity') IS DISTINCT FROM 'number' OR coalesce(x->>'quantity','') !~ '^[1-9][0-9]{0,8}$' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(stock) s WHERE s->>'productId'=x->>'productId' AND (s->>'quantity')::numeric >= (x->>'quantity')::numeric)) OR (SELECT count(DISTINCT x->>'productId') FROM jsonb_array_elements(ev->'lines') x)<>jsonb_array_length(ev->'lines') THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_PLAN_HOLD';END IF;
  ELSIF ev ? 'lines' OR ev ? 'sourceStore' THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_PLAN_HOLD'; END IF;
  INSERT INTO petatoe_p0913.warehouse_actions(issue,kind,plan,requested_by) VALUES(p_issue,kind,ev,p_actor);
 ELSIF p_action IN ('approve','cancel','verify_transfer') THEN
  IF coalesce(p_payload->>'actionId','') !~ '^[a-f0-9-]{36}$' THEN RAISE EXCEPTION 'WAREHOUSE_ACTION_ID'; END IF;
  act:=(p_payload->>'actionId')::uuid;SELECT * INTO STRICT a FROM petatoe_p0913.warehouse_actions WHERE id=act AND issue=p_issue FOR UPDATE;
  IF p_action='approve' THEN
   IF a.state<>'requested' OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN RAISE EXCEPTION 'WAREHOUSE_APPROVE_HOLD';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='approved',approved_by=p_actor,approved_at=clock_timestamp() WHERE id=act;
  ELSIF p_action='cancel' THEN
   IF a.state<>'requested' AND NOT(a.state='approved' AND a.kind='transfer' AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c WHERE c.action_id=a.id)) THEN RAISE EXCEPTION 'WAREHOUSE_CANCEL_HOLD';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='cancelled' WHERE id=act;
  ELSE
   ev:=p_payload->'proof';
   IF a.kind<>'transfer' OR a.state<>'approved' OR ev->>'sourceStore' IS DISTINCT FROM a.plan->>'sourceStore' OR ev->>'destinationStore' IS DISTINCT FROM a.plan->>'destinationStore' OR ev->'stockLines' IS DISTINCT FROM a.plan->'lines' THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_VERIFY_HOLD';END IF;
  END IF;
 ELSIF p_action='verify_dispatch' THEN
  ev:=p_payload->'proof';
  IF ev->>'remoteInvoice' IS DISTINCT FROM p.remote_invoice::text OR ev->>'storeId' IS DISTINCT FROM p.store_id::text OR ev->'stockLines' IS DISTINCT FROM stock THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_VERIFY_HOLD';END IF;
 END IF;
 IF p_action IN ('verify_transfer','verify_dispatch') THEN
  -- Serialize the two proof families across invoices before checking unique remote IDs.
  PERFORM pg_advisory_xact_lock(hashtextextended('p0915:remote-finalization',0));
  PERFORM pg_advisory_xact_lock(92702,1);
  IF jsonb_typeof(ev) IS DISTINCT FROM 'object' OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockJournalId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockCost','') !~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' OR (ev->>'stockCost')::numeric<=0 OR coalesce(ev->>'postingDate','') !~ '^\d{4}-\d{2}-\d{2}$' OR (ev->>'postingDate')::date<issue_day OR (ev->>'postingDate')::date>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR jsonb_typeof(ev->'movementIds') IS DISTINCT FROM 'array' OR jsonb_array_length(ev->'movementIds') NOT BETWEEN 1 AND 200 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ev->'movementIds') x WHERE jsonb_typeof(x) IS DISTINCT FROM 'string' OR (x#>>'{}') !~ '^[1-9][0-9]{0,14}$') OR (SELECT count(DISTINCT x) FROM jsonb_array_elements(ev->'movementIds') x)<>jsonb_array_length(ev->'movementIds') THEN RAISE EXCEPTION 'WAREHOUSE_PROOF_HOLD';END IF;
  r:=(ev->>'requisitionId')::bigint;j:=(ev->>'stockJournalId')::bigint;
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE invoice_journal=j OR payment_journal=j) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE payment_journal=j) THEN RAISE EXCEPTION 'WAREHOUSE_JOURNAL_COLLISION'; END IF;
  IF p_action='verify_transfer' THEN
   IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE requisition=r OR stock_journal=j) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_movements WHERE movement_id IN (SELECT (x#>>'{}')::bigint FROM jsonb_array_elements(ev->'movementIds') x)) OR jsonb_array_length(ev->'movementIds')<2*jsonb_array_length(a.plan->'lines') THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_COLLISION';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='verified',proof=ev,verified_at=clock_timestamp(),remote_requisition=r,stock_journal=j WHERE id=act;
   INSERT INTO petatoe_p0913.warehouse_transfer_movements(movement_id,action_id) SELECT (x#>>'{}')::bigint,act FROM jsonb_array_elements(ev->'movementIds') x;
  ELSE
   IF EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND kind='transfer' AND state IN ('requested','approved')) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE kind='transfer' AND (remote_requisition=r OR stock_journal=j)) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_movements WHERE movement_id IN (SELECT (x#>>'{}')::bigint FROM jsonb_array_elements(ev->'movementIds') x)) OR jsonb_array_length(ev->'movementIds')<jsonb_array_length(stock) THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_COLLISION';END IF;
   IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN
    IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue AND proof=ev AND requisition=r AND stock_journal=j) THEN RAISE EXCEPTION 'WAREHOUSE_PROOF_CHANGED';END IF;
   ELSE
    INSERT INTO petatoe_p0913.inventory_finalization_evidence(issue,operation,remote_invoice,requisition,stock_journal,store_id,stock_cost,proof) VALUES(p.issue,p.operation,p.remote_invoice,r,j,p.store_id,(ev->>'stockCost')::numeric,ev);
    INSERT INTO petatoe_p0913.inventory_finalization_movements(movement_id,issue) SELECT (x#>>'{}')::bigint,p_issue FROM jsonb_array_elements(ev->'movementIds') x;
   END IF;
   IF EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND kind='dispatch' AND state IN ('requested','approved') AND plan->>'requisitionId' IS DISTINCT FROM r::text) THEN RAISE EXCEPTION 'WAREHOUSE_ORIGINAL_REQUISITION_CHANGED';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='verified',proof=ev,verified_at=clock_timestamp(),remote_requisition=r,stock_journal=j WHERE issue=p_issue AND kind='dispatch' AND state IN ('requested','approved') AND plan->>'requisitionId'=r::text;
  END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',w.id,'kind',w.kind,'state',w.state,'plan',w.plan,'reference',CASE WHEN w.kind='transfer' THEN 'PETATOE-TRANSFER-'||w.id::text END,'requestedAt',w.requested_at,'approvedAt',w.approved_at,'verifiedAt',w.verified_at,'remoteRequisition',w.remote_requisition::text,'stockJournal',w.stock_journal::text,'remoteClaim',EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c WHERE c.action_id=w.id)) ORDER BY w.requested_at DESC),'[]'::jsonb) INTO output FROM (SELECT * FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue ORDER BY requested_at DESC LIMIT 100) w;
 RETURN jsonb_build_object('code','P0927_WORKFLOW_LOCAL','state',CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN 'posted_verified' ELSE 'pending' END,'actions',output);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.record_inventory_finalization(p_issue uuid, p_operation uuid, p_plan jsonb, p_proof jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE e jsonb:=p_proof->'inventoryEvidence';
BEGIN
 IF p_proof->'inventoryDispatchPending'='true'::jsonb OR NOT petatoe_p0913.inventory_proof_matches(p_plan,p_proof) OR p_proof->'stockNotRequired' IS DISTINCT FROM 'false'::jsonb OR NOT EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation WHERE f.issue=p_issue AND f.operation=p_operation AND l.plan=p_plan AND f.remote_invoice=(p_proof->>'remoteInvoice')::bigint AND l.state='remote_verified') THEN RAISE EXCEPTION 'P0919D_RECORD_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.invoice_journal=(e->>'stockJournalId')::bigint OR f.payment_journal=(e->>'stockJournalId')::bigint) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE payment_journal=(e->>'stockJournalId')::bigint) THEN RAISE EXCEPTION 'P0919D_JOURNAL_COLLISION'; END IF;
 INSERT INTO petatoe_p0913.inventory_finalization_evidence(issue,operation,remote_invoice,requisition,stock_journal,store_id,stock_cost,proof)
 VALUES(p_issue,p_operation,(e->>'remoteInvoice')::bigint,(e->>'requisitionId')::bigint,(e->>'stockJournalId')::bigint,(e->>'storeId')::bigint,(e->>'stockCost')::numeric,e);
 INSERT INTO petatoe_p0913.inventory_finalization_movements(movement_id,issue) SELECT (x#>>'{}')::bigint,p_issue FROM jsonb_array_elements(e->'movementIds') x;
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.preview_expanded_appointment(p_request uuid, p_visit uuid, p_lines jsonb, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE snap petatoe_p0913.expanded_catalog_snapshot%ROWTYPE; req public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; src_id bigint; dst_id bigint; src_name text; item jsonb; mapped record; remote jsonb; normalized jsonb:='[]'::jsonb; result jsonb; n integer; stock boolean; fresh boolean; unit_unknown integer:=0; posting_unknown integer:=0; unit_basis jsonb; amounts jsonb; demand record; missing integer:=0; shortage integer:=0; bal numeric; lines jsonb;
BEGIN
 SELECT * INTO STRICT snap FROM petatoe_p0913.expanded_catalog_snapshot WHERE singleton;
 SELECT * INTO STRICT req FROM public.installation_requests WHERE id=p_request;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request;
 IF req.tax_rate IS DISTINCT FROM 15::numeric OR (req.discount_amount IS DISTINCT FROM 0::numeric AND NOT(coalesce(req.discount_amount,0)>0 AND petatoe_p0913.expanded_dispatch_active((SELECT revision FROM public.daftra_integration_settings WHERE singleton)))) THEN RAISE EXCEPTION 'P0919_DISCOUNT_OR_TAX_HOLD'; END IF;
 SELECT d.daftra_id,car.name INTO STRICT src_id,src_name FROM public.installation_team_assignment_history h JOIN public.appointment_cars car ON car.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=car.id AND d.crm_name=car.name AND d.branch_id=1 AND d.crm_active WHERE h.installation_team_id=v.installation_team_id AND h.effective_from<=p_date AND (h.effective_to IS NULL OR h.effective_to>=p_date);
 SELECT count(*) INTO n FROM jsonb_array_elements(snap.sources) j WHERE j->>'id'=src_id::text AND j->>'branch_id'='1' AND j->>'status'='1' AND btrim(j->>'name')=btrim(src_name);
 IF n<>1 THEN RAISE EXCEPTION 'P0919_SOURCE_HOLD'; END IF;
 SELECT count(*),min((j->>'id')::bigint) INTO n,dst_id FROM jsonb_array_elements(snap.stores) j WHERE j->>'branch_id'='1' AND j->>'active'='1' AND btrim(j->>'name')=btrim(src_name);
 IF n<>1 THEN RAISE EXCEPTION 'P0919_STORE_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src_id AND r.store_id<>dst_id) THEN RAISE EXCEPTION 'P0919_ROUTE_CONFLICT'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_lines) WHERE (value->>'executedQuantity')::numeric>0 LOOP
  SELECT d.daftra_id,d.observation->'production_review' review,rs.unit_price INTO STRICT mapped FROM public.installation_request_services rs JOIN public.daftra_p0906_catalog_candidates d ON d.crm_id=rs.service_type_id AND d.kind='item' AND d.branch_id=1 AND d.crm_active WHERE rs.id=(item->>'requestServiceId')::uuid AND rs.installation_request_id=p_request;
  IF NOT coalesce(mapped.review @> '{"tax1":1,"vat_rate":15,"tax_included":true,"catalog_verified":true,"price_authority":"crm_executed_appointment"}'::jsonb,false) OR jsonb_typeof(mapped.review->'track_stock') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'P0919_MAPPING_HOLD'; END IF;
  stock:=(mapped.review->>'track_stock')::boolean;
  SELECT value INTO STRICT remote FROM jsonb_array_elements(snap.products) WHERE value->>'id'=mapped.daftra_id::text;
  IF NOT petatoe_p0913.expanded_remote_item_matches(mapped.daftra_id,mapped.review,remote) THEN RAISE EXCEPTION 'P0919_REMOTE_ITEM_HOLD'; END IF;
  unit_basis:=petatoe_p0913.approved_base_unit(mapped.daftra_id);
  IF unit_basis IS NULL AND NOT coalesce(mapped.review @> '{"unit_conversion_verified":true}'::jsonb,false) THEN unit_unknown:=unit_unknown+1; END IF;
  IF NOT coalesce(mapped.review @> '{"financial_posting_verified":true}'::jsonb,false) THEN posting_unknown:=posting_unknown+1; END IF;
  normalized:=normalized||jsonb_build_array(jsonb_build_object('productId',mapped.daftra_id::text,'quantity',(item->>'executedQuantity')::numeric,'netUnit',mapped.unit_price,'stock',stock,'expectedType',mapped.review->>'type','approvedUnitBasis',unit_basis));
 END LOOP;
 BEGIN
  result:=petatoe_p0913.calculate_expanded_preview(normalized,snap.balances,dst_id);
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT IN ('P0919_ROUNDING','P0919_HEADER_ROUNDING') THEN RAISE;END IF;
  amounts:=petatoe_p0913.expanded_paid_amounts(normalized);
  SELECT jsonb_agg(jsonb_build_object('productId',x->>'productId','quantity',(x->>'quantity')::numeric,'grossUnit',(x->>'grossUnit')::numeric,'taxId',1,'storeId',dst_id,'stock',x->'stock') ORDER BY ord) INTO lines FROM jsonb_array_elements(amounts->'lines') WITH ORDINALITY AS a(x,ord);
  FOR demand IN SELECT j->>'productId' product,sum((j->>'quantity')::numeric) quantity FROM jsonb_array_elements(normalized) j WHERE j->'stock'='true'::jsonb GROUP BY 1 LOOP
   SELECT count(*),min((j->>'balance')::numeric) INTO n,bal FROM jsonb_array_elements(snap.balances) j WHERE j->>'productId'=demand.product AND j->>'storeId'=dst_id::text;
   IF n<>1 OR bal IS NULL OR bal<0 THEN missing:=missing+1;ELSIF bal<demand.quantity THEN shortage:=shortage+1;END IF;
  END LOOP;
  RESULT:=jsonb_build_object('status','PREVIEW_ONLY','roundingContract','EXPANDED_PAID_EXACT_4DP','lineCount',jsonb_array_length(lines),'stockLines',(SELECT count(*) FROM jsonb_array_elements(normalized) j WHERE j->'stock'='true'::jsonb),'serviceLines',(SELECT count(*) FROM jsonb_array_elements(normalized) j WHERE j->'stock'='false'::jsonb),'net',amounts->'net','vat',amounts->'vat','gross',amounts->'gross','missingStock',missing,'insufficientStock',shortage,'stockReviewMatch',missing=0 AND shortage=0,'invoiceLines',lines,'dispatchAllowed',false,'financialApproved',false,'writeAttempts',0);
 END;
 fresh:=snap.observed_at<=statement_timestamp() AND snap.observed_at>statement_timestamp()-interval '15 minutes';
 RETURN result||CASE WHEN coalesce(req.discount_amount,0)>0 THEN jsonb_build_object('previewBeforeDiscount',true,'discountGross',req.discount_amount,'grossAfterDiscount',(result->>'gross')::numeric-req.discount_amount) ELSE '{}'::jsonb END||jsonb_build_object('storeId',dst_id::text,'sourceId',src_id::text,'branchId','1','executionDate',p_date::text,'observedAt',snap.observed_at,'snapshotFresh',fresh,'unitReviewPending',unit_unknown,'postingReviewPending',posting_unknown,'routeApproved',EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src_id AND r.store_id=dst_id),'inventoryPostingVerified',false,'itemBasis',normalized);
EXCEPTION WHEN OTHERS THEN
 RETURN jsonb_build_object('status','HOLD','reason',CASE WHEN SQLERRM ~ '^P0919_[A-Z_]+$' THEN SQLERRM ELSE 'P0919_MAPPING_OR_SNAPSHOT_HOLD' END,'dispatchAllowed',false,'financialApproved',false,'writeAttempts',0);
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.reserve_issue(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; readiness jsonb; plan jsonb; reserved jsonb; stored jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR s.requested_mode NOT IN ('manual','simulation','live') THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 readiness:=petatoe_p0913.read_issue(p_issue);
 IF (readiness @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE OR coalesce((readiness->>'lineCount')::int,0)<1 OR readiness->>'lineCount' IS DISTINCT FROM readiness->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF coalesce(plan#>>'{intent,issueDate}',plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 IF plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4') AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0925F_CONTROLLED_ONLY';END IF;
 reserved:=public.daftra_p0906_ledger_reserve('invoice',NULL,p_actor,plan,q.visit_ids);
 stored:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF stored->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR stored->'plan' IS DISTINCT FROM plan OR stored->>'operationId' IS DISTINCT FROM reserved->>'id' OR stored->>'fingerprint' IS DISTINCT FROM reserved->>'fingerprint' THEN RAISE EXCEPTION 'P0913_RESERVATION_INTEGRITY'; END IF;
 RETURN jsonb_build_object('operationId',reserved->'id','fingerprint',reserved->'fingerprint','state',reserved->'state','replay',reserved->'replay','dispatchAllowed',false);
END $function$;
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
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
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
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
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
END $function$;
