-- P09.24C: read-only conditional financial reports; canonical accounting RPCs unchanged.
CREATE FUNCTION public.sea_vibe_financial_conditional_p0924c(p_kind text,p_args jsonb,p_known_digest text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
DECLARE screen text; payload jsonb; digest text; expected_keys text[];
BEGIN
 CASE p_kind
 WHEN 'accountStatement' THEN screen:='seaVibeAccountStatement'; expected_keys:=ARRAY['p_account_id','p_from_date','p_to_date'];
 WHEN 'trialBalance' THEN screen:='seaVibeTrialBalance'; expected_keys:=ARRAY['p_from_date','p_to_date'];
 WHEN 'incomeStatement' THEN screen:='seaVibeIncomeStatement'; expected_keys:=ARRAY['p_from_date','p_to_date'];
 WHEN 'balanceSheet' THEN screen:='seaVibeBalanceSheet'; expected_keys:=ARRAY['p_as_of_date'];
 ELSE RAISE EXCEPTION 'CONDITIONAL_INPUT_INVALID' USING ERRCODE='22023';
 END CASE;
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') OR NOT public.has_screen_permission(screen,'view') THEN
   RAISE EXCEPTION 'CONDITIONAL_SCOPE_DENIED' USING ERRCODE='42501';
 END IF;
 IF jsonb_typeof(p_args) IS DISTINCT FROM 'object' OR octet_length(p_args::text)>1024
 OR NOT (p_args ?& expected_keys) OR (p_args - expected_keys) <> '{}'::jsonb
 OR EXISTS(SELECT 1 FROM jsonb_each(p_args) e WHERE jsonb_typeof(e.value) IS DISTINCT FROM 'string')
 OR (p_known_digest IS NOT NULL AND p_known_digest !~ '^[0-9a-f]{64}$') THEN
   RAISE EXCEPTION 'CONDITIONAL_INPUT_INVALID' USING ERRCODE='22023';
 END IF;
 CASE p_kind
 WHEN 'accountStatement' THEN payload:=public.sea_vibe_account_statement_r44r38r15((p_args->>'p_account_id')::uuid,(p_args->>'p_from_date')::date,(p_args->>'p_to_date')::date);
 WHEN 'trialBalance' THEN payload:=public.sea_vibe_trial_balance_r44r38r19((p_args->>'p_from_date')::date,(p_args->>'p_to_date')::date);
 WHEN 'incomeStatement' THEN payload:=public.sea_vibe_income_statement_r44r38r19((p_args->>'p_from_date')::date,(p_args->>'p_to_date')::date);
 WHEN 'balanceSheet' THEN payload:=public.sea_vibe_balance_sheet_r44r38r19((p_args->>'p_as_of_date')::date);
 END CASE;
 IF jsonb_typeof(payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'CONDITIONAL_PAYLOAD_HOLD'; END IF;
 digest:=encode(sha256(convert_to(jsonb_build_array(p_kind,p_args,payload)::text,'UTF8')),'hex');
 RETURN jsonb_build_object('version',1,'kind',p_kind,'observedAt',statement_timestamp(),'digest',digest,'unchanged',coalesce(p_known_digest=digest,false),'payload',CASE WHEN p_known_digest=digest THEN NULL ELSE payload END);
END $f$;
REVOKE ALL ON FUNCTION public.sea_vibe_financial_conditional_p0924c(text,jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sea_vibe_financial_conditional_p0924c(text,jsonb,text) TO authenticated;
