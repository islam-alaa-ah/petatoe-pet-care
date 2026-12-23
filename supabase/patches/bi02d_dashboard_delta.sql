-- BI-02D: read-only manifests and bounded grouped rows, invoker/RLS.
CREATE FUNCTION public.daftra_bi_delta_v1(p_kind text,p_ids uuid[] DEFAULT NULL,p_known_digest text DEFAULT NULL,p_scope_mode text DEFAULT 'none',p_rep_ids uuid[] DEFAULT '{}'::uuid[])
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $fn$
DECLARE result jsonb; entries jsonb; digest text; is_admin boolean;
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('biOperations','biHistory') OR p_scope_mode IS NULL OR p_scope_mode NOT IN ('all','selected','none') OR
    (p_ids IS NOT NULL AND (cardinality(p_ids)>75 OR array_position(p_ids,NULL) IS NOT NULL)) OR
    (p_known_digest IS NOT NULL AND p_known_digest !~ '^[0-9a-f]{64}$') THEN
  RAISE EXCEPTION 'BI_DELTA_INVALID' USING ERRCODE='22023';
 END IF;
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active) OR
    NOT public.has_screen_permission('daftraExecutive','view') OR NOT public.has_screen_permission('salesInvoices','view') OR
    NOT public.has_screen_permission('installationCompletion','view') THEN
  RAISE EXCEPTION 'BI_DELTA_DENIED' USING ERRCODE='42501';
 END IF;
 is_admin:=public.current_user_role()='super_admin'::public.app_role;
 IF p_kind='biHistory' AND (NOT is_admin OR p_scope_mode<>'all') THEN RAISE EXCEPTION 'BI_HISTORY_DENIED' USING ERRCODE='42501';END IF;
 IF p_kind='biOperations' THEN
  WITH requests AS MATERIALIZED (
   SELECT r.id,r.customer_id,r.representative_id FROM public.installation_requests r
   WHERE (p_ids IS NULL OR r.id=ANY(p_ids)) AND public.can_access_representative(r.representative_id)
    AND (p_scope_mode='all' OR (p_scope_mode='selected' AND r.representative_id=ANY(coalesce(p_rep_ids,'{}'::uuid[]))))
  ), visits AS MATERIALIZED (
   SELECT v.id,v.installation_request_id,v.scheduled_date,v.scheduled_time,v.status,v.completed_at,v.installation_team_id,
     jsonb_build_object('id',r.id,'customer_id',r.customer_id,'representative_id',r.representative_id) request
   FROM public.installation_execution_visits v JOIN requests r ON r.id=v.installation_request_id
  ), sales AS MATERIALIZED (
   SELECT s.id,s.installation_request_id,s.installation_execution_visit_id,s.invoice_number,s.invoice_amount,s.final_amount,s.tax_rate,s.is_without_invoice,s.status,s.source_type,s.representative_id
   FROM public.sales_invoices s JOIN visits v ON v.id=s.installation_execution_visit_id AND v.installation_request_id=s.installation_request_id
   WHERE s.status='صادرة' AND s.source_type='installation' AND public.can_access_representative(s.representative_id)
   AND (p_scope_mode='all' OR (p_scope_mode='selected' AND s.representative_id=ANY(coalesce(p_rep_ids,'{}'::uuid[]))))
  ), vg AS (SELECT installation_request_id id,jsonb_agg(to_jsonb(v) ORDER BY v.id) data FROM visits v GROUP BY 1),
  sg AS (SELECT installation_request_id id,jsonb_agg(to_jsonb(s) ORDER BY s.id) data FROM sales s GROUP BY 1),
  lg AS (SELECT s.installation_request_id id,jsonb_agg(jsonb_build_object('id',l.id,'sales_invoice_id',l.sales_invoice_id,'service_type_id',l.service_type_id,'quantity',l.quantity) ORDER BY l.id) data
    FROM public.sales_invoice_services l JOIN sales s ON s.id=l.sales_invoice_id GROUP BY 1),
  cg AS (SELECT c.installation_request_id id,jsonb_agg(jsonb_build_object('installation_request_id',c.installation_request_id,'amount_collected',c.amount_collected) ORDER BY c.installation_request_id) data
    FROM public.installation_request_collection c JOIN vg ON vg.id=c.installation_request_id GROUP BY 1)
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',vg.id,'visits',vg.data,'sales',coalesce(sg.data,'[]'::jsonb),'lines',coalesce(lg.data,'[]'::jsonb),'collections',coalesce(cg.data,'[]'::jsonb)) ORDER BY vg.id),'[]'::jsonb)
   INTO result FROM vg LEFT JOIN sg USING(id) LEFT JOIN lg USING(id) LEFT JOIN cg USING(id);
 ELSE
  -- Historical import data: aggregate by batch/day/service; no names or customer identifiers.
  WITH grouped AS (
   SELECT h.batch_id,h.sales_date,h.record_type,h.service_type_id,
   CASE WHEN h.item_is_unspecified THEN NULL ELSE nullif(btrim(h.item_name_display),'') END AS service_name,
   coalesce(sum(h.quantity),0) quantity,coalesce(sum(h.sales_inclusive),0) gross,count(*) n
   FROM public.appointment_historical_sales_rows h JOIN public.appointment_historical_sales_import_batches b ON b.id=h.batch_id
   WHERE b.status IN ('completed','partial') AND h.record_type IN ('invoice_line','cash_aggregate')
     AND (p_ids IS NULL OR h.batch_id=ANY(p_ids))
   GROUP BY 1,2,3,4,5
  ), by_batch AS (
   SELECT batch_id,jsonb_agg(jsonb_build_object('date',sales_date,'type',record_type,'service_id',service_type_id,'service_name',service_name,'quantity',quantity,'gross',gross,'count',n)
   ORDER BY sales_date,record_type,service_type_id,service_name) data FROM grouped GROUP BY 1
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',batch_id,'history',data) ORDER BY batch_id),'[]'::jsonb) INTO result FROM by_batch;
 END IF;
 IF p_ids IS NOT NULL THEN RETURN result; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_array(x->>'id',encode(sha256(convert_to(x::text,'UTF8')),'hex')) ORDER BY x->>'id'),'[]'::jsonb) INTO entries FROM jsonb_array_elements(result) x;
 digest:=encode(sha256(convert_to(entries::text,'UTF8')),'hex');
 RETURN jsonb_build_object('version',1,'kind',p_kind,'observedAt',statement_timestamp(),'digest',digest,'unchanged',coalesce(p_known_digest=digest,false),'entries',CASE WHEN p_known_digest=digest THEN NULL ELSE entries END);
END $fn$;
REVOKE ALL ON FUNCTION public.daftra_bi_delta_v1(text,uuid[],text,text,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_bi_delta_v1(text,uuid[],text,text,uuid[]) TO authenticated;
COMMENT ON FUNCTION public.daftra_bi_delta_v1(text,uuid[],text,text,uuid[]) IS 'Read-only, RLS-preserving executive dashboard manifest and bounded request/batch payloads. No transactional writes.';
