
-- Execute only after the draft DDL, within the same rollback transaction.
SELECT set_config('request.jwt.claim.sub',(SELECT id::text FROM public.user_profiles WHERE is_active AND role='super_admin' ORDER BY id LIMIT 1),true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE x jsonb; p jsonb:='{"id":"","name_ar":"اختبار مؤقت","name_en":"Temporary PM fixture","route_kind":"bank","is_active":true,"show_representative":false,"show_driver":true,"show_groomer":false}'; n int:=0;
BEGIN
 IF jsonb_array_length(public.appointment_payment_methods_v1(true)->'methods')<>4 THEN RAISE EXCEPTION 'seed mismatch';END IF;n:=n+1;
 x:=public.save_appointment_payment_method_v1(p); IF x->>'id' NOT LIKE 'pm_%' OR x->>'revision'<>'1' THEN RAISE EXCEPTION 'add mismatch';END IF;n:=n+1;
 PERFORM set_config('pm.test_id',x->>'id',true);
 BEGIN PERFORM public.save_appointment_payment_method_v1(p);RAISE EXCEPTION 'duplicate accepted';EXCEPTION WHEN unique_violation THEN n:=n+1;END;
 p:=p||x||'{"show_groomer":true}'::jsonb;x:=public.save_appointment_payment_method_v1(p);IF x->>'revision'<>'2' THEN RAISE EXCEPTION 'update mismatch';END IF;n:=n+1;
 BEGIN PERFORM public.save_appointment_payment_method_v1(p);RAISE EXCEPTION 'stale accepted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'PM01_STALE_OR_ROUTE_IMMUTABLE' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.save_appointment_payment_method_v1(p||x||'{"route_kind":"cash"}');RAISE EXCEPTION 'route changed';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'PM01_STALE_OR_ROUTE_IMMUTABLE' THEN RAISE;END IF;n:=n+1;END;
 PERFORM public.save_appointment_payment_method_v1(p||x||'{"show_groomer":false}'::jsonb);n:=n+1;
 PERFORM set_config('pm.admin_checks',n::text,true);
END $test$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub',(SELECT u.id::text FROM public.user_profiles u JOIN public.installation_user_technician_bindings b ON b.user_id=u.id JOIN public.installation_teams t ON t.id=b.installation_team_id WHERE u.is_active AND b.normalized_technician_name=public.normalize_installation_technician_name(t.driver_name) ORDER BY u.id LIMIT 1),true);
SET LOCAL ROLE authenticated;
DO $test$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.appointment_payment_methods_v1(false)->'methods') v WHERE v->>'id'=current_setting('pm.test_id')) THEN RAISE EXCEPTION 'driver cannot see method';END IF;
 BEGIN PERFORM public.appointment_payment_methods_v1(true);RAISE EXCEPTION 'settings visible';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.save_appointment_payment_method_v1('{}');RAISE EXCEPTION 'unauthorized save';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $test$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub',(SELECT u.id::text FROM public.user_profiles u JOIN public.installation_user_technician_bindings b ON b.user_id=u.id JOIN public.installation_teams t ON t.id=b.installation_team_id WHERE u.is_active AND b.normalized_technician_name=public.normalize_installation_technician_name(t.groomer_name) ORDER BY u.id LIMIT 1),true);
SET LOCAL ROLE authenticated;
DO $test$ BEGIN IF EXISTS(SELECT 1 FROM jsonb_array_elements(public.appointment_payment_methods_v1(false)->'methods') v WHERE v->>'id'=current_setting('pm.test_id')) THEN RAISE EXCEPTION 'groomer sees hidden method';END IF;END $test$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
SET LOCAL ROLE authenticated;
DO $test$ BEGIN BEGIN PERFORM public.appointment_payment_methods_v1(false);RAISE EXCEPTION 'unknown actor allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $test$;
RESET ROLE;
SELECT current_setting('pm.admin_checks') admin_checks,5 other_checks,NOT has_table_privilege('authenticated','petatoe_payment_private.methods','SELECT') raw_denied,NOT has_function_privilege('anon','public.appointment_payment_methods_v1(boolean)','EXECUTE') anon_denied;
