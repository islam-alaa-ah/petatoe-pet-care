-- CF-03: pin lookup schemas, close direct anonymous trigger EXECUTE, and deny screen access for inactive or missing profiles.
DO $guard$ DECLARE x record; BEGIN FOR x IN SELECT * FROM (VALUES ('public.generate_customer_number()','9544898166f5d5b457d60ef31d6d5e8f'),
('public.installation_team_assignment_cutover_date()','1ed460547317da565a12ce27b7b06cf7'),
('public.normalize_customer_phone(text)','8f1c1fe5dd265cf05e1adb818e669291'),
('public.normalize_installation_technician_name(text)','96ab587cd20517797aca42254afba3c7'),
('public.payroll_adjustment_name_key(text)','1d5b4866df05f83140127007af9ea15c'),
('public.payroll_month_start(date)','3ea8c6d68d98d52a9bfea38a8c3ef6dd'),
('public.sea_vibe_assign_asset_code()','10126759cc54e9178973e416707cefcf'),
('public.sea_vibe_permit_points_amount_guard()','1e210ea6b9f7dd245b98c00aa8cddde9'),
('public.sea_vibe_touch_fuel_updated_at()','44dd706faf8cce9c937bc581c5a9ec22'),
('public.sea_vibe_touch_updated_at()','2a5f580fee7e9e84711b26a40807c355'),
('public.sea_vibe_touch_zawel_updated_at()','742ce556dd29fadc15e994ed3d923d2f'),
('public.set_daily_customer_suggestions_updated_at()','8853941d37e45f5d6dc8c2b0c8bc5e7c'),
('public.set_updated_at()','8de7ae383447503e8949149bfb3f0efb'),
('public.has_screen_permission(text,text)','eeb5e91d7b2dac48cbb67c45243fbd2b'),
('public.handle_new_auth_user()','639b93d3f843ef0b8a7a983367ae01e9'),
('public.sea_vibe_assign_fuel_treasury_serial()','ae427cd1e7bffa8d00d47caff7fa67fe'),
('public.sea_vibe_assign_trip_serial()','c4ffbe80600028d193830749c088be0d'),
('public.sea_vibe_assign_trip_treasury_serial()','803b15c24b7bf1ab4adbe207ceae27cc'),
('public.sea_vibe_assign_zawel_treasury_serial()','8bc948bdedadb2aaefbfb123bd22e0af'),
('public.sea_vibe_chart_account_validate_r44r11()','05ace6814376ac8f514f775b50cb0a4f'),
('public.sea_vibe_default_expense_catalog_account_r44r11()','4f95cf6dfbccf962cda6e9e4991d2d30'),
('public.sea_vibe_guard_trip_expense_mutation()','b8169ee53443d626f27e8be77d4071a9'),
('public.sea_vibe_snapshot_expense_account_r44r11()','af33a53e2bcc5824672f1a8027516546'),
('public.sea_vibe_sync_fuel_cost_r44r3()','b7f0c49c2539197cb0d59140872e0a37'),
('public.sea_vibe_sync_permit_expense()','efb6a01ef01901b54c8f88cfb0c1b79a'),
('public.sea_vibe_touch_customer_r44r13()','16333aee65a77db24b3ecdbfd8497035'),
('public.sea_vibe_trip_revenue_snapshot_r44r38r15r2()','e5ea5d79e3d2fca687fc211f422fc298'),
('public.sea_vibe_trip_type_revenue_guard_r44r38r15r2()','35380954a001cdb1231fd2500c6f35fd'),
('public.sea_vibe_validate_trip_customer_r44r13()','871a9ad9fde116b146116e4e765b4d5b'),
('public.sync_installation_request_representative()','4377534c1a842354d1fc1eeae5eb3d9c')) t(sig,hash) LOOP IF md5(pg_get_functiondef(x.sig::regprocedure)) IS DISTINCT FROM x.hash THEN RAISE EXCEPTION 'CF03 baseline changed: %',x.sig; END IF; END LOOP; END $guard$;
ALTER FUNCTION public.generate_customer_number() SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.installation_team_assignment_cutover_date() SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.normalize_customer_phone(text) SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.normalize_installation_technician_name(text) SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.payroll_adjustment_name_key(text) SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.payroll_month_start(date) SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.sea_vibe_assign_asset_code() SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.sea_vibe_permit_points_amount_guard() SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.sea_vibe_touch_fuel_updated_at() SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.sea_vibe_touch_updated_at() SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.sea_vibe_touch_zawel_updated_at() SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.set_daily_customer_suggestions_updated_at() SET search_path TO pg_catalog, pg_temp;
ALTER FUNCTION public.set_updated_at() SET search_path TO pg_catalog, pg_temp;
REVOKE EXECUTE ON FUNCTION public.handle_new_auth_user() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_assign_fuel_treasury_serial() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_assign_trip_serial() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_assign_trip_treasury_serial() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_assign_zawel_treasury_serial() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_chart_account_validate_r44r11() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_default_expense_catalog_account_r44r11() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_guard_trip_expense_mutation() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_snapshot_expense_account_r44r11() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_sync_fuel_cost_r44r3() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_sync_permit_expense() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_touch_customer_r44r13() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_trip_revenue_snapshot_r44r38r15r2() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_trip_type_revenue_guard_r44r38r15r2() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sea_vibe_validate_trip_customer_r44r13() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.sync_installation_request_representative() FROM PUBLIC, anon;
CREATE OR REPLACE FUNCTION public.has_screen_permission(p_screen_key text, p_action text DEFAULT 'view'::text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select case
    when auth.uid() is null or not exists (select 1 from public.user_profiles u where u.id=auth.uid() and u.is_active) then false
    when public.current_user_role() = 'super_admin'::public.app_role then true
    else exists (
      select 1
      from public.role_screen_permissions rsp
      join public.app_screens s on s.screen_key = rsp.screen_key
      where rsp.role = public.current_user_role()
        and rsp.screen_key = p_screen_key
        and s.is_active = true
        and case lower(coalesce(p_action,'view'))
          when 'view' then rsp.can_view
          when 'add' then rsp.can_add
          when 'edit' then rsp.can_edit
          when 'delete' then rsp.can_delete
          when 'export' then rsp.can_export
          else false
        end
    )
  end;
$function$
;
DO $check$ DECLARE s text; BEGIN FOREACH s IN ARRAY ARRAY['public.handle_new_auth_user()','public.sea_vibe_assign_fuel_treasury_serial()','public.sea_vibe_assign_trip_serial()','public.sea_vibe_assign_trip_treasury_serial()','public.sea_vibe_assign_zawel_treasury_serial()','public.sea_vibe_chart_account_validate_r44r11()','public.sea_vibe_default_expense_catalog_account_r44r11()','public.sea_vibe_guard_trip_expense_mutation()','public.sea_vibe_snapshot_expense_account_r44r11()','public.sea_vibe_sync_fuel_cost_r44r3()','public.sea_vibe_sync_permit_expense()','public.sea_vibe_touch_customer_r44r13()','public.sea_vibe_trip_revenue_snapshot_r44r38r15r2()','public.sea_vibe_trip_type_revenue_guard_r44r38r15r2()','public.sea_vibe_validate_trip_customer_r44r13()','public.sync_installation_request_representative()'] LOOP IF has_function_privilege('anon',s,'EXECUTE') OR NOT has_function_privilege('authenticated',s,'EXECUTE') OR NOT has_function_privilege('service_role',s,'EXECUTE') THEN RAISE EXCEPTION 'CF03 ACL mismatch %',s; END IF; END LOOP; END $check$;
