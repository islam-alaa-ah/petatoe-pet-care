-- Read-only conditional source signatures for appointment operational reports and SEA VIBE sections.
CREATE FUNCTION public.workspace_report_signature_p0924b(p_kind text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
DECLARE digest text;
BEGIN
 IF p_kind NOT IN ('operationalReport','summaryReport') OR p_kind IS NULL THEN RAISE EXCEPTION 'REPORT_KIND_INVALID' USING ERRCODE='22023';END IF;
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') OR NOT public.has_screen_permission('installationReports','view') THEN RAISE EXCEPTION 'REPORT_SCOPE_DENIED' USING ERRCODE='42501';END IF;
 digest:=encode(sha256(convert_to(jsonb_build_array(p_kind,(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_requests r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_revisits r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_technicians r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_teams r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.sales_representatives r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.sales_invoices r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_request_services r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_execution_visits r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_execution_visit_services r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.installation_request_id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_request_collection r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_neighborhoods r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_team_assignment_history r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_service_types r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.installation_reschedule_events r),
(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.id),'[]'::jsonb)::text,'UTF8')),'hex') FROM public.customers r))::text,'UTF8')),'hex');
 RETURN jsonb_build_object('version',1,'kind',p_kind,'digest',digest,'observedAt',statement_timestamp());
END $f$;
REVOKE ALL ON FUNCTION public.workspace_report_signature_p0924b(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.workspace_report_signature_p0924b(text) TO authenticated;

CREATE FUNCTION public.sea_vibe_conditional_section_p0924b(p_kind text,p_screen text,p_known_digest text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
DECLARE payload jsonb;digest text;
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('trips','customers','expenses','assets','tripTypes','paymentMethods','expenseCatalog','chartAccounts','permitFees','commissionRules','commissionEmployees','attachments','zawelTransactions','zawelBalance','fuelTransactions','fuelBalance','treasuryMovements') OR p_screen IS NULL OR p_screen NOT IN ('seaVibeCustomers','seaVibeTrips','seaVibeTripNew','seaVibeTripDetails','seaVibeExpenseNew','seaVibeExpenseReturn','seaVibeGeneralExpenses','seaVibeAssets','seaVibeTreasury','seaVibeJournals','seaVibeZawel','seaVibeFuel','seaVibeReference','seaVibeAccountStatement','seaVibeTrialBalance','seaVibeIncomeStatement','seaVibeBalanceSheet','seaVibeReports') OR (p_known_digest IS NOT NULL AND p_known_digest !~ '^[0-9a-f]{64}$') THEN RAISE EXCEPTION 'CONDITIONAL_INPUT_INVALID' USING ERRCODE='22023';END IF;
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') OR NOT public.has_screen_permission(p_screen,'view') OR (p_kind='customers' AND NOT public.has_screen_permission('seaVibeCustomers','view')) OR (p_kind='commissionEmployees' AND NOT public.has_screen_permission('seaVibeReference','view')) THEN RAISE EXCEPTION 'CONDITIONAL_SCOPE_DENIED' USING ERRCODE='42501';END IF;
 CASE p_kind
 WHEN 'trips' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.trip_date DESC,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_trip_financials r;
 WHEN 'customers' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.full_name,r.id),'[]'::jsonb) INTO payload FROM public.get_sea_vibe_customers_r44r15() r;
 WHEN 'expenses' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.expense_date DESC,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_expenses r;
 WHEN 'assets' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.created_at DESC,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_assets_with_value r;
 WHEN 'tripTypes' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.name_ar,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_trip_types r;
 WHEN 'paymentMethods' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.name_ar,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_payment_methods r;
 WHEN 'expenseCatalog' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.name_ar,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_expense_catalog r;
 WHEN 'chartAccounts' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.account_code,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_chart_accounts_view r;
 WHEN 'permitFees' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.people_count,r.duration_hours),'[]'::jsonb) INTO payload FROM public.sea_vibe_sailing_permit_fees r;
 WHEN 'commissionRules' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.name_ar,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_commission_rules_view r;
 WHEN 'commissionEmployees' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.full_name,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_commission_employee_options_r44r7() r;
 WHEN 'attachments' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.created_at DESC,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_expense_attachments r;
 WHEN 'zawelTransactions' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.transaction_date DESC,r.created_at DESC,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_zawel_transactions r;
 WHEN 'zawelBalance' THEN SELECT to_jsonb(r) INTO STRICT payload FROM public.sea_vibe_zawel_balance r;
 WHEN 'fuelTransactions' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.transaction_date DESC,r.created_at DESC,r.id),'[]'::jsonb) INTO payload FROM public.sea_vibe_fuel_transactions r;
 WHEN 'fuelBalance' THEN SELECT coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) INTO payload FROM (SELECT * FROM public.sea_vibe_fuel_balance LIMIT 1) r;
 WHEN 'treasuryMovements' THEN SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.movement_date DESC,r.movement_at DESC,r.movement_id),'[]'::jsonb) INTO payload FROM public.sea_vibe_treasury_movements r;
 ELSE RAISE EXCEPTION 'CONDITIONAL_INPUT_INVALID' USING ERRCODE='22023';
 END CASE;
 digest:=encode(sha256(convert_to(jsonb_build_array(p_kind,p_screen,payload)::text,'UTF8')),'hex');
 RETURN jsonb_build_object('version',1,'kind',p_kind,'observedAt',statement_timestamp(),'digest',digest,'unchanged',coalesce(p_known_digest=digest,false),'payload',CASE WHEN p_known_digest=digest THEN NULL ELSE payload END);
END $f$;
REVOKE ALL ON FUNCTION public.sea_vibe_conditional_section_p0924b(text,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sea_vibe_conditional_section_p0924b(text,text,text) TO authenticated;
