BEGIN;
-- P09.20BC2 R2: scoped read-only server port; preserve private table grants.
CREATE FUNCTION public.daftra_p0920_appointment_read_port(p_actor uuid,p_request_number text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE;
 request_data jsonb; visit_data jsonb; lines jsonb; visit_lines jsonb; customer_data jsonb; links jsonb; receipt jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN
  RAISE EXCEPTION 'P0920_READ_DENIED' USING ERRCODE='42501';
 END IF;
 IF p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' THEN RAISE EXCEPTION 'P0920_READ_INPUT' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM public.installation_requests WHERE request_number=p_request_number)<>1 THEN RETURN NULL; END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE request_number=p_request_number;
 IF r.customer_id IS NULL OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=r.id)<>1
 OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=r.id)
 OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=r.id) THEN RETURN NULL; END IF;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE installation_request_id=r.id;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.confirmed_at IS NOT NULL OR v.completed_at IS NULL THEN RETURN NULL; END IF;
 request_data:=jsonb_build_object('id',r.id,'request_number',r.request_number,'customer_id',r.customer_id,'discount_type',r.discount_type,'discount_value',r.discount_value,'discount_amount',r.discount_amount,'total_services_amount',r.total_services_amount,'tax_rate',r.tax_rate,'tax_amount',r.tax_amount,'final_amount',r.final_amount);
 visit_data:=jsonb_build_object('id',v.id,'status',v.status,'completed_at',v.completed_at,'confirmed_at',v.confirmed_at);
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'quantity',x.quantity,'unit_price',x.unit_price,'line_total',x.line_total) ORDER BY x.id),'[]'::jsonb) INTO lines
 FROM (SELECT id,quantity,unit_price,line_total FROM public.installation_request_services WHERE installation_request_id=r.id ORDER BY id LIMIT 21) x;
 IF jsonb_array_length(lines) NOT BETWEEN 1 AND 20 THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('request_service_id',x.request_service_id,'scheduled_quantity',x.scheduled_quantity,'executed_quantity',x.executed_quantity) ORDER BY x.request_service_id,x.id),'[]'::jsonb) INTO visit_lines
 FROM (SELECT id,request_service_id,scheduled_quantity,executed_quantity FROM public.installation_execution_visit_services WHERE visit_id=v.id ORDER BY request_service_id,id LIMIT 21) x;
 IF jsonb_array_length(visit_lines)<>jsonb_array_length(lines) OR EXISTS(
  SELECT 1 FROM public.installation_execution_visit_services vs LEFT JOIN public.installation_request_services rs ON rs.id=vs.request_service_id AND rs.installation_request_id=r.id WHERE vs.visit_id=v.id AND rs.id IS NULL
 ) OR EXISTS(SELECT 1 FROM public.installation_execution_visit_services WHERE visit_id=v.id GROUP BY request_service_id HAVING count(*)<>1) THEN RETURN NULL; END IF;
 SELECT jsonb_build_object('customer_name',c.customer_name,'phone',c.phone,'normalized_phone',c.normalized_phone,'secondary_phone',c.secondary_phone) INTO customer_data FROM public.customers c WHERE c.id=r.customer_id;
 IF customer_data IS NULL THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(l.daftra_id::text ORDER BY l.daftra_id),'[]'::jsonb) INTO links FROM public.daftra_customer_links l WHERE l.crm_id=r.customer_id AND l.branch_id=1;
 IF jsonb_array_length(links)>1 THEN RETURN NULL; END IF;
 SELECT jsonb_build_object('event_id',e.event_id,'new_amount',e.new_amount,'new_method',e.new_method,'new_collected_at',e.new_collected_at) INTO receipt
 FROM public.installation_collection_events e WHERE e.request_id=r.id ORDER BY e.event_id DESC LIMIT 1;
 RETURN jsonb_build_object('scopeReady',true,'requestNumber',r.request_number,'request',request_data,'visit',visit_data,'lines',lines,'visitLines',visit_lines,'customer',customer_data,'linkedId',links->>0,'collection',receipt);
END $f$;
REVOKE ALL ON FUNCTION public.daftra_p0920_appointment_read_port(uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0920_appointment_read_port(uuid,text) TO service_role;
COMMENT ON FUNCTION public.daftra_p0920_appointment_read_port(uuid,text) IS 'Server-only scoped read for appointment preflight. Edge Function authenticates actor before passing it; no client access, no table grants, no writing. Raw identity stays server-side.';

DO $t$
DECLARE a uuid; s jsonb; sample record; n int:=0; prior_role text;
BEGIN
 IF has_function_privilege('anon','public.daftra_p0920_appointment_read_port(uuid,text)','EXECUTE') OR has_function_privilege('authenticated','public.daftra_p0920_appointment_read_port(uuid,text)','EXECUTE') OR NOT has_function_privilege('service_role','public.daftra_p0920_appointment_read_port(uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'GRANT_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(ARRAY['daftra_customer_links','daftra_invoice_issue_requests','installation_collection_events']) t WHERE has_table_privilege('service_role',format('public.%I',t),'SELECT')) THEN RAISE EXCEPTION 'TABLE_GRANT_HOLD'; END IF;
 SELECT id INTO STRICT a FROM public.user_profiles WHERE is_active AND role='super_admin' ORDER BY id LIMIT 1;
 BEGIN PERFORM public.daftra_p0920_appointment_read_port(a,'INS-2000-000001'); RAISE EXCEPTION 'UNEXPECTED_ALLOW'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claim.role','service_role',true);
 PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
 BEGIN PERFORM public.daftra_p0920_appointment_read_port(NULL,'INS-2000-000001'); RAISE EXCEPTION 'UNEXPECTED_NULL_ACTOR'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.daftra_p0920_appointment_read_port(a,'invalid'); RAISE EXCEPTION 'UNEXPECTED_INPUT'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF public.daftra_p0920_appointment_read_port(a,'INS-2000-000000') IS NOT NULL THEN RAISE EXCEPTION 'UNEXPECTED_SCOPE'; END IF;
 -- Read up to two real pending eligible scopes without exporting identity or values.
 FOR sample IN SELECT r.request_number FROM public.installation_requests r JOIN public.installation_execution_visits v ON v.installation_request_id=r.id WHERE v.status='بانتظار التأكيد' AND v.confirmed_at IS NULL AND v.completed_at IS NOT NULL AND (SELECT count(*) FROM public.installation_execution_visits q WHERE q.installation_request_id=r.id)=1 AND NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.installation_request_id=r.id) AND NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests i WHERE i.request_id=r.id) ORDER BY v.completed_at DESC LIMIT 2 LOOP
  s:=public.daftra_p0920_appointment_read_port(a,sample.request_number);
  IF s->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR s->>'requestNumber' IS DISTINCT FROM sample.request_number OR jsonb_array_length(s->'lines')<>jsonb_array_length(s->'visitLines') THEN RAISE EXCEPTION 'LIVE_SCOPE_SHAPE_HOLD'; END IF;
  IF s IS DISTINCT FROM public.daftra_p0920_appointment_read_port(a,sample.request_number) THEN RAISE EXCEPTION 'SNAPSHOT_MISMATCH'; END IF;
  n:=n+1;
 END LOOP;
 IF n<1 THEN RAISE EXCEPTION 'NO_REAL_SCOPE_TEST'; END IF;
END $t$;
ROLLBACK;