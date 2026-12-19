-- P09.24 scoped read-only dependency manifest, active super administrators only.
CREATE FUNCTION public.appointment_delta_manifest_p0924(p_kind text,p_known_digest text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
DECLARE entries jsonb; screen text; digest text;
BEGIN
 IF p_known_digest IS NOT NULL AND p_known_digest !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'DELTA_DIGEST_INVALID' USING ERRCODE='22023'; END IF;
 IF p_kind='requests' THEN screen:='installationRequests';
 ELSIF p_kind='completion' THEN screen:='installationCompletion';
 ELSE RAISE EXCEPTION 'DELTA_KIND_INVALID' USING ERRCODE='22023'; END IF;
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') OR NOT public.has_screen_permission(screen,'view') THEN
  RAISE EXCEPTION 'DELTA_SCOPE_DENIED' USING ERRCODE='42501';
 END IF;
 IF p_kind='requests' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_array(x.id,x.sig) ORDER BY x.id),'[]'::jsonb) INTO entries FROM (
   SELECT r.id,encode(sha256(convert_to(jsonb_build_array(to_jsonb(r),to_jsonb(c),to_jsonb(q),to_jsonb(rep),to_jsonb(t),
     (SELECT jsonb_agg(jsonb_build_array(to_jsonb(s),to_jsonb(st)) ORDER BY s.id) FROM public.installation_request_services s LEFT JOIN public.installation_service_types st ON st.id=s.service_type_id WHERE s.installation_request_id=r.id)
   )::text,'UTF8')),'hex') sig
   FROM public.installation_requests r LEFT JOIN public.customers c ON c.id=r.customer_id LEFT JOIN public.quotations q ON q.id=r.quotation_id
   LEFT JOIN public.sales_representatives rep ON rep.id=r.representative_id LEFT JOIN public.installation_teams t ON t.id=r.installation_team_id
  ) x;
 ELSE
  WITH visible_visits AS MATERIALIZED (SELECT v.* FROM public.installation_execution_visits v),
  marker_rows AS MATERIALIZED (SELECT * FROM public.get_installation_completion_invoice_markers()),
  candidates AS MATERIALIZED (
    SELECT r.* FROM public.installation_requests r
    WHERE NOT EXISTS(SELECT 1 FROM marker_rows m WHERE m.installation_request_id=r.id AND m.installation_execution_visit_id IS NULL)
    AND (
      EXISTS(SELECT 1 FROM visible_visits v WHERE v.installation_request_id=r.id AND v.status IN ('بانتظار التأكيد','مؤكدة')
        AND NOT EXISTS(SELECT 1 FROM marker_rows m WHERE m.installation_execution_visit_id=v.id))
      OR (r.status='مكتمل' AND NOT EXISTS(SELECT 1 FROM visible_visits v WHERE v.installation_request_id=r.id AND v.status IN ('بانتظار التأكيد','مؤكدة')))
    )
  ),
  execution_files AS MATERIALIZED (SELECT f.installation_request_id,jsonb_agg(to_jsonb(f) ORDER BY f.id) rows FROM public.get_installation_completion_execution_files() f JOIN candidates r ON r.id=f.installation_request_id GROUP BY f.installation_request_id),
  markers AS MATERIALIZED (SELECT m.installation_request_id,jsonb_agg(to_jsonb(m) ORDER BY m.installation_execution_visit_id NULLS FIRST) rows FROM marker_rows m JOIN candidates r ON r.id=m.installation_request_id GROUP BY m.installation_request_id)
  SELECT coalesce(jsonb_agg(jsonb_build_array(x.id,x.sig) ORDER BY x.id),'[]'::jsonb) INTO entries FROM (
   SELECT r.id,encode(sha256(convert_to(jsonb_build_array(to_jsonb(r),to_jsonb(c),to_jsonb(tech),to_jsonb(rep),to_jsonb(t),ef.rows,m.rows,
     (SELECT jsonb_agg(to_jsonb(a) ORDER BY a.id) FROM public.installation_completion_reports a WHERE a.installation_request_id=r.id),
     (SELECT jsonb_agg(to_jsonb(a) ORDER BY a.id) FROM public.installation_completion_files a WHERE a.installation_request_id=r.id),
     (SELECT jsonb_agg(to_jsonb(a)) FROM public.installation_request_collection a WHERE a.installation_request_id=r.id),
     (SELECT jsonb_agg(jsonb_build_array(to_jsonb(s),to_jsonb(st)) ORDER BY s.id) FROM public.installation_request_services s LEFT JOIN public.installation_service_types st ON st.id=s.service_type_id WHERE s.installation_request_id=r.id),
     (SELECT jsonb_agg(jsonb_build_array(to_jsonb(v),to_jsonb(vt),
       (SELECT jsonb_agg(to_jsonb(vs) ORDER BY vs.id) FROM public.installation_execution_visit_services vs WHERE vs.visit_id=v.id),
       CASE WHEN v.status IN ('بانتظار التأكيد','مؤكدة') THEN (SELECT jsonb_agg(to_jsonb(qs) ORDER BY qs.request_service_id) FROM public.get_installation_execution_visit_quantity_summary(r.id,v.id) qs) END
     ) ORDER BY v.id) FROM visible_visits v LEFT JOIN public.installation_teams vt ON vt.id=v.installation_team_id WHERE v.installation_request_id=r.id)
   )::text,'UTF8')),'hex') sig
   FROM candidates r LEFT JOIN public.customers c ON c.id=r.customer_id LEFT JOIN public.installation_technicians tech ON tech.id=r.technician_id
   LEFT JOIN public.sales_representatives rep ON rep.id=r.representative_id LEFT JOIN public.installation_teams t ON t.id=r.installation_team_id
   LEFT JOIN execution_files ef ON ef.installation_request_id=r.id LEFT JOIN markers m ON m.installation_request_id=r.id
  ) x;
 END IF;
 digest:=encode(sha256(convert_to(entries::text,'UTF8')),'hex');
 RETURN jsonb_build_object('version',1,'kind',p_kind,'observedAt',statement_timestamp(),'digest',digest,'unchanged',coalesce(p_known_digest=digest,false),'entries',CASE WHEN p_known_digest=digest THEN NULL ELSE entries END);
END $f$;
REVOKE ALL ON FUNCTION public.appointment_delta_manifest_p0924(text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.appointment_delta_manifest_p0924(text,text) TO authenticated;
