-- Private reviewed routing registry. No route is implicitly approved.
CREATE TABLE petatoe_p0913.route_review (
 source_id bigint PRIMARY KEY CHECK(source_id>0),
 store_id bigint NOT NULL CHECK(store_id>0),
 evidence jsonb NOT NULL CHECK(jsonb_typeof(evidence)='object'),
 approved_by uuid NOT NULL,
 approved_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE petatoe_p0913.payment_route_review (
 local_method text PRIMARY KEY CHECK(length(btrim(local_method))>0),
 remote_method text NOT NULL CHECK(length(btrim(remote_method))>0),
 treasury_id bigint NOT NULL CHECK(treasury_id>0),
 evidence jsonb NOT NULL CHECK(jsonb_typeof(evidence)='object'),
 approved_by uuid NOT NULL,
 approved_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE petatoe_p0913.route_review ENABLE ROW LEVEL SECURITY;
ALTER TABLE petatoe_p0913.payment_route_review ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.route_review,petatoe_p0913.payment_route_review FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.build_paid_service_plan(p_issue uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO ''
AS $body$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s jsonb; x jsonb; c record; rr petatoe_p0913.route_review%ROWTYPE; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; source bigint; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid;
BEGIN
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 s:=q.snapshot;
 IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR (s->>'requestDiscount')::numeric IS DISTINCT FROM 0::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 100 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')<>1 THEN RAISE EXCEPTION 'P0913_UNSUPPORTED_PLAN'; END IF;
 day:=(s->>'executionDate')::date;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ids FROM unnest(q.visit_ids) v;
 IF coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR cardinality(ids) IS DISTINCT FROM cardinality(q.visit_ids) THEN RAISE EXCEPTION 'P0913_VISITS'; END IF;
 SELECT d.daftra_id INTO STRICT customer FROM public.daftra_customer_links d WHERE d.crm_id=(s->>'customerId')::uuid AND d.branch_id=1;
 SELECT d.daftra_id INTO STRICT source FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 WHERE h.installation_team_id=(s->>'teamId')::uuid AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day);
 SELECT * INTO STRICT rr FROM petatoe_p0913.route_review WHERE source_id=source;
 FOR x IN SELECT value FROM jsonb_array_elements(s->'lines') LOOP
 SELECT d.daftra_id,d.observation INTO STRICT c FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(x->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active;
 IF (c.observation->'production_review' @> '{"track_stock":false,"tax1":1,"vat_rate":15,"tax_included":true,"catalog_verified":true,"unit_conversion_verified":true,"financial_posting_verified":true}') IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ITEM_REVIEW_REQUIRED'; END IF;
 qty:=(x->>'quantity')::numeric; net_unit:=(x->>'unitPrice')::numeric;
 IF qty IS NULL OR qty<=0 OR qty<>trunc(qty) OR net_unit IS NULL OR net_unit<=0 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0913_LINE_AMOUNT'; END IF;
 gross_unit:=round(net_unit*1.15,2);
 IF round(gross_unit*qty/1.15,2)<>net_unit*qty THEN RAISE EXCEPTION 'P0913_LINE_ROUNDING'; END IF;
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',qty::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00')));
 END LOOP;
 receipt:=s->'receipts'->0;
 SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=receipt->>'paymentMethod';
 IF net_total IS DISTINCT FROM (s->>'net')::numeric OR gross_total IS DISTINCT FROM (s->>'gross')::numeric OR gross_total IS DISTINCT FROM (receipt->>'amount')::numeric OR ((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day OR coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]*$' THEN RAISE EXCEPTION 'P0913_FINANCIAL_TOTAL'; END IF;
 ref:=encode(sha256(convert_to(array_to_string(ids,','),'UTF8')),'hex');
 pay:=md5('p090607e:payment:'||q.id::text||':'||(receipt->>'eventId'))::uuid;
 RETURN jsonb_build_object('schemaVersion',1,'environment','production','requestId',q.request_id,'anchorVisitId',q.anchor_visit_id,'issueRequestId',q.id,'snapshotSha256',q.snapshot_sha256,'intent',jsonb_build_object('reference','PETATOE-'||ref,'executionDate',day::text,'branchId','1','clientId',customer::text,'storeId',rr.store_id::text,'sourceId',source::text,'gross',to_char(gross_total,'FM999999999999990.00'),'net',to_char(net_total,'FM999999999999990.00'),'vat',to_char(gross_total-net_total,'FM999999999999990.00'),'lines',lines),'paymentEvents',jsonb_build_array(jsonb_build_object('paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',day::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(gross_total,'FM999999999999990.00'))));
END $body$;
REVOKE ALL ON FUNCTION petatoe_p0913.build_paid_service_plan(uuid) FROM PUBLIC,anon,authenticated,service_role;
DO $test$
BEGIN
 IF has_function_privilege('authenticated','petatoe_p0913.build_paid_service_plan(uuid)','EXECUTE') OR has_function_privilege('service_role','petatoe_p0913.build_paid_service_plan(uuid)','EXECUTE') THEN RAISE EXCEPTION 'P0913_ACL'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.route_review) OR EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review) THEN RAISE EXCEPTION 'P0913_UNREVIEWED_ROUTES'; END IF;
END $test$;