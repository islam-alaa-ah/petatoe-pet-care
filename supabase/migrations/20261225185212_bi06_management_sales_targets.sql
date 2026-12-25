-- BI06: monthly management sales targets (SAR halalas), not financial transactions.
CREATE TABLE public.petatoe_bi_sales_targets(
 period_year integer PRIMARY KEY CHECK(period_year BETWEEN 2025 AND 2100),
 monthly_cents bigint[] NOT NULL CHECK(array_ndims(monthly_cents)=1 AND array_lower(monthly_cents,1)=1 AND cardinality(monthly_cents)=12 AND 0 < ALL(monthly_cents) AND 100000000000 >= ALL(monthly_cents)),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 updated_at timestamptz NOT NULL DEFAULT statement_timestamp(),
 updated_by uuid NOT NULL DEFAULT auth.uid()
);
ALTER TABLE public.petatoe_bi_sales_targets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.petatoe_bi_sales_targets FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON TABLE public.petatoe_bi_sales_targets TO authenticated;
GRANT INSERT(period_year,monthly_cents), UPDATE(monthly_cents) ON public.petatoe_bi_sales_targets TO authenticated;
CREATE POLICY "bi targets active admin read" ON public.petatoe_bi_sales_targets FOR SELECT TO authenticated USING ((select auth.uid()) IS NOT NULL AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=(select auth.uid()) AND u.is_active AND u.role='super_admin') AND (select public.has_screen_permission('daftraExecutive','view')) AND (select public.has_screen_permission('salesInvoices','view')) AND (select public.has_screen_permission('installationCompletion','view')));
CREATE POLICY "bi targets active admin insert" ON public.petatoe_bi_sales_targets FOR INSERT TO authenticated WITH CHECK ((select auth.uid()) IS NOT NULL AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=(select auth.uid()) AND u.is_active AND u.role='super_admin') AND (select public.has_screen_permission('daftraExecutive','view')) AND (select public.has_screen_permission('salesInvoices','view')) AND (select public.has_screen_permission('installationCompletion','view')));
CREATE POLICY "bi targets active admin update" ON public.petatoe_bi_sales_targets FOR UPDATE TO authenticated USING ((select auth.uid()) IS NOT NULL AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=(select auth.uid()) AND u.is_active AND u.role='super_admin') AND (select public.has_screen_permission('daftraExecutive','view')) AND (select public.has_screen_permission('salesInvoices','view')) AND (select public.has_screen_permission('installationCompletion','view'))) WITH CHECK ((select auth.uid()) IS NOT NULL AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=(select auth.uid()) AND u.is_active AND u.role='super_admin') AND (select public.has_screen_permission('daftraExecutive','view')) AND (select public.has_screen_permission('salesInvoices','view')) AND (select public.has_screen_permission('installationCompletion','view')));
CREATE FUNCTION petatoe_bi_private.stamp_sales_target() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $fn$
BEGIN
 NEW.updated_by:=auth.uid();
 NEW.updated_at:=statement_timestamp();
 IF TG_OP='UPDATE' THEN NEW.revision:=OLD.revision+1; ELSE NEW.revision:=1; END IF;
 RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION petatoe_bi_private.stamp_sales_target() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER bi_sales_target_stamp BEFORE INSERT OR UPDATE ON public.petatoe_bi_sales_targets FOR EACH ROW EXECUTE FUNCTION petatoe_bi_private.stamp_sales_target();
COMMENT ON TABLE public.petatoe_bi_sales_targets IS 'Management-approved gross PETATOE registry sales targets, 12 monthly amounts in SAR halalas; NULL means unconfigured. Not an accounting entry or employee KPI.';

