-- P09.19E: explicit operator approval: quantity 1 = one base pack; price from CRM, VAT-inclusive.
-- Approval applies ONLY to Daftra products 189,270,275; does not grant financial dispatch.
BEGIN;
ALTER TABLE petatoe_p0913.unit_catalog_observation
 DROP CONSTRAINT unit_catalog_observation_crm_unit_approved_check,
 ADD COLUMN approved_at timestamptz,
 ADD COLUMN approval_basis text;
ALTER TABLE petatoe_p0913.unit_catalog_observation ADD CONSTRAINT unit_catalog_observation_approval_scope_check CHECK (
 (NOT crm_unit_approved AND approved_at IS NULL AND approval_basis IS NULL)
 OR (crm_unit_approved AND product_id IN (189,270,275) AND observation='template_base_unit_observed' AND unit_template_id=1 AND default_retail_factor_id=0 AND unit_factors='[{"id":0,"factor":1,"name":"عبوه"},{"id":1,"factor":12,"name":"شده"},{"id":2,"factor":144,"name":"كرتونة"}]'::jsonb AND approved_at IS NOT NULL AND approval_basis IS NOT DISTINCT FROM 'crm_quantity_one_base_pack_gross_price_from_appointment')
);
DO $approval$ DECLARE n integer; BEGIN
 UPDATE petatoe_p0913.unit_catalog_observation
 SET crm_unit_approved=true,approved_at=statement_timestamp(),approval_basis='crm_quantity_one_base_pack_gross_price_from_appointment'
 WHERE product_id IN (189,270,275) AND NOT crm_unit_approved AND observation='template_base_unit_observed' AND unit_template_id=1 AND default_retail_factor_id=0 AND unit_factors='[{"id":0,"factor":1,"name":"عبوه"},{"id":1,"factor":12,"name":"شده"},{"id":2,"factor":144,"name":"كرتونة"}]'::jsonb
 AND EXISTS(SELECT 1 FROM public.daftra_p0906_catalog_candidates d WHERE d.daftra_id=product_id AND d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.observation->'production_review' @> '{"track_stock":true,"type":1,"tax1":1,"vat_rate":15,"tax_included":true,"price_authority":"crm_executed_appointment","catalog_verified":true}');
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>3 THEN RAISE EXCEPTION 'P0919E_APPROVAL_SCOPE_HOLD'; END IF;
END $approval$;
CREATE FUNCTION petatoe_p0913.approved_base_unit(p_product bigint) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $$
 SELECT jsonb_build_object('templateId',1,'retailFactorId',0,'buyFactorId',0,'baseFactor',1,'priceBasis','crm_quantity_one_base_pack_gross_price_from_appointment','factors',u.unit_factors)
 FROM petatoe_p0913.unit_catalog_observation u
 WHERE u.product_id=p_product AND u.product_id IN (189,270,275) AND u.crm_unit_approved AND u.approved_at IS NOT NULL AND u.approval_basis='crm_quantity_one_base_pack_gross_price_from_appointment'
$$;
REVOKE ALL ON FUNCTION petatoe_p0913.approved_base_unit(bigint) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.preview_expanded_appointment(p_request uuid, p_visit uuid, p_lines jsonb, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE snap petatoe_p0913.expanded_catalog_snapshot%ROWTYPE; req public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; src_id bigint; dst_id bigint; src_name text; item jsonb; mapped record; remote jsonb; normalized jsonb:='[]'::jsonb; result jsonb; n integer; stock boolean; fresh boolean; unit_unknown integer:=0; posting_unknown integer:=0; unit_basis jsonb;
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
  unit_basis:=petatoe_p0913.approved_base_unit(mapped.daftra_id);
  IF unit_basis IS NULL AND NOT coalesce(mapped.review @> '{"unit_conversion_verified":true}'::jsonb,false) THEN unit_unknown:=unit_unknown+1; END IF;
  IF NOT coalesce(mapped.review @> '{"financial_posting_verified":true}'::jsonb,false) THEN posting_unknown:=posting_unknown+1; END IF;
  normalized:=normalized||jsonb_build_array(jsonb_build_object('productId',mapped.daftra_id::text,'quantity',(item->>'executedQuantity')::numeric,'netUnit',mapped.unit_price,'stock',stock,'expectedType',mapped.review->>'type','approvedUnitBasis',unit_basis));
 END LOOP;
 result:=petatoe_p0913.calculate_expanded_preview(normalized,snap.balances,dst_id);
 fresh:=snap.observed_at<=statement_timestamp() AND snap.observed_at>statement_timestamp()-interval '15 minutes';
 RETURN result||jsonb_build_object('storeId',dst_id::text,'sourceId',src_id::text,'branchId','1','executionDate',p_date::text,'observedAt',snap.observed_at,'snapshotFresh',fresh,'unitReviewPending',unit_unknown,'postingReviewPending',posting_unknown,'routeApproved',EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src_id AND r.store_id=dst_id),'inventoryPostingVerified',false,'itemBasis',normalized);
EXCEPTION WHEN OTHERS THEN
 RETURN jsonb_build_object('status','HOLD','reason',CASE WHEN SQLERRM ~ '^P0919_[A-Z_]+$' THEN SQLERRM ELSE 'P0919_MAPPING_OR_SNAPSHOT_HOLD' END,'dispatchAllowed',false,'financialApproved',false,'writeAttempts',0);
END $function$
;
COMMIT;