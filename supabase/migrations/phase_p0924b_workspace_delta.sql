-- P09.24B: extend read-only manifest strategy to remaining operational appointment lists and invoice registry.
-- Existing RPCs, financial tables, writes and RLS policies remain unchanged.
CREATE FUNCTION public.workspace_delta_manifest_p0924b(p_kind text,p_known_digest text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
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
  signatures AS (
   SELECT r.id,jsonb_build_array(a.row,to_jsonb(r),to_jsonb(c),to_jsonb(q),to_jsonb(n),to_jsonb(rep),to_jsonb(t),h.rows,
    (SELECT jsonb_agg(jsonb_build_array(to_jsonb(s),to_jsonb(st)) ORDER BY s.id) FROM public.installation_request_services s LEFT JOIN public.installation_service_types st ON st.id=s.service_type_id WHERE s.installation_request_id=r.id),
    (SELECT jsonb_agg(to_jsonb(col)) FROM public.installation_request_collection col WHERE col.installation_request_id=r.id),
    (SELECT jsonb_agg(jsonb_build_array(to_jsonb(v),to_jsonb(vt),vh.rows,
     (SELECT jsonb_agg(to_jsonb(vs) ORDER BY vs.id) FROM public.installation_execution_visit_services vs WHERE vs.visit_id=v.id)) ORDER BY v.id) FROM public.installation_execution_visits v LEFT JOIN public.installation_teams vt ON vt.id=v.installation_team_id LEFT JOIN histories vh ON vh.installation_team_id=v.installation_team_id WHERE v.installation_request_id=r.id)
   ) value
   FROM candidates a JOIN public.installation_requests r ON r.id=a.id LEFT JOIN public.customers c ON c.id=r.customer_id LEFT JOIN public.quotations q ON q.id=r.quotation_id LEFT JOIN public.installation_neighborhoods n ON n.id=r.neighborhood_id LEFT JOIN public.sales_representatives rep ON rep.id=r.representative_id LEFT JOIN public.installation_teams t ON t.id=r.installation_team_id LEFT JOIN histories h ON h.installation_team_id=r.installation_team_id
  )
  SELECT coalesce(jsonb_agg(jsonb_build_array(id,encode(sha256(convert_to(value::text,'UTF8')),'hex')) ORDER BY id),'[]'::jsonb) INTO entries FROM signatures;
 END IF;
 digest:=encode(sha256(convert_to(entries::text,'UTF8')),'hex');
 RETURN jsonb_build_object('version',1,'kind',p_kind,'observedAt',statement_timestamp(),'digest',digest,'unchanged',coalesce(p_known_digest=digest,false),'entries',CASE WHEN p_known_digest=digest THEN NULL ELSE entries END);
END $f$;
REVOKE ALL ON FUNCTION public.workspace_delta_manifest_p0924b(text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.workspace_delta_manifest_p0924b(text,text) TO authenticated;
CREATE FUNCTION public.workspace_delta_rows_p0924b(p_kind text,p_ids text[])
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
DECLARE screen text; source_rows jsonb;
BEGIN
 screen:=CASE p_kind WHEN 'schedule' THEN 'installationSchedule' WHEN 'historicalInvoices' THEN 'salesInvoices' END;
 IF screen IS NULL OR p_ids IS NULL OR cardinality(p_ids)>75 OR EXISTS(SELECT 1 FROM unnest(p_ids) x WHERE x IS NULL OR CASE WHEN p_kind='schedule' THEN x !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' ELSE x !~ '^historical:[0-9a-f]{32}$' END) THEN RAISE EXCEPTION 'DELTA_INPUT_INVALID' USING ERRCODE='22023'; END IF;
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') OR NOT public.has_screen_permission(screen,'view') THEN RAISE EXCEPTION 'DELTA_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 IF cardinality(p_ids)=0 THEN RETURN '[]'::jsonb; END IF;
 source_rows:=CASE WHEN p_kind='schedule' THEN public.get_installation_schedule_global() ELSE public.sales_invoices_historical_registry_r44r38r20()->'rows' END;
 RETURN (SELECT coalesce(jsonb_agg(x ORDER BY ord),'[]'::jsonb) FROM jsonb_array_elements(source_rows) WITH ORDINALITY AS a(x,ord) WHERE x->>'id'=ANY(p_ids));
END $f$;
REVOKE ALL ON FUNCTION public.workspace_delta_rows_p0924b(text,text[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.workspace_delta_rows_p0924b(text,text[]) TO authenticated;
