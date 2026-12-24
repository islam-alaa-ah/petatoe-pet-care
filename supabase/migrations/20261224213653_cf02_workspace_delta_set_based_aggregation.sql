-- CF-02: set-based manifest aggregation. Preserve digest, authorization, and RPC signature.
DO $guard$ BEGIN IF md5(pg_get_functiondef('public.workspace_delta_manifest_p0924b(text,text)'::regprocedure)) <> 'd556de23ce394435d32cd3f752814d82' THEN RAISE EXCEPTION 'CF02_MANIFEST_BASELINE_CHANGED'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION public.workspace_delta_manifest_p0924b(p_kind text, p_known_digest text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE entries jsonb; screen text; digest text;
BEGIN
 screen:=CASE p_kind WHEN 'schedule' THEN 'installationSchedule' WHEN 'execution' THEN 'installationExecution' WHEN 'exceptions' THEN 'installationExceptions' WHEN 'salesInvoices' THEN 'salesInvoices' END;
 IF screen IS NULL OR (p_known_digest IS NOT NULL AND p_known_digest !~ '^[0-9a-f]{64}$') THEN RAISE EXCEPTION 'DELTA_INPUT_INVALID' USING ERRCODE='22023'; END IF;
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') OR NOT public.has_screen_permission(screen,'view') THEN RAISE EXCEPTION 'DELTA_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 IF p_kind='salesInvoices' THEN
  WITH historical AS MATERIALIZED (SELECT x AS row FROM jsonb_array_elements(public.sales_invoices_historical_registry_r44r38r20()->'rows') x),
  signatures AS (
   SELECT i.id::text id, jsonb_build_array(to_jsonb(i),to_jsonb(c),to_jsonb(rep),to_jsonb(ref),
    (SELECT jsonb_agg(to_jsonb(f) ORDER BY f.id) FROM public.installation_execution_files f WHERE f.installation_request_id=i.installation_request_id),
    (SELECT jsonb_agg(to_jsonb(a)) FROM public.installation_request_collection a WHERE a.installation_request_id=i.installation_request_id)) value
   FROM public.sales_invoices i LEFT JOIN public.customers c ON c.id=i.customer_id LEFT JOIN public.sales_representatives rep ON rep.id=i.representative_id LEFT JOIN public.sales_invoices ref ON ref.id=i.reference_sales_invoice_id
   UNION ALL SELECT row->>'id',row FROM historical
  )
  SELECT coalesce(jsonb_agg(jsonb_build_array(id,encode(sha256(convert_to(value::text,'UTF8')),'hex')) ORDER BY id),'[]'::jsonb) INTO entries FROM signatures;
 ELSIF p_kind='exceptions' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_array(r.id,encode(sha256(convert_to(jsonb_build_array(to_jsonb(r),to_jsonb(c),to_jsonb(t),
   (SELECT jsonb_agg(to_jsonb(v) ORDER BY v.created_at DESC,v.id) FROM public.installation_revisits v WHERE v.installation_request_id=r.id))::text,'UTF8')),'hex')) ORDER BY r.id),'[]'::jsonb) INTO entries
  FROM public.installation_requests r LEFT JOIN public.customers c ON c.id=r.customer_id LEFT JOIN public.installation_technicians t ON t.id=r.technician_id WHERE r.status IN ('مؤجل','متعذر');
 ELSE
  WITH schedule_rows AS MATERIALIZED (SELECT x AS row FROM jsonb_array_elements(CASE WHEN p_kind='schedule' THEN public.get_installation_schedule_global() ELSE '[]'::jsonb END) x),
  candidates AS MATERIALIZED (
   SELECT r.id,sc.row FROM public.installation_requests r JOIN schedule_rows sc ON sc.row->>'id'=r.id::text WHERE p_kind='schedule'
   UNION ALL
   SELECT r.id,NULL::jsonb FROM public.installation_requests r WHERE p_kind='execution' AND (r.installation_team_id IS NOT NULL OR r.assigned_technician_name IS NOT NULL)
    AND (EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.installation_request_id=r.id AND v.status IN ('مجدولة','قيد التنفيذ','بانتظار التأكيد')) OR NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.installation_request_id=r.id))
  ),
  histories AS MATERIALIZED (SELECT h.installation_team_id,jsonb_agg(to_jsonb(h) ORDER BY h.effective_from,h.id) rows FROM public.installation_team_assignment_history h GROUP BY h.installation_team_id),
  candidate_ids AS MATERIALIZED (SELECT DISTINCT id FROM candidates),
  service_groups AS MATERIALIZED (
    SELECT s.installation_request_id, jsonb_agg(jsonb_build_array(to_jsonb(s),to_jsonb(st)) ORDER BY s.id) rows
    FROM public.installation_request_services s JOIN candidate_ids ci ON ci.id=s.installation_request_id
    LEFT JOIN public.installation_service_types st ON st.id=s.service_type_id GROUP BY s.installation_request_id
  ),
  collection_groups AS MATERIALIZED (
    SELECT col.installation_request_id,jsonb_agg(to_jsonb(col)) rows FROM public.installation_request_collection col
    JOIN candidate_ids ci ON ci.id=col.installation_request_id GROUP BY col.installation_request_id
  ),
  visit_base AS MATERIALIZED (
    SELECT v.* FROM public.installation_execution_visits v JOIN candidate_ids ci ON ci.id=v.installation_request_id
  ),
  visit_service_groups AS MATERIALIZED (
    SELECT vs.visit_id,jsonb_agg(to_jsonb(vs) ORDER BY vs.id) rows FROM public.installation_execution_visit_services vs
    JOIN visit_base v ON v.id=vs.visit_id GROUP BY vs.visit_id
  ),
  visit_groups AS MATERIALIZED (
    SELECT v.installation_request_id,jsonb_agg(jsonb_build_array(to_jsonb(v),to_jsonb(vt),vh.rows,vsg.rows) ORDER BY v.id) rows
    FROM visit_base v LEFT JOIN public.installation_teams vt ON vt.id=v.installation_team_id
    LEFT JOIN histories vh ON vh.installation_team_id=v.installation_team_id LEFT JOIN visit_service_groups vsg ON vsg.visit_id=v.id
    GROUP BY v.installation_request_id
  ),
  signatures AS (
   SELECT r.id,jsonb_build_array(a.row,to_jsonb(r),to_jsonb(c),to_jsonb(q),to_jsonb(n),to_jsonb(rep),to_jsonb(t),h.rows,
    sg.rows,cg.rows,vg.rows
   ) value
   FROM candidates a JOIN public.installation_requests r ON r.id=a.id LEFT JOIN public.customers c ON c.id=r.customer_id LEFT JOIN public.quotations q ON q.id=r.quotation_id LEFT JOIN public.installation_neighborhoods n ON n.id=r.neighborhood_id LEFT JOIN public.sales_representatives rep ON rep.id=r.representative_id LEFT JOIN public.installation_teams t ON t.id=r.installation_team_id LEFT JOIN histories h ON h.installation_team_id=r.installation_team_id
   LEFT JOIN service_groups sg ON sg.installation_request_id=r.id LEFT JOIN collection_groups cg ON cg.installation_request_id=r.id LEFT JOIN visit_groups vg ON vg.installation_request_id=r.id
  )
  SELECT coalesce(jsonb_agg(jsonb_build_array(id,encode(sha256(convert_to(value::text,'UTF8')),'hex')) ORDER BY id),'[]'::jsonb) INTO entries FROM signatures;
 END IF;
 digest:=encode(sha256(convert_to(entries::text,'UTF8')),'hex');
 RETURN jsonb_build_object('version',1,'kind',p_kind,'observedAt',statement_timestamp(),'digest',digest,'unchanged',coalesce(p_known_digest=digest,false),'entries',CASE WHEN p_known_digest=digest THEN NULL ELSE entries END);
END $function$
;
DO $check$ BEGIN IF has_function_privilege('anon','public.workspace_delta_manifest_p0924b(text,text)','EXECUTE') OR NOT has_function_privilege('authenticated','public.workspace_delta_manifest_p0924b(text,text)','EXECUTE') THEN RAISE EXCEPTION 'CF02_MANIFEST_ACL_CHANGED'; END IF; END $check$;
