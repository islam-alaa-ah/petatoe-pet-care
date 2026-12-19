-- P09.19: expanded read-only appointment preview. Existing dispatch gates unchanged.
BEGIN;
CREATE TABLE petatoe_p0913.expanded_catalog_snapshot(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton), observed_at timestamptz NOT NULL,
 products jsonb NOT NULL CHECK(jsonb_typeof(products)='array' AND jsonb_array_length(products) BETWEEN 1 AND 1000),
 stores jsonb NOT NULL CHECK(jsonb_typeof(stores)='array' AND jsonb_array_length(stores) BETWEEN 1 AND 100),
 sources jsonb NOT NULL CHECK(jsonb_typeof(sources)='array' AND jsonb_array_length(sources) BETWEEN 1 AND 100),
 balances jsonb NOT NULL CHECK(jsonb_typeof(balances)='array' AND jsonb_array_length(balances)<=10000),
 evidence_sha256 text NOT NULL CHECK(evidence_sha256 ~ '^[a-f0-9]{64}$')
);
ALTER TABLE petatoe_p0913.expanded_catalog_snapshot ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.expanded_catalog_snapshot FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.calculate_expanded_preview(p_lines jsonb,p_balances jsonb,p_store bigint)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path TO '' AS $$
DECLARE item jsonb; demand record; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; stock_count integer:=0; services integer:=0; missing integer:=0; shortage integer:=0; n integer; bal numeric; lines jsonb:='[]'::jsonb;
BEGIN
 IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) NOT BETWEEN 1 AND 100 OR jsonb_typeof(p_balances) IS DISTINCT FROM 'array' OR p_store IS NULL OR p_store<=0 THEN RAISE EXCEPTION 'P0919_INPUT'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  IF coalesce(item->>'productId','') !~ '^[1-9][0-9]{0,14}$' OR jsonb_typeof(item->'stock') IS DISTINCT FROM 'boolean' OR jsonb_typeof(item->'quantity') IS DISTINCT FROM 'number' OR jsonb_typeof(item->'netUnit') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'P0919_LINE'; END IF;
  qty:=(item->>'quantity')::numeric; net_unit:=(item->>'netUnit')::numeric;
  IF qty NOT BETWEEN 1 AND 999999 OR qty<>trunc(qty) OR net_unit NOT BETWEEN 0.01 AND 10000000 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0919_AMOUNT'; END IF;
  gross_unit:=round(net_unit*1.15,2);
  IF round(gross_unit*qty/1.15,2)<>net_unit*qty THEN RAISE EXCEPTION 'P0919_ROUNDING'; END IF;
  net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
  IF (item->>'stock')::boolean THEN stock_count:=stock_count+1; ELSE services:=services+1; END IF;
  lines:=lines||jsonb_build_array(jsonb_build_object('productId',item->>'productId','quantity',qty,'grossUnit',gross_unit,'taxId',1,'storeId',p_store,'stock',(item->>'stock')::boolean));
 END LOOP;
 IF gross_total-net_total<>round(net_total*.15,2) THEN RAISE EXCEPTION 'P0919_HEADER_ROUNDING'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_lines) j GROUP BY j->>'productId' HAVING count(DISTINCT j->>'stock')>1) THEN RAISE EXCEPTION 'P0919_KIND_CONFLICT'; END IF;
 FOR demand IN SELECT j->>'productId' product,sum((j->>'quantity')::numeric) quantity FROM jsonb_array_elements(p_lines) j WHERE (j->>'stock')::boolean GROUP BY j->>'productId' LOOP
  SELECT count(*),min((j->>'balance')::numeric) INTO n,bal FROM jsonb_array_elements(p_balances) j WHERE j->>'productId'=demand.product AND j->>'storeId'=p_store::text;
  IF n<>1 OR bal IS NULL OR bal<0 THEN missing:=missing+1;
  ELSIF bal<demand.quantity THEN shortage:=shortage+1; END IF;
 END LOOP;
 RETURN jsonb_build_object('status','PREVIEW_ONLY','lineCount',jsonb_array_length(lines),'stockLines',stock_count,'serviceLines',services,'net',net_total,'vat',gross_total-net_total,'gross',gross_total,'missingStock',missing,'insufficientStock',shortage,'stockReviewMatch',missing=0 AND shortage=0,'invoiceLines',lines,'dispatchAllowed',false,'financialApproved',false,'writeAttempts',0);
