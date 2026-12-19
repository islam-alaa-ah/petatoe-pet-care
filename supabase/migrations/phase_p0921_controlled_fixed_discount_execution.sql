-- P09.21 controlled fixed gross discount execution. No change to global settings or expanded acceptance gate.
CREATE FUNCTION petatoe_p0913.build_fixed_discount_plan(p_issue uuid, p_request uuid, p_visit uuid, p_visits uuid[], s jsonb, p_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE x jsonb; c record; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; src bigint; dst bigint; route_name text; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid; unit_basis jsonb; stock boolean; req public.installation_requests%ROWTYPE; discount numeric; discounted_gross numeric; discounted_net numeric;
BEGIN
 IF p_hash IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR s->>'planSchemaVersion' IS DISTINCT FROM '3' OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR s->>'discountType' IS DISTINCT FROM 'amount' OR coalesce((s->>'requestDiscount')::numeric,0)<=0 OR (s->>'discountValue')::numeric IS DISTINCT FROM (s->>'requestDiscount')::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines')<>1 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')<>1 THEN RAISE EXCEPTION 'P0919F_PLAN_HOLD'; END IF;
 SELECT * INTO STRICT req FROM public.installation_requests WHERE id=p_request;
 discount:=(s->>'requestDiscount')::numeric;
 IF req.discount_type IS DISTINCT FROM 'amount' OR req.discount_amount IS DISTINCT FROM discount OR req.discount_value IS DISTINCT FROM discount OR req.tax_rate IS DISTINCT FROM 15::numeric OR req.customer_id::text IS DISTINCT FROM s->>'customerId' OR discount<>round(discount,2) THEN RAISE EXCEPTION 'P0921_DISCOUNT_SOURCE_HOLD'; END IF;
 day:=(s->>'executionDate')::date;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ids FROM unnest(p_visits) v;
 IF coalesce(cardinality(ids),0)<>1 OR cardinality(ids) IS DISTINCT FROM cardinality(p_visits) OR NOT p_visit=ANY(ids) THEN RAISE EXCEPTION 'P0919F_VISITS'; END IF;
 SELECT d.daftra_id INTO STRICT customer FROM public.daftra_customer_links d WHERE d.crm_id=(s->>'customerId')::uuid AND d.branch_id=1;
 SELECT d.daftra_id,a.name INTO STRICT src,route_name FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 AND d.crm_active WHERE h.installation_team_id=(s->>'teamId')::uuid AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day);
 dst:=petatoe_p0913.expanded_route_store(src,route_name);
 IF dst IS NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src AND r.store_id<>dst) THEN RAISE EXCEPTION 'P0919F_ROUTE'; END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(s->'lines') LOOP
 SELECT d.daftra_id,d.observation->'production_review' review INTO STRICT c FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(x->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active;
 IF NOT coalesce(c.review @> '{"tax1":1,"vat_rate":15,"tax_included":true,"price_authority":"crm_executed_appointment","catalog_verified":true,"tracking_type":"quantity_only"}'::jsonb,false) OR jsonb_typeof(c.review->'track_stock') IS DISTINCT FROM 'boolean' OR coalesce(c.review->>'type','') NOT IN ('1','2') THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 stock:=(c.review->>'track_stock')::boolean;
 IF stock OR c.review->>'type'<>'2' THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 unit_basis:=petatoe_p0913.approved_base_unit(c.daftra_id);
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.unit_catalog_observation u WHERE u.product_id=c.daftra_id AND (u.observation='no_factor_returned' OR (u.crm_unit_approved AND unit_basis IS NOT NULL))) THEN RAISE EXCEPTION 'P0919F_UNIT'; END IF;
 qty:=(x->>'quantity')::numeric; net_unit:=(x->>'unitPrice')::numeric;
 IF unit_basis IS NOT NULL OR (SELECT count(*) FROM public.installation_request_services WHERE installation_request_id=p_request)<>1 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1 OR NOT EXISTS(SELECT 1 FROM public.installation_request_services rs WHERE rs.installation_request_id=p_request AND rs.id=(x->>'serviceId')::uuid AND rs.service_type_id=(x->>'typeId')::uuid AND rs.quantity=qty AND rs.unit_price=net_unit AND rs.line_total=qty*net_unit) THEN RAISE EXCEPTION 'P0921_DISCOUNT_LINE_SCOPE'; END IF;
 IF qty IS NULL OR qty NOT BETWEEN 1 AND 999999 OR qty<>trunc(qty) OR net_unit IS NULL OR net_unit NOT BETWEEN .01 AND 10000000 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0919F_LINE_AMOUNT'; END IF;
 gross_unit:=round(net_unit*1.15,2);
 IF round(gross_unit*qty/1.15,2)<>net_unit*qty THEN RAISE EXCEPTION 'P0919F_ROUNDING'; END IF;
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00'),'netUnit',to_char(net_unit,'FM999999999999990.00'),'stock',stock,'expectedType',c.review->>'type','approvedUnitBasis',unit_basis));
 END LOOP;
 discounted_gross:=gross_total-discount;
 discounted_net:=round(discounted_gross/1.15,2);
 IF gross_total<=discount OR net_total IS DISTINCT FROM req.total_services_amount OR gross_total-net_total IS DISTINCT FROM req.tax_amount OR req.tax_amount IS DISTINCT FROM round(net_total*.15,2) OR discounted_gross IS DISTINCT FROM req.final_amount OR discounted_gross-discounted_net<>round(discounted_net*.15,2) THEN RAISE EXCEPTION 'P0921_DISCOUNT_TOTAL_HOLD'; END IF;
 receipt:=s->'receipts'->0;
 SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=receipt->>'paymentMethod';
 IF pr.remote_method IS DISTINCT FROM 'manual_payment_20' OR pr.treasury_id IS DISTINCT FROM 2::bigint OR discounted_net IS DISTINCT FROM (s->>'net')::numeric OR discounted_gross IS DISTINCT FROM (s->>'gross')::numeric OR discounted_gross IS DISTINCT FROM (receipt->>'amount')::numeric OR gross_total-net_total<>round(net_total*.15,2) OR ((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day OR coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]*$' THEN RAISE EXCEPTION 'P0919F_FINANCIAL_TOTAL'; END IF;
 ref:=encode(sha256(convert_to(array_to_string(ids,','),'UTF8')),'hex');pay:=md5('p090607e:payment:'||p_issue::text||':'||(receipt->>'eventId'))::uuid;
 RETURN jsonb_build_object('schemaVersion',3,'environment','production','requestId',p_request,'anchorVisitId',p_visit,'issueRequestId',p_issue,'snapshotSha256',p_hash,'intent',jsonb_build_object('reference','PETATOE-'||ref,'executionDate',day::text,'branchId','1','clientId',customer::text,'storeId',dst::text,'sourceId',src::text,'routeName',btrim(route_name),'pricePrecision','UNIT_2DP','discountKind','fixed_gross_amount','grossBeforeDiscount',to_char(gross_total,'FM999999999999990.00'),'headerDiscount',to_char(discount,'FM999999999999990.00'),'gross',to_char(discounted_gross,'FM999999999999990.00'),'net',to_char(discounted_net,'FM999999999999990.00'),'vat',to_char(discounted_gross-discounted_net,'FM999999999999990.00'),'lines',lines),'paymentEvents',jsonb_build_array(jsonb_build_object('paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',day::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(discounted_gross,'FM999999999999990.00'))));
END $function$;
CREATE FUNCTION petatoe_p0913.fixed_discount_candidate(p_request uuid,p_visit uuid,p_lines jsonb,p_day date) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path TO '' AS $f$
DECLARE r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; rs public.installation_request_services%ROWTYPE; c public.installation_request_collection%ROWTYPE; ev public.installation_collection_events%ROWTYPE; l jsonb; snap jsonb; plan jsonb;
BEGIN
 IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines)<>1 THEN RETURN false; END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request;
 SELECT * INTO STRICT rs FROM public.installation_request_services WHERE installation_request_id=p_request;
 SELECT * INTO STRICT c FROM public.installation_request_collection WHERE installation_request_id=p_request;
 SELECT * INTO STRICT ev FROM public.installation_collection_events WHERE request_id=p_request ORDER BY event_id DESC LIMIT 1;
 l:=p_lines->0;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.confirmed_at IS NOT NULL OR p_day IS DISTINCT FROM (v.completed_at AT TIME ZONE 'Asia/Riyadh')::date OR p_day IS DISTINCT FROM (statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
 OR l->>'requestServiceId' IS DISTINCT FROM rs.id::text OR jsonb_typeof(l->'executedQuantity') IS DISTINCT FROM 'number' OR jsonb_typeof(l->'scheduledQuantity') IS DISTINCT FROM 'number' OR (l->>'executedQuantity')::numeric IS DISTINCT FROM rs.quantity OR (l->>'scheduledQuantity')::numeric IS DISTINCT FROM rs.quantity
 OR (SELECT count(*) FROM public.installation_execution_visit_services WHERE visit_id=v.id)<>1 OR NOT EXISTS(SELECT 1 FROM public.installation_execution_visit_services WHERE visit_id=v.id AND request_service_id=rs.id AND scheduled_quantity=rs.quantity)
 OR c.amount_collected IS DISTINCT FROM r.final_amount OR ev.new_amount IS DISTINCT FROM r.final_amount OR c.payment_method IS DISTINCT FROM ev.new_method OR c.collected_at IS DISTINCT FROM ev.new_collected_at OR nullif(btrim(c.invoice_number),'') IS NOT NULL
 OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request) THEN RETURN false; END IF;
 snap:=jsonb_build_object('planSchemaVersion',3,'customerId',r.customer_id,'teamId',v.installation_team_id,'executionDate',p_day,'taxRate',r.tax_rate,'requestDiscount',r.discount_amount,'discountType',r.discount_type,'discountValue',r.discount_value,'net',round(r.final_amount/1.15,2),'gross',r.final_amount,'lines',jsonb_build_array(jsonb_build_object('serviceId',rs.id,'typeId',rs.service_type_id,'quantity',rs.quantity,'unitPrice',rs.unit_price)),'receipts',jsonb_build_array(jsonb_build_object('eventId',ev.event_id,'amount',ev.new_amount,'paymentMethod',ev.new_method,'collectedAt',ev.new_collected_at)));
 plan:=petatoe_p0913.build_fixed_discount_plan('00000000-0000-0000-0000-000000000001'::uuid,p_request,p_visit,ARRAY[p_visit],snap,encode(sha256(convert_to(snap::text,'UTF8')),'hex'));
 RETURN plan->>'schemaVersion'='3';
