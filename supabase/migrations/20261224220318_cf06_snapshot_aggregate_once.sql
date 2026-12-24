DO $guard$ BEGIN IF md5(pg_get_functiondef('public.petatoe_backup_snapshot_cf06(uuid)'::regprocedure)) IS DISTINCT FROM 'cb277f041beeee3b04d65424103986ba' THEN RAISE EXCEPTION 'CF06 baseline changed'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION public.petatoe_backup_snapshot_cf06(p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
DECLARE key text; parts text[]; records jsonb; tables jsonb:='{}'; manifest jsonb:='[]'; n integer; total bigint:=0; result jsonb; keys text[]:=ARRAY[]::text[]; batches jsonb[]:=ARRAY[]::jsonb[];
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role::text='super_admin') THEN RAISE EXCEPTION 'BACKUP_ADMIN_REQUIRED' USING ERRCODE='42501'; END IF;
 FOREACH key IN ARRAY ARRAY['public.customers',
'public.customer_contacts',
'public.customer_followups',
'public.customer_interests',
'public.customer_contracts',
'public.customer_projects',
'public.customer_requests',
'public.customer_complaints',
'public.quotations',
'public.interest_categories',
'public.no_sale_reasons',
'public.sales_representatives',
'public.user_profiles',
'public.app_screens',
'public.role_screen_permissions',
'public.user_data_access_profiles',
'public.user_data_access_representatives',
'public.installation_data_access_profiles',
'public.installation_data_access_representatives',
'public.installation_team_access',
'public.installation_user_technician_bindings',
'public.installation_cities',
'public.installation_neighborhoods',
'public.installation_regions',
'public.installation_teams',
'public.installation_technicians',
'public.installation_service_types',
'public.installation_requests',
'public.installation_request_animals',
'public.installation_request_collection',
'public.installation_request_services',
'public.installation_execution_visits',
'public.installation_execution_visit_services',
'public.installation_collection_events',
'public.installation_collection_receipt_evidence',
'public.installation_execution_quantity_audit',
'public.installation_financial_operations',
'public.installation_financial_replay_guards',
'public.installation_status_history',
'public.installation_schedule_day_locks',
'public.installation_reschedule_events',
'public.installation_revisits',
'public.installation_team_assignment_history',
'public.installation_completion_reports',
'public.installation_completion_files',
'public.installation_execution_files',
'public.sales_invoices',
'public.sales_invoice_services',
'public.sales_invoice_revision_audit',
'public.collections',
'public.invoices',
'public.sales_orders',
'public.vehicle_treasury_expenses',
'public.obligations',
'public.obligation_due_cycles',
'public.obligation_events',
'public.obligation_payments',
'public.p10_contract_templates',
'public.p10_contract_template_versions',
'public.p10_contract_sessions',
'public.p10_contract_drafts',
'public.p10_contract_due_plan',
'public.p10_contract_events',
'public.p10_contract_changes',
'public.p10_contract_receipt_evidence',
'public.p10_contract_settlement_reviews',
'public.p10_contract_renewals',
'public.p10_contract_schedule_amendments',
'public.p10_contract_finance_commands',
'public.p10_contract_operational_commands',
'public.daftra_customer_links',
'public.daftra_invoice_issue_requests',
'public.daftra_invoice_issue_request_visits',
'public.daftra_p0906_operation_ledger',
'public.daftra_p0906_operation_visits',
'public.daftra_p0906_operation_audit',
'public.daftra_read_documents',
'public.daftra_p0906_catalog_candidates',
'public.payroll_employees',
'public.payroll_commission_statements',
'public.payroll_commission_tiers',
'public.payroll_salary_statements',
'public.payroll_salary_adjustment_items',
'public.payroll_adjustment_catalog',
'public.payroll_salary_audit',
'petatoe_p0913.collection_finalization',
'petatoe_p0913.collection_payment_evidence',
'petatoe_p0913.customer_operation_ledger',
'petatoe_p0913.issue_progress',
'petatoe_p0913.refund_operations',
'petatoe_p0913.inventory_finalization_movements',
'petatoe_p0913.inventory_finalization_evidence',
'petatoe_p0913.warehouse_transfer_movements',
'petatoe_p0913.preissue_collection_revisions',
'petatoe_p0913.later_collection_receipts',
'petatoe_p10_refund.observations',
'petatoe_p10_refund.operations',
'petatoe_p12.finalization_evidence'] LOOP
  parts:=string_to_array(key,'.');
  EXECUTE format('SELECT coalesce(jsonb_agg(to_jsonb(t)),''[]''::jsonb) FROM %I.%I t',parts[1],parts[2]) INTO records;
  n:=jsonb_array_length(records); total:=total+n;
  keys:=array_append(keys,key); batches:=array_append(batches,records);
  manifest:=manifest||jsonb_build_array(jsonb_build_object('table_name',key,'row_count',n));
 END LOOP;
 SELECT jsonb_object_agg(k,v) INTO tables FROM unnest(keys,batches) u(k,v);
 result:=jsonb_build_object('product','PETATOE','format_version','3.0','scope','selected-business-data','generated_at',statement_timestamp(),'manifest',manifest,'tables',tables,'total_records',total,'restore_allowed',false);
 IF octet_length(result::text)>16*1024*1024 THEN RAISE EXCEPTION 'BACKUP_SNAPSHOT_TOO_LARGE' USING ERRCODE='54000'; END IF;
 RETURN result;
END $function$
;
DO $check$ BEGIN IF has_function_privilege('authenticated','public.petatoe_backup_snapshot_cf06(uuid)','EXECUTE') OR has_function_privilege('anon','public.petatoe_backup_snapshot_cf06(uuid)','EXECUTE') OR NOT has_function_privilege('service_role','public.petatoe_backup_snapshot_cf06(uuid)','EXECUTE') THEN RAISE EXCEPTION 'CF06 ACL mismatch'; END IF; END $check$;
