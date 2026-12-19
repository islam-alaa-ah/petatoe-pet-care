-- P09.19A: explicit business approval for two variable-price non-stock service items.
-- Daftra IDs 253 and 254 only: explicit JSON null in deactivate is accepted
-- when the rest of the active service identity matches. Missing fields and
-- nonzero deactivate remain blocked. No financial or stock posting approval.
BEGIN;
CREATE FUNCTION petatoe_p0913.expanded_remote_item_matches(p_id bigint,p_review jsonb,p_remote jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path TO '' AS $$
 SELECT coalesce(
  p_remote->>'id'=p_id::text
  AND p_review @> '{"tax1":1,"vat_rate":15,"tax_included":true,"catalog_verified":true,"price_authority":"crm_executed_appointment"}'::jsonb
  AND jsonb_typeof(p_review->'track_stock')='boolean'
  AND p_remote->>'branch_id'='1' AND p_remote->>'tax1'='1'
  AND coalesce(p_remote->>'tax2','0')='0'
  AND p_remote->>'tracking_type'='quantity_only' AND p_remote->>'status'='0'
  AND p_remote->>'type'=p_review->>'type'
  AND (
   p_remote->>'deactivate'='0'
   OR (p_id IN (253,254) AND p_remote->'deactivate'='null'::jsonb
       AND p_review @> '{"type":2,"track_stock":false}'::jsonb
       AND p_remote->>'type'='2' AND p_remote ? 'track_stock'
       AND coalesce(p_remote->>'track_stock','0')='0')
  )
  AND (
    (p_review->'track_stock'='true'::jsonb AND p_remote->>'track_stock'='1' AND p_remote->>'type'='1')
    OR (p_review->'track_stock'='false'::jsonb AND coalesce(p_remote->>'track_stock','0')='0')
  ),false)
$$;
REVOKE ALL ON FUNCTION petatoe_p0913.expanded_remote_item_matches(bigint,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.preview_expanded_appointment(p_request uuid, p_visit uuid, p_lines jsonb, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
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
  IF NOT petatoe_p0913.expanded_remote_item_matches(mapped.daftra_id,mapped.review,remote) THEN RAISE EXCEPTION 'P0919_REMOTE_ITEM_HOLD'; END IF;
  IF NOT coalesce(mapped.review @> '{"unit_conversion_verified":true}'::jsonb,false) THEN unit_unknown:=unit_unknown+1; END IF;
  IF NOT coalesce(mapped.review @> '{"financial_posting_verified":true}'::jsonb,false) THEN posting_unknown:=posting_unknown+1; END IF;
  normalized:=normalized||jsonb_build_array(jsonb_build_object('productId',mapped.daftra_id::text,'quantity',(item->>'executedQuantity')::numeric,'netUnit',mapped.unit_price,'stock',stock));
 END LOOP;
 result:=petatoe_p0913.calculate_expanded_preview(normalized,snap.balances,dst_id);
 fresh:=snap.observed_at<=statement_timestamp() AND snap.observed_at>statement_timestamp()-interval '15 minutes';
 RETURN (result-'invoiceLines')||jsonb_build_object('observedAt',snap.observed_at,'snapshotFresh',fresh,'unitReviewPending',unit_unknown,'postingReviewPending',posting_unknown,'routeApproved',EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src_id AND r.store_id=dst_id),'inventoryPostingVerified',false);
EXCEPTION WHEN OTHERS THEN
 RETURN jsonb_build_object('status','HOLD','reason',CASE WHEN SQLERRM ~ '^P0919_[A-Z_]+$' THEN SQLERRM ELSE 'P0919_MAPPING_OR_SNAPSHOT_HOLD' END,'dispatchAllowed',false,'financialApproved',false,'writeAttempts',0);
END $function$

;
COMMIT;