EXCEPTION WHEN OTHERS THEN RETURN false;
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.build_fixed_discount_plan(uuid,uuid,uuid,uuid[],jsonb,text),petatoe_p0913.fixed_discount_candidate(uuid,uuid,jsonb,date) FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE petatoe_p0913.controlled_live_scope DROP CONSTRAINT controlled_live_scope_plan_schema_version_check;
ALTER TABLE petatoe_p0913.controlled_live_scope ADD CONSTRAINT controlled_live_scope_plan_schema_version_check CHECK(plan_schema_version IN (1,2,3));
CREATE OR REPLACE FUNCTION petatoe_p0913.build_paid_service_plan(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s jsonb; x jsonb; c record; rr petatoe_p0913.route_review%ROWTYPE; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; source bigint; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid;
BEGIN
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 s:=q.snapshot;
 IF s->>'planSchemaVersion'='3' THEN RETURN petatoe_p0913.build_fixed_discount_plan(q.id,q.request_id,q.anchor_visit_id,q.visit_ids,s,q.snapshot_sha256); END IF;
 IF s->>'planSchemaVersion'='2' THEN RETURN petatoe_p0913.build_expanded_plan(q.id,q.request_id,q.anchor_visit_id,q.visit_ids,s,q.snapshot_sha256); END IF;
 IF s ? 'planSchemaVersion' THEN RAISE EXCEPTION 'P0919F_PLAN_VERSION_HOLD'; END IF;
 IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR (s->>'requestDiscount')::numeric IS DISTINCT FROM 0::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 100 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')<>1 THEN RAISE EXCEPTION 'P0913_UNSUPPORTED_PLAN'; END IF;
 day:=(s->>'executionDate')::date;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ids FROM unnest(q.visit_ids) v;
 IF coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR cardinality(ids) IS DISTINCT FROM cardinality(q.visit_ids) THEN RAISE EXCEPTION 'P0913_VISITS'; END IF;
 SELECT d.daftra_id INTO STRICT customer FROM public.daftra_customer_links d WHERE d.crm_id=(s->>'customerId')::uuid AND d.branch_id=1;
 SELECT d.daftra_id INTO STRICT source FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 WHERE h.installation_team_id=(s->>'teamId')::uuid AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day);
 SELECT * INTO STRICT rr FROM petatoe_p0913.route_review WHERE source_id=source;
 FOR x IN SELECT value FROM jsonb_array_elements(s->'lines') LOOP
 SELECT d.daftra_id,d.observation INTO STRICT c FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(x->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active;
 -- Scoped approval checked after quantity and price normalization.
 qty:=(x->>'quantity')::numeric; net_unit:=(x->>'unitPrice')::numeric;
 IF qty IS NULL OR qty<=0 OR qty<>trunc(qty) OR net_unit IS NULL OR net_unit<=0 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0913_LINE_AMOUNT'; END IF;
 gross_unit:=round(net_unit*1.15,2);
 IF NOT petatoe_p0913.service_contract_eligible((x->>'typeId')::uuid,c.daftra_id,qty,gross_unit,source,rr.store_id,jsonb_array_length(s->'lines')) THEN RAISE EXCEPTION 'P0913_ITEM_REVIEW_REQUIRED'; END IF;
 IF round(gross_unit*qty/1.15,2)<>net_unit*qty THEN RAISE EXCEPTION 'P0913_LINE_ROUNDING'; END IF;
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00')));
 END LOOP;
 receipt:=s->'receipts'->0;
 SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=receipt->>'paymentMethod';
 IF net_total IS DISTINCT FROM (s->>'net')::numeric OR gross_total IS DISTINCT FROM (s->>'gross')::numeric OR gross_total IS DISTINCT FROM (receipt->>'amount')::numeric OR ((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day OR coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]*$' THEN RAISE EXCEPTION 'P0913_FINANCIAL_TOTAL'; END IF;
 ref:=encode(sha256(convert_to(array_to_string(ids,','),'UTF8')),'hex');
 pay:=md5('p090607e:payment:'||q.id::text||':'||(receipt->>'eventId'))::uuid;
 RETURN jsonb_build_object('schemaVersion',1,'environment','production','requestId',q.request_id,'anchorVisitId',q.anchor_visit_id,'issueRequestId',q.id,'snapshotSha256',q.snapshot_sha256,'intent',jsonb_build_object('reference','PETATOE-'||ref,'executionDate',day::text,'branchId','1','clientId',customer::text,'storeId',rr.store_id::text,'sourceId',source::text,'gross',to_char(gross_total,'FM999999999999990.00'),'net',to_char(net_total,'FM999999999999990.00'),'vat',to_char(gross_total-net_total,'FM999999999999990.00'),'lines',lines),'paymentEvents',jsonb_build_array(jsonb_build_object('paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',day::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(gross_total,'FM999999999999990.00'))));
END $function$;

CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_candidate(p_request uuid, p_visit uuid, p_lines jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE v public.installation_execution_visits%ROWTYPE; day date; line jsonb;
BEGIN
 SELECT * INTO v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request;
 IF NOT FOUND OR v.status IS DISTINCT FROM 'بانتظار التأكيد' THEN RETURN false; END IF;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF day IS DISTINCT FROM (statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request) THEN RETURN false; END IF;
 IF petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF petatoe_p0913.expanded_dispatch_active((SELECT revision FROM public.daftra_integration_settings WHERE singleton)) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF (SELECT count(*) FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0)<>1 THEN RAISE EXCEPTION 'CONTROLLED_LINE_SCOPE'; END IF;
 SELECT x INTO STRICT line FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0;
 IF (line->>'executedQuantity')::numeric<>1 OR NOT EXISTS(
 SELECT 1 FROM public.installation_request_services rs JOIN public.daftra_p0906_catalog_candidates d ON d.crm_id=rs.service_type_id AND d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id=247
 JOIN public.installation_requests r ON r.id=rs.installation_request_id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.installation_team_assignment_history h ON h.installation_team_id=v.installation_team_id AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day)
 JOIN public.appointment_cars car ON car.id=h.appointment_car_id
 JOIN public.daftra_p0906_catalog_candidates src ON src.kind='source' AND src.crm_id=car.id AND src.crm_name=car.name AND src.branch_id=1 AND src.daftra_id=2
 WHERE rs.id=(line->>'requestServiceId')::uuid AND rs.installation_request_id=p_request AND rs.unit_price=300 AND r.tax_rate=15 AND r.discount_amount=0
 AND petatoe_p0913.service_contract_eligible(rs.service_type_id,247,1,345,2,3,1)
 ) THEN RAISE EXCEPTION 'CONTROLLED_CONTRACT_HOLD'; END IF;

 RETURN true;
EXCEPTION WHEN OTHERS THEN RETURN false;
END $function$;

CREATE OR REPLACE FUNCTION petatoe_p0913.authorize_controlled_live(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; v public.installation_execution_visits%ROWTYPE; b jsonb; prior_sub text; prior_claims text; day date; exp timestamptz; line jsonb; authorized_now timestamptz; plan_version integer:=1;
BEGIN
 -- The settings row is share-locked by the existing write guard; serialize with those writes.
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) OR s.requested_mode<>'manual' OR s.revision IS DISTINCT FROM p_revision OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'CONTROLLED_MODE_HOLD'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'CONTROLLED_ACTOR_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_SCOPE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'CONTROLLED_BUSY'; END IF;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'CONTROLLED_DATE_OR_STATUS_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_INVOICE_HOLD'; END IF;
 SELECT max(least(t.expires_at,t.observed_at+interval '15 minutes')) INTO exp FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.settings_revision=s.revision AND t.expires_at>clock_timestamp() AND t.observed_at>clock_timestamp()-interval '15 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb;
 IF exp IS NULL OR exp<=clock_timestamp()+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 prior_sub:=current_setting('request.jwt.claim.sub',true);prior_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_visit_ids,p_lines);
 PERFORM set_config('request.jwt.claim.sub',coalesce(prior_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(prior_claims,''),true);
 IF b->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR b->>'scopeSha256' IS NULL OR b->>'revision' IS DISTINCT FROM p_revision::text THEN RAISE EXCEPTION 'CONTROLLED_SCOPE_HOLD'; END IF;
 IF petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=3;
 ELSIF petatoe_p0913.expanded_dispatch_active(p_revision) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=2;
 ELSE
 IF (SELECT count(*) FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0)<>1 THEN RAISE EXCEPTION 'CONTROLLED_LINE_SCOPE'; END IF;
 SELECT x INTO STRICT line FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0;
 IF (line->>'executedQuantity')::numeric<>1 OR NOT EXISTS(
 SELECT 1 FROM public.installation_request_services rs JOIN public.daftra_p0906_catalog_candidates d ON d.crm_id=rs.service_type_id AND d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id=247
 JOIN public.installation_requests r ON r.id=rs.installation_request_id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.installation_team_assignment_history h ON h.installation_team_id=v.installation_team_id AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day)
 JOIN public.appointment_cars car ON car.id=h.appointment_car_id
 JOIN public.daftra_p0906_catalog_candidates src ON src.kind='source' AND src.crm_id=car.id AND src.crm_name=car.name AND src.branch_id=1 AND src.daftra_id=2
 WHERE rs.id=(line->>'requestServiceId')::uuid AND rs.installation_request_id=p_request AND rs.unit_price=300 AND r.tax_rate=15 AND r.discount_amount=0
 AND petatoe_p0913.service_contract_eligible(rs.service_type_id,247,1,345,2,3,1)
 ) THEN RAISE EXCEPTION 'CONTROLLED_CONTRACT_HOLD'; END IF;
 END IF;
 authorized_now:=clock_timestamp();
 exp:=least(exp,authorized_now+interval '15 minutes');
 IF exp<=authorized_now+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version)
 VALUES(true,p_request,p_visit,p_actor,p_revision,b->>'scopeSha256',day,authorized_now,exp,plan_version)
 ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,plan_schema_version=excluded.plan_schema_version;
 RETURN jsonb_build_object('scopeAuthorized',true,'mode','manual','requestId',p_request,'visitId',p_visit,'expiresAt',exp,'dispatchAllowed',false);
