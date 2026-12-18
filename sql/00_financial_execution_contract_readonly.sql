-- P09.06-07E: read-only contract evidence for the already confirmed pilot.
-- No reservation, dispatch, setting changes or local confirmation.
BEGIN READ ONLY;
SET LOCAL statement_timeout='20s';
WITH q AS (
 SELECT * FROM public.daftra_invoice_issue_requests
 WHERE id='536a223a-101a-4d69-8880-1a60835125fc'::uuid
), ledger AS (
 SELECT l.id,l.kind,l.state,l.revision,l.remote_id,l.scope_key
 FROM public.daftra_p0906_operation_ledger l
 WHERE EXISTS(SELECT 1 FROM public.daftra_p0906_operation_visits v JOIN q ON v.visit_id=ANY(q.visit_ids) WHERE v.operation_id=l.id)
 OR l.plan->>'requestId'='d66d74e0-ec0d-445d-b20b-7213c4d101c2'
), contracts AS (
 SELECT p.proname AS name,pg_get_function_identity_arguments(p.oid) AS arguments,
 p.prosecdef AS security_definer,
 has_function_privilege('anon',p.oid,'EXECUTE') AS anon_execute,
 has_function_privilege('authenticated',p.oid,'EXECUTE') AS authenticated_execute,
 has_function_privilege('service_role',p.oid,'EXECUTE') AS service_execute,
 pg_get_functiondef(p.oid) AS definition
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.prokind='f' AND (
 p.proname IN ('daftra_p0906_ledger_reserve','daftra_p0906_ledger_advance_locked','daftra_p0906_ledger_decide','daftra_p09_internal_invoice_plan','p090607b_protect_queued_request','daftra_p09_ledger_plan_scope','daftra_p09_private_invoice_plan')
 OR (p.proname LIKE 'daftra_p09%' AND (p.prosrc ILIKE '%sales_invoices%' OR p.prosrc ILIKE '%daftra_p0906_operation_ledger%'))
 )
), cols AS (
 SELECT table_name,column_name,data_type,is_nullable,column_default,is_generated
 FROM information_schema.columns WHERE table_schema='public' AND table_name IN ('daftra_p0906_operation_ledger','daftra_p0906_operation_visits','daftra_p0906_operation_audit','daftra_invoice_issue_requests','sales_invoices','daftra_integration_settings')
), guards AS (
 SELECT c.relname AS table_name,t.tgname AS trigger_name,pg_get_triggerdef(t.oid) AS definition
 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname='public' AND NOT t.tgisinternal AND c.relname IN ('sales_invoices','daftra_invoice_issue_requests','installation_requests','installation_execution_visits','daftra_p0906_operation_ledger')
)
SELECT 'P090607E_EXECUTION_CONTRACT_READONLY' AS code,
 s.requested_mode,s.revision,
 (SELECT jsonb_build_object('id',id,'status',status,'requestId',request_id,'visitIds',visit_ids,'snapshotValid',snapshot_sha256=encode(sha256(convert_to(snapshot::text,'UTF8')),'hex'),'snapshotSha256',snapshot_sha256,'financialApproved',snapshot->'financialApproved','executionDate',snapshot->'executionDate','net',snapshot->'net','gross',snapshot->'gross','receiptEventIds',snapshot->'receiptEventIds') FROM q) AS pilot,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('crmId',l.crm_id,'daftraId',l.daftra_id,'branchId',l.branch_id)),'[]'::jsonb) FROM public.daftra_customer_links l WHERE l.crm_id='a14e7f81-bcb7-4f0a-b9cd-b37ddd6aaa5b'::uuid OR l.daftra_id=557) AS customer_links,
 (SELECT coalesce(jsonb_agg(to_jsonb(ledger)),'[]'::jsonb) FROM ledger) AS ledger_operations,
 (SELECT count(*) FROM public.sales_invoices i JOIN q ON i.installation_request_id=q.request_id WHERE i.status IS DISTINCT FROM 'ملغاة' AND (i.installation_execution_visit_id IS NULL OR i.installation_execution_visit_id=ANY(q.visit_ids))) AS local_invoice_count,
 (SELECT coalesce(jsonb_agg(to_jsonb(contracts) ORDER BY name,arguments),'[]'::jsonb) FROM contracts) AS execution_contracts,
 (SELECT coalesce(jsonb_agg(to_jsonb(cols) ORDER BY table_name,column_name),'[]'::jsonb) FROM cols) AS table_columns,
 (SELECT coalesce(jsonb_agg(to_jsonb(guards) ORDER BY table_name,trigger_name),'[]'::jsonb) FROM guards) AS guards,
 false AS dispatch_allowed,0 AS write_attempts
FROM public.daftra_integration_settings s WHERE s.singleton;
COMMIT;
