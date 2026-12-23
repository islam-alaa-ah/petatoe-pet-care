-- BI-02: trusted report snapshots; no write access for browser roles.
CREATE TABLE public.daftra_bi_financial_snapshots (
 period_year integer PRIMARY KEY CHECK (period_year BETWEEN 2000 AND 2100),
 site_id integer NOT NULL CHECK (site_id = 4481171),
 branch_id integer NOT NULL CHECK (branch_id = 1),
 currency text NOT NULL CHECK (currency = 'SAR'),
 source_version text NOT NULL CHECK (source_version = 'DAFTRA_ACCRUAL_PAYMENTS_V1'),
 period_from date NOT NULL,
 period_through date NOT NULL,
 observed_at timestamptz NOT NULL DEFAULT now(),
 payload jsonb NOT NULL CHECK (
   jsonb_typeof(payload) = 'object'
   AND payload ?& ARRAY['total','months']
   AND jsonb_typeof(payload->'total') = 'object'
   AND jsonb_typeof(payload->'months') = 'array'
 ),
 CHECK (period_from = make_date(period_year,1,1)),
 CHECK (period_through >= period_from AND period_through < make_date(period_year+1,1,1))
);
ALTER TABLE public.daftra_bi_financial_snapshots ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.daftra_bi_financial_snapshots FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.daftra_bi_financial_snapshots TO authenticated;
CREATE POLICY "bi financial snapshots admin read" ON public.daftra_bi_financial_snapshots
 FOR SELECT TO authenticated
 USING ((SELECT auth.uid()) IS NOT NULL
   AND (SELECT public.current_user_role()) = 'super_admin'::public.app_role
   AND (SELECT public.has_screen_permission('daftraExecutive','view')));
COMMENT ON TABLE public.daftra_bi_financial_snapshots IS 'Trusted administrative import of Daftra accrual P&L and invoice payment report aggregates; separate from transactional billing. Browser can read only, authorized company-wide administrators. Not live synchronization.';
