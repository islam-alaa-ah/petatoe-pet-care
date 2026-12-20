BEGIN;
DO $test$ DECLARE u uuid; x jsonb; BEGIN
 IF has_function_privilege('anon','public.daftra_p0927_warehouse_workflow(uuid,uuid,text,jsonb)','EXECUTE') OR has_function_privilege('authenticated','public.daftra_p0927_warehouse_workflow(uuid,uuid,text,jsonb)','EXECUTE') OR NOT has_function_privilege('service_role','public.daftra_p0927_warehouse_workflow(uuid,uuid,text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'ACL';END IF;
 IF has_table_privilege('authenticated','petatoe_p0913.warehouse_actions','SELECT') OR has_table_privilege('service_role','petatoe_p0913.warehouse_actions','INSERT') OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='petatoe_p0913.warehouse_actions'::regclass) THEN RAISE EXCEPTION 'RLS';END IF;
 BEGIN PERFORM public.daftra_p0927_warehouse_workflow('00000000-0000-4000-8000-000000000027','00000000-0000-4000-8000-000000000028','read');RAISE EXCEPTION 'UNAUTHORIZED';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 SELECT id INTO STRICT u FROM public.user_profiles WHERE is_active AND role='super_admin' ORDER BY id LIMIT 1;
 x:=public.daftra_p0927_warehouse_workflow(u,'00000000-0000-4000-8000-000000000028','request');IF x->>'code'<>'P0927_WORKFLOW_SCOPE_HOLD' THEN RAISE EXCEPTION 'UNKNOWN_SCOPE';END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE public.daftra_p0927_warehouse_workflow(u,f.issue,'read')->>'code'<>'P0927_WORKFLOW_SCOPE_HOLD') THEN RAISE EXCEPTION 'SERVICE_SCOPE';END IF;
END $test$;
SELECT 'P0927C2B_SQL_5_PASS' AS result;
ROLLBACK;
