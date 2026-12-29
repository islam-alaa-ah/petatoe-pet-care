-- PM01 administrative release acceptance (read-only rollback).
BEGIN;
SELECT set_config('request.jwt.claim.sub',(SELECT id::text FROM public.user_profiles WHERE is_active AND role='super_admin' ORDER BY id LIMIT 1),true);
SET LOCAL ROLE authenticated;
DO $test$ BEGIN
 IF jsonb_array_length(public.appointment_payment_methods_v1(true)->'methods')<4 THEN RAISE EXCEPTION 'PM01_SEED_MISSING';END IF;
 BEGIN PERFORM public.appointment_payment_methods_v1(false);RAISE EXCEPTION 'PM01_CONSUMER_ENABLED';EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'PM01_OPERATIONAL_ACTIVATION_PENDING' THEN RAISE;END IF;END;
 BEGIN PERFORM public.appointment_payment_methods_v1(NULL);RAISE EXCEPTION 'PM01_NULL_BYPASS';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $test$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub',(SELECT id::text FROM public.user_profiles WHERE is_active AND role='viewer' ORDER BY id LIMIT 1),true);
SET LOCAL ROLE authenticated;
DO $test$ BEGIN
 BEGIN PERFORM public.appointment_payment_methods_v1(true);RAISE EXCEPTION 'PM01_MANAGE_SCOPE';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.save_appointment_payment_method_v1('{}');RAISE EXCEPTION 'PM01_WRITE_SCOPE';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END $test$;
RESET ROLE;
DO $test$ BEGIN IF has_table_privilege('authenticated','petatoe_payment_private.methods','SELECT') OR has_function_privilege('anon','public.appointment_payment_methods_v1(boolean)','EXECUTE') THEN RAISE EXCEPTION 'PM01_ACL';END IF;END $test$;
SELECT 'PM01_ADMIN_GATE_PASS' result;
ROLLBACK;
