-- CF09A: retired unscoped helper is not a supported user RPC.
DO $guard$
DECLARE f regprocedure:='public.vehicle_treasury_team_for_invoice(uuid)'::regprocedure;
BEGIN
 IF md5(pg_get_functiondef(f))<>'7a063faf1daa6cf468f702729d9a5f7f' THEN RAISE EXCEPTION 'CF09A_SOURCE_DRIFT'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p WHERE p.prokind='f' AND p.oid<>f AND p.prosrc ILIKE '%vehicle_treasury_team_for_invoice%') THEN RAISE EXCEPTION 'CF09A_CALLER_DRIFT'; END IF;
 IF EXISTS(SELECT 1 FROM pg_depend d WHERE d.refclassid='pg_proc'::regclass AND d.refobjid=f) THEN RAISE EXCEPTION 'CF09A_DEPENDENCY_DRIFT'; END IF;
END $guard$;
REVOKE EXECUTE ON FUNCTION public.vehicle_treasury_team_for_invoice(uuid) FROM PUBLIC, anon, authenticated;
DO $verify$
BEGIN
 IF has_function_privilege('authenticated','public.vehicle_treasury_team_for_invoice(uuid)','EXECUTE') OR has_function_privilege('anon','public.vehicle_treasury_team_for_invoice(uuid)','EXECUTE') OR NOT has_function_privilege('service_role','public.vehicle_treasury_team_for_invoice(uuid)','EXECUTE') THEN RAISE EXCEPTION 'CF09A_ACL_MISMATCH'; END IF;
END $verify$;
