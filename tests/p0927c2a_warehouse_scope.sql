BEGIN;
DO $test$ DECLARE actor uuid; v jsonb; BEGIN
 IF has_function_privilege('anon','public.daftra_p0927_inventory_scope(uuid)','execute') OR NOT has_function_privilege('authenticated','public.daftra_p0927_inventory_scope(uuid)','execute') THEN RAISE EXCEPTION 'ACL';END IF;
 BEGIN
 PERFORM set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000027',true);
 PERFORM set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000027","role":"authenticated"}',true);
 PERFORM public.daftra_p0927_inventory_scope('00000000-0000-4000-8000-000000000028'); RAISE EXCEPTION 'UNAUTHORIZED';
 EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 SELECT id INTO actor FROM public.user_profiles WHERE is_active AND role='super_admin' ORDER BY id LIMIT 1;
 IF actor IS NULL THEN RAISE EXCEPTION 'NO_ADMIN';END IF;
 PERFORM set_config('request.jwt.claim.sub',actor::text,true);PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',actor,'role','authenticated')::text,true);
 IF public.has_screen_permission('daftraInventory','view') IS NOT TRUE THEN RAISE EXCEPTION 'ADMIN_SCREEN_UNAVAILABLE';END IF;
 v:=public.daftra_p0927_inventory_scope('00000000-0000-4000-8000-000000000028');
 IF v IS DISTINCT FROM '{"code":"P0927_INVENTORY_SCOPE_HOLD","writeAllowed":false}'::jsonb THEN RAISE EXCEPTION 'UNKNOWN_SCOPE';END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE public.daftra_p0927_inventory_scope(f.issue)->>'code'<>'P0927_INVENTORY_SCOPE_HOLD') THEN RAISE EXCEPTION 'SERVICE_SCOPE_EXPOSED';END IF;
END $test$;
SELECT 'P0927C2A_SQL_4_PASS' AS result;
ROLLBACK;
