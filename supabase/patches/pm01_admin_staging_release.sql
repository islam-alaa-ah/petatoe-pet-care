-- PM01 administration-only staging catalogue. Consumer RPC is locked until a reviewed financial integration release.
CREATE SCHEMA petatoe_payment_private AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA petatoe_payment_private FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA petatoe_payment_private TO authenticated;
CREATE TABLE petatoe_payment_private.methods(
 id text PRIMARY KEY CHECK(id ~ '^[a-z0-9_-]{1,64}$'),
 name_ar text NOT NULL CHECK(char_length(btrim(name_ar)) BETWEEN 1 AND 80 AND name_ar=btrim(name_ar)),
 name_en text NOT NULL CHECK(char_length(btrim(name_en)) BETWEEN 1 AND 80 AND name_en=btrim(name_en)),
 route_kind text NOT NULL CHECK(route_kind IN ('cash','card','bank','unmapped')),
 legacy_value text UNIQUE,
 is_active boolean NOT NULL DEFAULT true,
 show_representative boolean NOT NULL DEFAULT false,
 show_driver boolean NOT NULL DEFAULT false,
 show_groomer boolean NOT NULL DEFAULT false,
 revision bigint NOT NULL DEFAULT 1 CHECK(revision>0),
 sort_order integer NOT NULL DEFAULT 100,
 created_by uuid, updated_by uuid,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE UNIQUE INDEX pm01_name_ar_unique ON petatoe_payment_private.methods(lower(name_ar));
CREATE UNIQUE INDEX pm01_name_en_unique ON petatoe_payment_private.methods(lower(name_en));
ALTER TABLE petatoe_payment_private.methods ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE petatoe_payment_private.methods FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO petatoe_payment_private.methods(id,name_ar,name_en,route_kind,legacy_value,show_representative,show_driver,show_groomer,sort_order) VALUES
 ('cash','نقدي','Cash','cash','نقدي',true,true,true,10),
 ('card','بطاقة / شبكة','Card / POS','card','بطاقة / شبكة',true,true,true,20),
 ('bank','تحويل بنكي','Bank transfer','bank','تحويل بنكي',true,true,true,30),
 ('website','الدفع عن طريق الموقع','Website payment','unmapped','الدفع عن طريق الموقع',true,true,true,40);

-- Distinguish employee function by current verified team binding, not broad app role.
-- The one unmatched field user must be resolved before the rollout; no guessed job.
CREATE FUNCTION petatoe_payment_private.audience() RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE u record; a text[]:='{}'; field_bound boolean;
BEGIN
 SELECT id,role::text role,representative_id INTO u FROM public.user_profiles WHERE id=auth.uid() AND is_active;
 IF NOT FOUND THEN RETURN a; END IF;
 IF u.role='super_admin' THEN RETURN ARRAY['management']; END IF;
 SELECT EXISTS(SELECT 1 FROM public.installation_user_technician_bindings b WHERE b.user_id=u.id) INTO field_bound;
 IF u.representative_id IS NOT NULL THEN a:=array_append(a,'representative'); END IF;
 IF field_bound THEN
  IF EXISTS(SELECT 1 FROM public.installation_user_technician_bindings b JOIN public.installation_teams t ON t.id=b.installation_team_id WHERE b.user_id=u.id AND NULLIF(b.normalized_technician_name,'') IS NOT NULL AND b.normalized_technician_name=public.normalize_installation_technician_name(t.driver_name)) THEN a:=array_append(a,'driver'); END IF;
  IF EXISTS(SELECT 1 FROM public.installation_user_technician_bindings b JOIN public.installation_teams t ON t.id=b.installation_team_id WHERE b.user_id=u.id AND NULLIF(b.normalized_technician_name,'') IS NOT NULL AND b.normalized_technician_name=public.normalize_installation_technician_name(t.groomer_name)) THEN a:=array_append(a,'groomer'); END IF;
 ELSIF u.representative_id IS NULL AND u.role IN ('chairman','sales_manager','sales_supervisor') THEN a:=array_append(a,'management');
 END IF;
 RETURN a;
END $f$;
CREATE FUNCTION petatoe_payment_private.list_methods(p_manage boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
DECLARE a text[]; result jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active) THEN RAISE EXCEPTION 'PM01_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 IF p_manage IS DISTINCT FROM true THEN RAISE EXCEPTION 'PM01_OPERATIONAL_ACTIVATION_PENDING' USING ERRCODE='42501'; END IF;
 IF p_manage IS TRUE THEN
  IF public.has_screen_permission('installationSettings','view') IS NOT TRUE THEN RAISE EXCEPTION 'PM01_SCOPE_DENIED' USING ERRCODE='42501';END IF;
 ELSE
  IF NOT EXISTS(SELECT 1 FROM unnest(ARRAY['installationRequestNew','installationRequests','installationExecution','installationCompletion','salesInvoices','contractsReceipts','contractsNew','contractsSettlements']) AS s(key) WHERE public.has_screen_permission(s.key,'view') IS TRUE) THEN RAISE EXCEPTION 'PM01_SCOPE_DENIED' USING ERRCODE='42501';END IF;
 END IF;
 a:=petatoe_payment_private.audience();
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',m.id,'name_ar',m.name_ar,'name_en',m.name_en,'route_kind',m.route_kind,'legacy_value',m.legacy_value,'is_active',m.is_active,'show_representative',m.show_representative,'show_driver',m.show_driver,'show_groomer',m.show_groomer,'revision',m.revision) ORDER BY m.sort_order,m.name_ar),'[]'::jsonb)
 INTO result FROM petatoe_payment_private.methods m
 WHERE p_manage IS TRUE OR (m.is_active AND ('management'=ANY(a) OR (m.show_representative AND 'representative'=ANY(a)) OR (m.show_driver AND 'driver'=ANY(a)) OR (m.show_groomer AND 'groomer'=ANY(a))));
 RETURN jsonb_build_object('methods',result,'audience',to_jsonb(a),'can_add',p_manage IS TRUE AND public.has_screen_permission('installationSettings','add'),'can_edit',p_manage IS TRUE AND public.has_screen_permission('installationSettings','edit'));
END $f$;
CREATE FUNCTION petatoe_payment_private.save_method(p_record jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE v_id text; v_ar text; v_en text; v_route text; v_revision bigint; m petatoe_payment_private.methods%ROWTYPE; k text; new_record boolean;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active) OR public.has_screen_permission('installationSettings','view') IS NOT TRUE THEN RAISE EXCEPTION 'PM01_SCOPE_DENIED' USING ERRCODE='42501';END IF;
 IF jsonb_typeof(p_record) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_record) x WHERE x NOT IN ('id','name_ar','name_en','route_kind','revision','is_active','show_representative','show_driver','show_groomer')) THEN RAISE EXCEPTION 'PM01_INVALID_INPUT';END IF;
 FOREACH k IN ARRAY ARRAY['is_active','show_representative','show_driver','show_groomer'] LOOP
  IF jsonb_typeof(p_record->k) IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'PM01_INVALID_INPUT';END IF;
 END LOOP;
 IF jsonb_typeof(p_record->'name_ar') IS DISTINCT FROM 'string' OR jsonb_typeof(p_record->'name_en') IS DISTINCT FROM 'string' OR jsonb_typeof(p_record->'route_kind') IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'PM01_INVALID_INPUT';END IF;
 v_id:=NULLIF(p_record->>'id',''); new_record:=v_id IS NULL; v_ar:=btrim(p_record->>'name_ar');v_en:=btrim(p_record->>'name_en');v_route:=p_record->>'route_kind';
 IF length(v_ar) NOT BETWEEN 1 AND 80 OR length(v_en) NOT BETWEEN 1 AND 80 OR v_ar ~ '[[:cntrl:]]' OR v_en ~ '[[:cntrl:]]' OR v_route NOT IN ('cash','card','bank','unmapped') THEN RAISE EXCEPTION 'PM01_INVALID_INPUT'; END IF;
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
END $f$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA petatoe_payment_private FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION petatoe_payment_private.list_methods(boolean),petatoe_payment_private.save_method(jsonb) TO authenticated;
CREATE FUNCTION public.appointment_payment_methods_v1(p_manage boolean DEFAULT false) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$ SELECT petatoe_payment_private.list_methods(p_manage) $f$;
CREATE FUNCTION public.save_appointment_payment_method_v1(p_record jsonb) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $f$ SELECT petatoe_payment_private.save_method(p_record) $f$;
REVOKE ALL ON FUNCTION public.appointment_payment_methods_v1(boolean),public.save_appointment_payment_method_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.appointment_payment_methods_v1(boolean),public.save_appointment_payment_method_v1(jsonb) TO authenticated;

NOTIFY pgrst, 'reload schema';