END $$;
REVOKE ALL ON FUNCTION petatoe_p0913.calculate_expanded_preview(jsonb,jsonb,bigint) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.preview_expanded_appointment(p_request uuid,p_visit uuid,p_lines jsonb,p_date date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $$
DECLARE snap petatoe_p0913.expanded_catalog_snapshot%ROWTYPE; req public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; src_id bigint; dst_id bigint; src_name text; item jsonb; mapped record; remote jsonb; normalized jsonb:='[]'::jsonb; result jsonb; n integer; stock boolean; fresh boolean; unit_unknown integer:=0; posting_unknown integer:=0;
BEGIN
 SELECT * INTO STRICT snap FROM petatoe_p0913.expanded_catalog_snapshot WHERE singleton;
 SELECT * INTO STRICT req FROM public.installation_requests WHERE id=p_request;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request;
 IF req.tax_rate IS DISTINCT FROM 15::numeric OR req.discount_amount IS DISTINCT FROM 0::numeric THEN RAISE EXCEPTION 'P0919_DISCOUNT_OR_TAX_HOLD'; END IF;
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
  IF remote->>'branch_id' IS DISTINCT FROM '1' OR remote->>'tax1' IS DISTINCT FROM '1' OR coalesce(remote->>'tax2','0')<>'0' OR remote->>'tracking_type' IS DISTINCT FROM 'quantity_only' OR remote->>'status' IS DISTINCT FROM '0' OR coalesce(remote->>'deactivate','unknown')<>'0' OR remote->>'type' IS DISTINCT FROM mapped.review->>'type' OR (stock AND remote->>'track_stock' IS DISTINCT FROM '1') OR (NOT stock AND coalesce(remote->>'track_stock','0')<>'0') OR (stock AND remote->>'type'<>'1') THEN RAISE EXCEPTION 'P0919_REMOTE_ITEM_HOLD'; END IF;
  IF NOT coalesce(mapped.review @> '{"unit_conversion_verified":true}'::jsonb,false) THEN unit_unknown:=unit_unknown+1; END IF;
  IF NOT coalesce(mapped.review @> '{"financial_posting_verified":true}'::jsonb,false) THEN posting_unknown:=posting_unknown+1; END IF;
  normalized:=normalized||jsonb_build_array(jsonb_build_object('productId',mapped.daftra_id::text,'quantity',(item->>'executedQuantity')::numeric,'netUnit',mapped.unit_price,'stock',stock));
 END LOOP;
 result:=petatoe_p0913.calculate_expanded_preview(normalized,snap.balances,dst_id);
 fresh:=snap.observed_at<=statement_timestamp() AND snap.observed_at>statement_timestamp()-interval '15 minutes';
 RETURN (result-'invoiceLines')||jsonb_build_object('observedAt',snap.observed_at,'snapshotFresh',fresh,'unitReviewPending',unit_unknown,'postingReviewPending',posting_unknown,'routeApproved',EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src_id AND r.store_id=dst_id),'inventoryPostingVerified',false);
EXCEPTION WHEN OTHERS THEN
 RETURN jsonb_build_object('status','HOLD','reason',CASE WHEN SQLERRM ~ '^P0919_[A-Z_]+$' THEN SQLERRM ELSE 'P0919_MAPPING_OR_SNAPSHOT_HOLD' END,'dispatchAllowed',false,'financialApproved',false,'writeAttempts',0);
END $$;
REVOKE ALL ON FUNCTION petatoe_p0913.preview_expanded_appointment(uuid,uuid,jsonb,date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.daftra_p0915_review_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; active boolean; candidate boolean; fresh boolean; eligible boolean;
BEGIN
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 active:=petatoe_p0913.controlled_mode_active((b->>'revision')::bigint);
 candidate:=active AND b->'scopeReady'='true'::jsonb AND petatoe_p0913.controlled_candidate(p_request,p_visit,p_lines);
 fresh:=petatoe_p0913.controlled_coverage_fresh();
 eligible:=candidate AND fresh AND NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp());
 RETURN b||jsonb_build_object('generalEligible',eligible,'controlledEnabled',active,'controlledCandidate',candidate,'coverageFresh',fresh,'expandedPreview',CASE WHEN b->'scopeReady'='true'::jsonb THEN petatoe_p0913.preview_expanded_appointment(p_request,p_visit,p_lines,(b->>'executionDate')::date) ELSE jsonb_build_object('status','HOLD','reason','P0919_SCOPE_HOLD','dispatchAllowed',false,'financialApproved',false,'writeAttempts',0) END);
END $function$

;
COMMIT;