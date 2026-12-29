-- PM01F: add a distinct deferred settlement setting, not a receipt route.
DO $guard$ BEGIN
 IF EXISTS(SELECT 1 FROM petatoe_payment_private.methods WHERE id='deferred' OR route_kind='deferred' OR name_ar='آجل' OR lower(name_en)='deferred') THEN RAISE EXCEPTION 'PM01_DEFERRED_ALREADY_EXISTS';END IF;
 IF position('PM01_OPERATIONAL_ACTIVATION_PENDING' in pg_get_functiondef('petatoe_payment_private.list_methods(boolean)'::regprocedure))=0 THEN RAISE EXCEPTION 'PM01_OPERATIONAL_GATE_CHANGED';END IF;
END $guard$;
ALTER TABLE petatoe_payment_private.methods DROP CONSTRAINT methods_route_kind_check;
ALTER TABLE petatoe_payment_private.methods ADD CONSTRAINT methods_route_kind_check CHECK(route_kind IN ('cash','card','bank','unmapped','deferred') AND (route_kind='deferred')=(id='deferred'));
INSERT INTO petatoe_payment_private.methods(id,name_ar,name_en,route_kind,is_active,show_representative,show_driver,show_groomer,sort_order) VALUES('deferred','آجل','Deferred','deferred',true,false,false,false,50);
CREATE OR REPLACE FUNCTION petatoe_payment_private.save_method(p_record jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_id text; v_ar text; v_en text; v_route text; v_revision bigint; m petatoe_payment_private.methods%ROWTYPE; k text; new_record boolean;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active) OR public.has_screen_permission('installationSettings','view') IS NOT TRUE THEN RAISE EXCEPTION 'PM01_SCOPE_DENIED' USING ERRCODE='42501';END IF;
 IF jsonb_typeof(p_record) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_record) x WHERE x NOT IN ('id','name_ar','name_en','route_kind','revision','is_active','show_representative','show_driver','show_groomer')) THEN RAISE EXCEPTION 'PM01_INVALID_INPUT';END IF;
 FOREACH k IN ARRAY ARRAY['is_active','show_representative','show_driver','show_groomer'] LOOP
  IF jsonb_typeof(p_record->k) IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'PM01_INVALID_INPUT';END IF;
 END LOOP;
 IF jsonb_typeof(p_record->'name_ar') IS DISTINCT FROM 'string' OR jsonb_typeof(p_record->'name_en') IS DISTINCT FROM 'string' OR jsonb_typeof(p_record->'route_kind') IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'PM01_INVALID_INPUT';END IF;
 v_id:=NULLIF(p_record->>'id',''); new_record:=v_id IS NULL; v_ar:=btrim(p_record->>'name_ar');v_en:=btrim(p_record->>'name_en');v_route:=p_record->>'route_kind';
 IF length(v_ar) NOT BETWEEN 1 AND 80 OR length(v_en) NOT BETWEEN 1 AND 80 OR v_ar ~ '[[:cntrl:]]' OR v_en ~ '[[:cntrl:]]' OR (v_route NOT IN ('cash','card','bank','unmapped','deferred') OR (v_route='deferred' AND v_id IS DISTINCT FROM 'deferred')) THEN RAISE EXCEPTION 'PM01_INVALID_INPUT'; END IF;
 IF new_record THEN
  IF public.has_screen_permission('installationSettings','add') IS NOT TRUE THEN RAISE EXCEPTION 'PM01_SCOPE_DENIED' USING ERRCODE='42501';END IF;
  INSERT INTO petatoe_payment_private.methods(id,name_ar,name_en,route_kind,is_active,show_representative,show_driver,show_groomer,created_by,updated_by)
  VALUES('pm_'||replace(gen_random_uuid()::text,'-',''),v_ar,v_en,v_route,(p_record->>'is_active')::boolean,(p_record->>'show_representative')::boolean,(p_record->>'show_driver')::boolean,(p_record->>'show_groomer')::boolean,auth.uid(),auth.uid()) RETURNING * INTO m;
 ELSE
  IF public.has_screen_permission('installationSettings','edit') IS NOT TRUE THEN RAISE EXCEPTION 'PM01_SCOPE_DENIED' USING ERRCODE='42501';END IF;
  IF coalesce(p_record->>'revision','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'PM01_INVALID_REVISION';END IF;
  v_revision:=(p_record->>'revision')::bigint;
  UPDATE petatoe_payment_private.methods SET name_ar=v_ar,name_en=v_en,is_active=(p_record->>'is_active')::boolean,show_representative=(p_record->>'show_representative')::boolean,show_driver=(p_record->>'show_driver')::boolean,show_groomer=(p_record->>'show_groomer')::boolean,revision=revision+1,updated_by=auth.uid(),updated_at=clock_timestamp()
  WHERE id=v_id AND revision=v_revision AND route_kind=v_route RETURNING * INTO m;
  IF NOT FOUND THEN RAISE EXCEPTION 'PM01_STALE_OR_ROUTE_IMMUTABLE';END IF;
 END IF;
 RETURN jsonb_build_object('id',m.id,'revision',m.revision);
END $function$
;
NOTIFY pgrst, 'reload schema';
