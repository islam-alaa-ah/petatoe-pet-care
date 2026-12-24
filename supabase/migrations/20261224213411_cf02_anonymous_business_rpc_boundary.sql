-- CF-02: Remove anonymous direct execution of reviewed business RPCs. Preserve existing authenticated/service_role grants.
DO $baseline$ DECLARE x record; BEGIN FOR x IN SELECT * FROM (VALUES ('public.add_vehicle_treasury_expense_idempotent(uuid,date,text,numeric,text,text)','0fac603b42c88822226061e311dc2f65'),
('public.add_vehicle_treasury_expense(uuid,date,text,numeric,text)','f33d0eca83ff227e0ba9d0bdef576f7c'),
('public.advance_installation_execution_stage(uuid,text,text)','dad9b4123a7597ca10d931bd7dbe0e6e'),
('public.appointment_contact_summary_report(date)','206ba41cc878ed631d3d581a7555ba52'),
('public.cancel_installation_execution_visit_confirmation_group(uuid,uuid[],text)','d24ec1300b38f3760ed2cd3ceb1f4b26'),
('public.complete_installation_collection_stage(uuid,uuid,numeric,text,text,text)','aaa5bda61b5c49db0bdfe8494f65beae'),
('public.confirm_installation_execution_group_and_create_invoice_v4(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean)','d8654e6ff2ed976a77916f6ad680abd0'),
('public.confirm_installation_execution_group_and_create_invoice_v5(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean)','c98ed7df3efda260cf91bfc952ae166e'),
('public.confirm_installation_execution_group_quantities_v2(uuid,uuid,jsonb,text,jsonb,text)','713639c164b62d9a14eda438230d6f41'),
('public.confirm_installation_execution_visit_and_create_invoice_v3(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean)','fe59a9f229136007ef9556db3172b8c9'),
('public.confirm_installation_execution_visit_and_create_invoice_v4(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean)','b4b920ce29fca1636e4e4abc99687043'),
('public.create_installation_request_with_services(uuid,uuid,uuid,uuid,text,text,text,text,text,jsonb)','5388aa5b96b9540bc734fbca19273115'),
('public.create_manual_sales_invoice(uuid,text,date,text,uuid,jsonb,text,numeric,text)','f6d5bc982acc544b6b174b50ee79e8d9'),
('public.create_sales_invoice_from_installation_group_v3(uuid,uuid,text,date,boolean)','462d88ad5ebdb3a042c6396432bc62b2'),
('public.create_sales_invoice_from_installation_visit_v2(uuid,uuid,text,date,boolean)','c0cab46d6017654eef4088161d7105c9'),
('public.delete_vehicle_treasury_expense(uuid)','7e49fe3bb0d226b0fa11fc7c0810a499'),
('public.get_installation_completion_invoice_markers()','7da29ec5153ac904ac9fa4370b5424e7'),
('public.get_installation_execution_group_visit_ids(uuid,uuid)','0b858ca7875bbfce7934be63be29dbc4'),
('public.get_installation_execution_visit_quantity_summary(uuid,uuid)','35ade12c18ef8446d1e1e95a90bc4596'),
('public.get_installation_team_booked_times(date,uuid,uuid)','763de9454471bd8c0d99a8056f964dc0'),
('public.get_vehicle_treasury_workspace(uuid,date,date,text)','92379e866de855b8364551775869b511'),
('public.record_installation_map_opened(uuid)','3ae3a015503fc5ba2f344a0c97a40063'),
('public.sea_vibe_add_expense(text,uuid,uuid,uuid,date,numeric,uuid,text)','0055f8521957350a3448e6069f01273b'),
('public.sea_vibe_default_trip_revenue_account_r44r38r15r2(text,text,text)','939c18214f0a02ded27b8b851b513512'),
('public.sea_vibe_delete_expense_batch(uuid)','9c8743a1fc528abe948dd62b4b2e6017'),
('public.sea_vibe_fuel_topup_delete(uuid)','487f3118d1bf3c16119384be37465f54'),
('public.sea_vibe_fuel_topup_update(uuid,numeric,numeric,text,date)','a1f0ea5c748f978f3719dd5378437203'),
('public.sea_vibe_fuel_topup(numeric,numeric,text,date)','6c77c0135e638208be5f4e31e66961b8'),
('public.sea_vibe_next_treasury_movement_serial(date)','5881639eadc611f3e8c8b5cadc3dd186'),
('public.sea_vibe_update_expense_batch(uuid,text,uuid,uuid,jsonb)','7223589db70a7bf1f5b12cc1be476d5d'),
('public.sea_vibe_zawel_topup_delete(uuid)','5276744947b9779cc3956da20aaf2414'),
('public.sea_vibe_zawel_topup_update(uuid,integer,text,date)','319c5ec496d2927abc50a8bfbf3b62c7'),
('public.sea_vibe_zawel_topup(integer,text,date)','127879595aed0775a4451c98a8eb8d84'),
('public.sync_installation_execution_transition_v2(uuid,uuid,text,text,text,timestamp with time zone,text,timestamp with time zone,text)','b69aabd2433a68062e3fcc35e4a9ee31'),
('public.sync_installation_execution_transition(uuid,uuid,text,text,text,timestamp with time zone,text)','f07ec6cb1d59314ad7a0e9af966624b2'),
('public.sync_sea_vibe_mutation_v2(text,text,text,uuid,jsonb,timestamp with time zone,timestamp with time zone,text)','1a638b014af4ee4f3da25f5eae09acf5'),
('public.sync_sea_vibe_mutation(text,text,text,uuid,jsonb,timestamp with time zone)','9a7deab63b05d04305a9424843ac6329'),
('public.update_sales_invoice_registry_v2(uuid,text,date,boolean,text)','21494eb59262504eb71e61caafdd965f'),
('public.update_sales_invoice_registry(uuid,text,date,boolean)','ac91e97bb013dc1aacf3ef8dedf53843'),
('public.update_vehicle_treasury_expense_guarded(uuid,uuid,date,text,numeric,text,timestamp with time zone)','11b9b8ccfc61023fd679a190f6f4d341'),
('public.update_vehicle_treasury_expense(uuid,uuid,date,text,numeric,text)','217e881ea605963d8d452e59de52649d'),
('public.vehicle_treasury_team_for_invoice(uuid)','7a063faf1daa6cf468f702729d9a5f7f')) AS t(sig,hash) LOOP IF md5(pg_get_functiondef(x.sig::regprocedure)) IS DISTINCT FROM x.hash OR NOT has_function_privilege('authenticated',x.sig,'EXECUTE') OR NOT has_function_privilege('service_role',x.sig,'EXECUTE') THEN RAISE EXCEPTION 'CF02 baseline changed %',x.sig; END IF; END LOOP; END $baseline$;
REVOKE EXECUTE ON FUNCTION public.add_vehicle_treasury_expense_idempotent(uuid,date,text,numeric,text,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.add_vehicle_treasury_expense(uuid,date,text,numeric,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.advance_installation_execution_stage(uuid,text,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.appointment_contact_summary_report(date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.cancel_installation_execution_visit_confirmation_group(uuid,uuid[],text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.complete_installation_collection_stage(uuid,uuid,numeric,text,text,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.confirm_installation_execution_group_and_create_invoice_v4(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.confirm_installation_execution_group_and_create_invoice_v5(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.confirm_installation_execution_group_quantities_v2(uuid,uuid,jsonb,text,jsonb,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.confirm_installation_execution_visit_and_create_invoice_v3(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.confirm_installation_execution_visit_and_create_invoice_v4(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.create_installation_request_with_services(uuid,uuid,uuid,uuid,text,text,text,text,text,jsonb) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.create_manual_sales_invoice(uuid,text,date,text,uuid,jsonb,text,numeric,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.create_sales_invoice_from_installation_group_v3(uuid,uuid,text,date,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.create_sales_invoice_from_installation_visit_v2(uuid,uuid,text,date,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.delete_vehicle_treasury_expense(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.get_installation_completion_invoice_markers() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.get_installation_execution_group_visit_ids(uuid,uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.get_installation_execution_visit_quantity_summary(uuid,uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.get_installation_team_booked_times(date,uuid,uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.get_vehicle_treasury_workspace(uuid,date,date,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.record_installation_map_opened(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_add_expense(text,uuid,uuid,uuid,date,numeric,uuid,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_default_trip_revenue_account_r44r38r15r2(text,text,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_delete_expense_batch(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_fuel_topup_delete(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_fuel_topup_update(uuid,numeric,numeric,text,date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_fuel_topup(numeric,numeric,text,date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_next_treasury_movement_serial(date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_update_expense_batch(uuid,text,uuid,uuid,jsonb) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_zawel_topup_delete(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_zawel_topup_update(uuid,integer,text,date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_zawel_topup(integer,text,date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sync_installation_execution_transition_v2(uuid,uuid,text,text,text,timestamp with time zone,text,timestamp with time zone,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sync_installation_execution_transition(uuid,uuid,text,text,text,timestamp with time zone,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sync_sea_vibe_mutation_v2(text,text,text,uuid,jsonb,timestamp with time zone,timestamp with time zone,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sync_sea_vibe_mutation(text,text,text,uuid,jsonb,timestamp with time zone) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.update_sales_invoice_registry_v2(uuid,text,date,boolean,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.update_sales_invoice_registry(uuid,text,date,boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.update_vehicle_treasury_expense_guarded(uuid,uuid,date,text,numeric,text,timestamp with time zone) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.update_vehicle_treasury_expense(uuid,uuid,date,text,numeric,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.vehicle_treasury_team_for_invoice(uuid) FROM PUBLIC, anon;
DO $check$ DECLARE s text; BEGIN FOREACH s IN ARRAY ARRAY['public.add_vehicle_treasury_expense_idempotent(uuid,date,text,numeric,text,text)','public.add_vehicle_treasury_expense(uuid,date,text,numeric,text)','public.advance_installation_execution_stage(uuid,text,text)','public.appointment_contact_summary_report(date)','public.cancel_installation_execution_visit_confirmation_group(uuid,uuid[],text)','public.complete_installation_collection_stage(uuid,uuid,numeric,text,text,text)','public.confirm_installation_execution_group_and_create_invoice_v4(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean)','public.confirm_installation_execution_group_and_create_invoice_v5(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean)','public.confirm_installation_execution_group_quantities_v2(uuid,uuid,jsonb,text,jsonb,text)','public.confirm_installation_execution_visit_and_create_invoice_v3(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean)','public.confirm_installation_execution_visit_and_create_invoice_v4(uuid,uuid,jsonb,text,jsonb,text,text,date,boolean)','public.create_installation_request_with_services(uuid,uuid,uuid,uuid,text,text,text,text,text,jsonb)','public.create_manual_sales_invoice(uuid,text,date,text,uuid,jsonb,text,numeric,text)','public.create_sales_invoice_from_installation_group_v3(uuid,uuid,text,date,boolean)','public.create_sales_invoice_from_installation_visit_v2(uuid,uuid,text,date,boolean)','public.delete_vehicle_treasury_expense(uuid)','public.get_installation_completion_invoice_markers()','public.get_installation_execution_group_visit_ids(uuid,uuid)','public.get_installation_execution_visit_quantity_summary(uuid,uuid)','public.get_installation_team_booked_times(date,uuid,uuid)','public.get_vehicle_treasury_workspace(uuid,date,date,text)','public.record_installation_map_opened(uuid)','public.sea_vibe_add_expense(text,uuid,uuid,uuid,date,numeric,uuid,text)','public.sea_vibe_default_trip_revenue_account_r44r38r15r2(text,text,text)','public.sea_vibe_delete_expense_batch(uuid)','public.sea_vibe_fuel_topup_delete(uuid)','public.sea_vibe_fuel_topup_update(uuid,numeric,numeric,text,date)','public.sea_vibe_fuel_topup(numeric,numeric,text,date)','public.sea_vibe_next_treasury_movement_serial(date)','public.sea_vibe_update_expense_batch(uuid,text,uuid,uuid,jsonb)','public.sea_vibe_zawel_topup_delete(uuid)','public.sea_vibe_zawel_topup_update(uuid,integer,text,date)','public.sea_vibe_zawel_topup(integer,text,date)','public.sync_installation_execution_transition_v2(uuid,uuid,text,text,text,timestamp with time zone,text,timestamp with time zone,text)','public.sync_installation_execution_transition(uuid,uuid,text,text,text,timestamp with time zone,text)','public.sync_sea_vibe_mutation_v2(text,text,text,uuid,jsonb,timestamp with time zone,timestamp with time zone,text)','public.sync_sea_vibe_mutation(text,text,text,uuid,jsonb,timestamp with time zone)','public.update_sales_invoice_registry_v2(uuid,text,date,boolean,text)','public.update_sales_invoice_registry(uuid,text,date,boolean)','public.update_vehicle_treasury_expense_guarded(uuid,uuid,date,text,numeric,text,timestamp with time zone)','public.update_vehicle_treasury_expense(uuid,uuid,date,text,numeric,text)','public.vehicle_treasury_team_for_invoice(uuid)'] LOOP IF has_function_privilege('anon',s,'EXECUTE') OR NOT has_function_privilege('authenticated',s,'EXECUTE') OR NOT has_function_privilege('service_role',s,'EXECUTE') THEN RAISE EXCEPTION 'CF02 ACL failed %',s; END IF; END LOOP; END $check$;
