-- Conditional refresh for canonical read-only aggregate RPCs. No changes to their calculations.
CREATE FUNCTION public.workspace_conditional_read_p0924b(p_kind text,p_args jsonb,p_known_digest text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
DECLARE screen text; payload jsonb; digest text;
BEGIN
 screen:=CASE p_kind WHEN 'historicalMonthly' THEN 'installationReports'
 WHEN 'historicalInvoicesReport' THEN 'installationReports'
 WHEN 'historicalServices' THEN 'installationReports'
 WHEN 'payrollManagement' THEN 'payrollManagement'
 WHEN 'payrollAdjustmentCatalog' THEN 'payrollManagement'
 WHEN 'salaryStatement' THEN 'salaryStatement'
 WHEN 'commissionManagement' THEN 'commissionManagement'
 WHEN 'commissionRange' THEN 'commissionManagement'
 WHEN 'commissionStatement' THEN 'commissionStatement'
 WHEN 'payrollReference' THEN 'payrollReference' END;
 IF screen IS NULL OR jsonb_typeof(p_args) IS DISTINCT FROM 'object' OR octet_length(p_args::text)>20000 OR (p_known_digest IS NOT NULL AND p_known_digest !~ '^[0-9a-f]{64}$') THEN RAISE EXCEPTION 'CONDITIONAL_INPUT_INVALID' USING ERRCODE='22023';END IF;
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') OR NOT public.has_screen_permission(screen,'view') THEN RAISE EXCEPTION 'CONDITIONAL_SCOPE_DENIED' USING ERRCODE='42501';END IF;
 CASE p_kind
 WHEN 'historicalMonthly' THEN payload:=public.appointment_historical_monthly_payment_summary_r44r38r20((p_args->>'p_date_from')::date,(p_args->>'p_date_to')::date);
 WHEN 'historicalInvoicesReport' THEN payload:=public.appointment_historical_invoice_report_r44r38r20((p_args->>'p_date_from')::date,(p_args->>'p_date_to')::date,(p_args->>'p_team_id')::uuid,(p_args->>'p_representative_id')::uuid,(p_args->>'p_technician_id')::uuid,p_args->>'p_status');
 WHEN 'historicalServices' THEN payload:=public.appointment_historical_service_sales_analysis_r44r38r20((p_args->>'p_date_from')::date,(p_args->>'p_date_to')::date,CASE WHEN jsonb_typeof(p_args->'p_team_ids')='array' THEN ARRAY(SELECT x::uuid FROM jsonb_array_elements_text(p_args->'p_team_ids') x) ELSE NULL::uuid[] END,(p_args->>'p_representative_id')::uuid);
 WHEN 'payrollManagement' THEN payload:=public.get_payroll_management_workspace((p_args->>'p_month')::date);
 WHEN 'payrollAdjustmentCatalog' THEN payload:=public.get_payroll_adjustment_catalog();
 WHEN 'salaryStatement' THEN payload:=public.get_salary_statement_workspace();
 WHEN 'commissionManagement' THEN payload:=public.get_commission_management_workspace((p_args->>'p_month')::date);
 WHEN 'commissionRange' THEN payload:=public.get_commission_management_workspace_range((p_args->>'p_from')::date,(p_args->>'p_to')::date);
 WHEN 'commissionStatement' THEN payload:=public.get_commission_statement_workspace();
 WHEN 'payrollReference' THEN payload:=public.get_payroll_reference_workspace();
 ELSE RAISE EXCEPTION 'CONDITIONAL_INPUT_INVALID' USING ERRCODE='22023';
 END CASE;
 digest:=encode(sha256(convert_to(jsonb_build_array(p_kind,p_args,payload)::text,'UTF8')),'hex');
 RETURN jsonb_build_object('version',1,'kind',p_kind,'observedAt',statement_timestamp(),'digest',digest,'unchanged',coalesce(p_known_digest=digest,false),'payload',CASE WHEN p_known_digest=digest THEN NULL ELSE payload END);
END $f$;
REVOKE ALL ON FUNCTION public.workspace_conditional_read_p0924b(text,jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.workspace_conditional_read_p0924b(text,jsonb,text) TO authenticated;