END $function$;

CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_scope_allowed(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_scope text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision
 WHERE c.singleton AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) AND c.actor_id=p_actor AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.settings_revision=p_revision AND c.scope_sha256=p_scope
 AND (c.plan_schema_version IN (1,3) OR (c.plan_schema_version=2 AND petatoe_p0913.expanded_dispatch_active(p_revision)))
 AND c.execution_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND c.expires_at>clock_timestamp()
 AND EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=p_actor AND p.is_active AND p.role='super_admin'))
$function$;

CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_general_issue_request(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); ready jsonb; plan jsonb; s public.daftra_integration_settings%ROWTYPE; r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; prior public.daftra_invoice_issue_requests%ROWTYPE;
 ids uuid[]; after_ids uuid[]; review jsonb; intent_data jsonb; frozen jsonb; line_data jsonb; receipts jsonb; f record; req_id uuid; day date; cname text; collected numeric; op_key text:=nullif(btrim(p_operation_key),'');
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
 IF day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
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
 frozen:=jsonb_build_object('requestNumber',r.request_number,'customerId',r.customer_id,'customerName',coalesce(cname,''),'executionDate',day,'teamId',v.installation_team_id,'visitCount',cardinality(ids),'lines',line_data,'net',f.invoice_amount,'gross',f.final_amount_including_tax,'taxRate',r.tax_rate,'requestDiscount',r.discount_amount,'priceBasis','stored_petatoe_unit_price_requires_remote_mapping','cumulativeCollectionInformational',collected,'receiptEventIds',(SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY (x->>'eventId')::bigint),'[]'::jsonb) FROM jsonb_array_elements(receipts) x),'receipts',receipts,'financialApproved',false,'scopeSha256',p_expected_scope_sha256,'modeRevision',s.revision);
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2) THEN
  IF NOT petatoe_p0913.expanded_dispatch_active(s.revision) THEN RAISE EXCEPTION 'P0919F_EXPANDED_DISABLED'; END IF;
  frozen:=frozen||jsonb_build_object('planSchemaVersion',2);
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
 IF plan->>'issueRequestId' IS DISTINCT FROM req_id::text OR plan->>'requestId' IS DISTINCT FROM p_request::text OR plan->>'snapshotSha256' IS DISTINCT FROM encode(sha256(convert_to(frozen::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_PLAN_INTEGRITY'; END IF;
 RETURN jsonb_build_object('id',req_id,'replay',false,'dispatchAllowed',false,'planPrepared',true);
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
 IF expected_plan->>'schemaVersion'='3' AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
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
 IF l.kind<>'invoice' OR l.state<>'sent_unknown' OR l.revision<>1 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR (l.plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_SCOPE_CHANGED'; END IF;
 IF l.plan->>'schemaVersion'='3' AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
 verified:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF verified->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR verified->>'operationId' IS DISTINCT FROM l.id::text OR verified->>'fingerprint' IS DISTINCT FROM l.fingerprint THEN RAISE EXCEPTION 'P0913_PLAN_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 UPDATE petatoe_p0913.dispatch_claim SET consumed_at=clock_timestamp() WHERE operation_id=p_operation AND consumed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 RETURN jsonb_build_object('consumed',true,'operationId',l.id,'fingerprint',l.fingerprint,'plan',l.plan);
END $function$;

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
 -- Existing v1 is deliberately non-stock only. Check current authoritative mapping instead of trusting a proof flag alone.
 IF p_plan->>'schemaVersion'='3' THEN
  RETURN coalesce(jsonb_array_length(li)=1 AND li->0->'stock'='false'::jsonb AND li->0->>'expectedType'='2' AND p_proof->'fixedDiscountVerified'='true'::jsonb AND p_proof->'stockNotRequired'='true'::jsonb AND NOT(p_proof ? 'inventoryEvidence') AND EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id::text=li->0->>'productId' AND d.observation->'production_review' @> '{"track_stock":false,"catalog_verified":true,"type":2}'::jsonb),false);
 END IF;
 IF p_plan->>'schemaVersion'='1' THEN
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(li) x WHERE NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id::text=x->>'productId' AND d.observation->'production_review' @> '{"track_stock":false,"catalog_verified":true}'::jsonb) OR x->'stock'='true'::jsonb) THEN RETURN false; END IF;
  RETURN coalesce(p_proof->'stockNotRequired'='true'::jsonb AND NOT(p_proof ? 'inventoryEvidence'),false);
 END IF;
 IF p_plan->>'schemaVersion' IS DISTINCT FROM '2' OR EXISTS(SELECT 1 FROM jsonb_array_elements(li) x WHERE jsonb_typeof(x->'stock') IS DISTINCT FROM 'boolean' OR coalesce(x->>'productId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(x->>'quantity','') !~ '^[1-9][0-9]{0,5}$' OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id::text=x->>'productId' AND d.observation->'production_review' @> jsonb_build_object('catalog_verified',true,'track_stock',x->'stock'))) THEN RETURN false; END IF;
 IF p_proof->'expandedCoverageVerified' IS DISTINCT FROM 'true'::jsonb OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.expanded_stock_admin_baseline b WHERE b.settings_revision=(SELECT revision FROM public.daftra_integration_settings WHERE singleton) AND b.evidence_sha256=p_proof->>'expandedCoverageSha256' AND b.observed_at<=statement_timestamp() AND b.expires_at>statement_timestamp()) THEN RETURN false; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('productId',product_id,'quantity',qty) ORDER BY product_id),'[]'::jsonb) INTO expected FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(li) x WHERE x->'stock'='true'::jsonb GROUP BY 1) d;
 IF jsonb_array_length(expected)=0 THEN RETURN coalesce(p_proof->'stockNotRequired'='true'::jsonb AND NOT(p_proof ? 'inventoryEvidence'),false); END IF;
 ev:=p_proof->'inventoryEvidence';ids:=ev->'movementIds';stock_lines:=ev->'stockLines';
 IF p_proof->'stockNotRequired' IS DISTINCT FROM 'false'::jsonb OR p_proof->'inventoryPostingVerified' IS DISTINCT FROM 'true'::jsonb OR jsonb_typeof(ev) IS DISTINCT FROM 'object' OR ev->'independentCoverageVerified' IS DISTINCT FROM 'true'::jsonb OR ev->>'branchId' IS DISTINCT FROM '1' OR ev->>'storeId' IS DISTINCT FROM p_plan#>>'{intent,storeId}' OR ev->>'remoteInvoice' IS DISTINCT FROM p_proof->>'remoteInvoice' OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockJournalId','') !~ '^[1-9][0-9]{0,14}$' OR ev->>'stockJournalId' IN (p_proof->>'invoiceJournal',p_proof->>'paymentJournal') OR coalesce(ev->>'stockCost','') !~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' OR (ev->>'stockCost')::numeric<=0 OR stock_lines IS DISTINCT FROM expected OR jsonb_typeof(ids) IS DISTINCT FROM 'array' OR jsonb_array_length(ids) NOT BETWEEN jsonb_array_length(expected) AND 100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ids) x WHERE jsonb_typeof(x) IS DISTINCT FROM 'string' OR (x#>>'{}') !~ '^[1-9][0-9]{0,14}$') OR (SELECT count(DISTINCT x) FROM jsonb_array_elements(ids) x)<>jsonb_array_length(ids) THEN RETURN false; END IF;
 RETURN true;
EXCEPTION WHEN OTHERS THEN RETURN false;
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
 OR (l.plan->>'schemaVersion'='3' AND (p_proof->'fixedDiscountVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'discountKind' IS DISTINCT FROM 'fixed_gross_amount' OR (intent->>'headerDiscount')::numeric IS DISTINCT FROM (q.snapshot->>'requestDiscount')::numeric)) OR pay->>'method' IS DISTINCT FROM 'manual_payment_20' OR pay->>'treasuryId' IS DISTINCT FROM '2'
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