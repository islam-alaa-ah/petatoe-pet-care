-- Read-only regression: date policy and both production RPC guards.
WITH cases(label,execution_day,issue_day,want) AS (VALUES
 ('year boundary',DATE '2026-12-31',DATE '2027-01-01',true),
 ('month boundary',DATE '2027-01-31',DATE '2027-02-01',true),
 ('leap year',DATE '2028-02-29',DATE '2028-03-01',true),
 ('non-leap year',DATE '2027-02-28',DATE '2027-03-01',true),
 ('same month',DATE '2027-01-03',DATE '2027-01-31',true),
 ('too old',DATE '2026-12-31',DATE '2027-01-02',false),
 ('future',DATE '2027-01-02',DATE '2027-01-01',false),
 ('missing date',NULL::date,DATE '2027-01-01',false)
), checks AS (
 SELECT label,petatoe_p0913.ordinary_invoice_day_allowed('00000000-0000-0000-0000-000000000000'::uuid,execution_day,issue_day) IS NOT DISTINCT FROM want AS passed FROM cases
 UNION ALL SELECT 'missing request across months',NOT petatoe_p0913.ordinary_invoice_day_allowed(NULL,DATE '2026-12-31',DATE '2027-01-01')
 UNION ALL SELECT 'no anonymous execution: '||p.proname,NOT has_function_privilege('anon',p.oid,'EXECUTE') FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('daftra_p0931_correct_confirmation_receipt','daftra_p0931_append_confirmation_receipts')
 UNION ALL SELECT 'both RPCs retain shared date and permission guards',count(*)=2 AND bool_and(p.prosrc LIKE '%ordinary_invoice_day_allowed%' AND p.prosrc NOT LIKE '%date_trunc(''month''%' AND p.prosrc LIKE '%confirmation_scope_p0932%' AND p.prosrc LIKE '%receipt_allowed_p0932%' AND p.prosecdef) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('daftra_p0931_correct_confirmation_receipt','daftra_p0931_append_confirmation_receipts')
) SELECT count(*) total,count(*) FILTER(WHERE passed) passed,coalesce(jsonb_agg(label) FILTER(WHERE passed IS NOT TRUE),'[]'::jsonb) failures FROM checks;
