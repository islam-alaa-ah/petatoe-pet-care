-- BI04B2: read-only account breakdown evidence; not a ledger or new financial source.
CREATE TABLE public.daftra_bi_expense_details (
 period_year integer PRIMARY KEY CHECK(period_year BETWEEN 2000 AND 2100),
 matched_through date NOT NULL CHECK(extract(year from matched_through)=period_year),
 source_sha256 text NOT NULL CHECK(source_sha256 ~ '^[a-f0-9]{64}$'),
 imported_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 payload jsonb NOT NULL CHECK(jsonb_typeof(payload)='object' AND octet_length(payload::text)<=262144)
);
ALTER TABLE public.daftra_bi_expense_details ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.daftra_bi_expense_details FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON TABLE public.daftra_bi_expense_details TO authenticated;
CREATE POLICY "bi expense details active admin read" ON public.daftra_bi_expense_details FOR SELECT TO authenticated
 USING ((select auth.uid()) IS NOT NULL AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=(select auth.uid()) AND u.is_active AND u.role='super_admin') AND (select public.has_screen_permission('daftraExecutive','view')) AND (select public.has_screen_permission('daftraExpenses','view')));
COMMENT ON TABLE public.daftra_bi_expense_details IS 'Owner-provided monthly accrual report expense breakdown. Period matched to stored expense totals; no independent branch/date filter metadata in export. Not used as additional expenses.';

