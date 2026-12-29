SELECT set_config('request.jwt.claim.sub',(SELECT id::text FROM public.user_profiles WHERE is_active AND role='super_admin' ORDER BY id LIMIT 1),true);
SET LOCAL ROLE authenticated;
DO $test$ DECLARE x jsonb;r jsonb;n int:=0; BEGIN
 SELECT v INTO r FROM jsonb_array_elements(public.appointment_payment_methods_v1(true)->'methods') v WHERE v->>'id'='deferred';
 IF r->>'route_kind' IS DISTINCT FROM 'deferred' OR r->>'name_ar' IS DISTINCT FROM 'آجل' OR r->>'show_driver' IS DISTINCT FROM 'false' OR r->>'legacy_value' IS NOT NULL THEN RAISE EXCEPTION 'DEFERRED_SEED';END IF;n:=n+1;
 x:=public.save_appointment_payment_method_v1(jsonb_build_object('id','deferred','revision',r->'revision','name_ar','آجل','name_en','Deferred','route_kind','deferred','is_active',true,'show_representative',true,'show_driver',false,'show_groomer',false));IF x->>'revision' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'DEFERRED_EDIT';END IF;n:=n+1;
 BEGIN PERFORM public.save_appointment_payment_method_v1('{"id":"","name_ar":"آخر","name_en":"Another","route_kind":"deferred","is_active":true,"show_representative":true,"show_driver":false,"show_groomer":false}');RAISE EXCEPTION 'DEFERRED_DUPLICATE_ACCEPTED'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'PM01_INVALID_INPUT' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.save_appointment_payment_method_v1('{"id":"deferred","revision":2,"name_ar":"آجل","name_en":"Deferred","route_kind":"cash","is_active":true,"show_representative":true,"show_driver":false,"show_groomer":false}');RAISE EXCEPTION 'DEFERRED_CASH_ACCEPTED'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'PM01_STALE_OR_ROUTE_IMMUTABLE' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.appointment_payment_methods_v1(false);RAISE EXCEPTION 'OPERATIONAL_GATE_OPEN';EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'PM01_OPERATIONAL_ACTIVATION_PENDING' THEN RAISE;END IF;n:=n+1;END;
 PERFORM set_config('pm.deferred.checks',n::text,true);
END $test$;
RESET ROLE;
SELECT current_setting('pm.deferred.checks') checks,NOT has_table_privilege('authenticated','petatoe_payment_private.methods','INSERT') raw_write_denied,NOT has_function_privilege('anon','public.save_appointment_payment_method_v1(jsonb)','EXECUTE') anon_denied;
