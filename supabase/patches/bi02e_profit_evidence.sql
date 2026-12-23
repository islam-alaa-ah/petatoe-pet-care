-- BI-02E: aggregate reconciliation evidence, no access to raw documents.
CREATE SCHEMA petatoe_bi_private;
REVOKE ALL ON SCHEMA petatoe_bi_private FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA petatoe_bi_private TO authenticated;
CREATE FUNCTION petatoe_bi_private.profit_evidence(p_from date,p_through date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $fn$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
   OR NOT public.has_screen_permission('daftraExecutive','view') OR NOT public.has_screen_permission('salesInvoices','view')
   OR NOT public.has_screen_permission('installationCompletion','view') THEN
  RAISE EXCEPTION 'BI_PROFIT_DENIED' USING ERRCODE='42501';
 END IF;
 IF p_from IS NULL OR p_through IS NULL OR p_from>p_through OR p_through-p_from>1096 THEN RAISE EXCEPTION 'BI_PROFIT_PERIOD' USING ERRCODE='22023';END IF;
 WITH historical AS MATERIALIZED (
  SELECT x AS r FROM jsonb_array_elements(public.sales_invoices_historical_registry_r44r38r20()->'rows') x
 ), raw AS MATERIALIZED (
  SELECT s.id::text id,s.invoice_date report_date,btrim(coalesce(s.invoice_number,'')) no,s.is_without_invoice AS without_invoice,
   round(coalesce(s.final_amount,s.invoice_amount*(1+greatest(0,coalesce(s.tax_rate,15))/100)),2) gross,
   CASE WHEN s.final_amount IS NOT NULL AND s.tax_amount IS NOT NULL AND s.tax_amount>=0 AND s.final_amount>=s.tax_amount
     THEN round(s.final_amount-s.tax_amount,2)
     WHEN s.invoice_amount>=0 AND (s.final_amount IS NULL OR abs(s.final_amount-round(s.invoice_amount*(1+greatest(0,coalesce(s.tax_rate,15))/100),2))<=0.01)
     THEN round(s.invoice_amount,2) ELSE NULL END net
  FROM public.sales_invoices s WHERE s.status='صادرة' AND s.invoice_date BETWEEN p_from AND p_through
  UNION ALL
  SELECT r->>'id',(r->>'invoiceDate')::date,btrim(coalesce(r->>'storedInvoiceNumber',r->>'invoiceNumber','')),
   (r->>'isWithoutInvoice')::boolean,round((r->>'invoiceAmountInclTax')::numeric,2),round((r->>'invoiceAmount')::numeric,2)
   FROM historical WHERE (r->>'invoiceDate')::date BETWEEN p_from AND p_through
 ), local_rows AS (
  SELECT *,count(*) FILTER(WHERE without_invoice IS FALSE) OVER(PARTITION BY report_date,no) AS local_count FROM raw
 ), docs AS (
  SELECT d.document_date report_date,btrim(d.document_no) no,count(*) n,min(round(d.gross,2)) gross
  FROM public.daftra_read_documents d WHERE d.document_type='0' AND d.currency='SAR' AND d.document_date BETWEEN p_from AND p_through
  GROUP BY 1,2
 ), classified AS (
  SELECT l.*,CASE WHEN l.without_invoice IS TRUE AND l.gross>=0 THEN 'without_invoice'
   WHEN l.without_invoice IS FALSE AND l.no<>'' AND l.local_count=1 AND d.n=1 AND d.gross=l.gross AND l.net>=0 AND l.gross>=l.net THEN 'matched'
   ELSE 'excluded' END kind FROM local_rows l LEFT JOIN docs d USING(report_date,no)
 ), daily AS (
  SELECT report_date,count(*) FILTER(WHERE kind='matched') AS matched,
   count(*) FILTER(WHERE kind='without_invoice') AS without_invoice,
   count(*) FILTER(WHERE kind='excluded') AS excluded,
   coalesce(sum(net*100) FILTER(WHERE kind='matched'),0)::bigint AS linked_net,
   coalesce(sum(gross*100) FILTER(WHERE kind='without_invoice'),0)::bigint AS without_gross,
   coalesce(sum(gross*100) FILTER(WHERE kind='excluded' AND gross>=0),0)::bigint AS excluded_gross
  FROM classified GROUP BY report_date
 )
 SELECT jsonb_build_object('version',1,'from',p_from,'through',p_through,
   'readSyncAt',(SELECT last_success FROM public.daftra_read_cursor WHERE singleton),
   'cacheFrom',(SELECT min(document_date) FROM public.daftra_read_documents WHERE document_type='0' AND currency='SAR'),
   'cacheThrough',(SELECT max(document_date) FROM public.daftra_read_documents WHERE document_type='0' AND currency='SAR'),
   'days',coalesce(jsonb_agg(to_jsonb(daily) ORDER BY report_date),'[]'::jsonb))
 INTO result FROM daily;
 RETURN result;
END $fn$;
REVOKE ALL ON FUNCTION petatoe_bi_private.profit_evidence(date,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION petatoe_bi_private.profit_evidence(date,date) TO authenticated;
CREATE FUNCTION public.daftra_bi_profit_evidence_v1(p_from date,p_through date)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $fn$
 SELECT petatoe_bi_private.profit_evidence(p_from,p_through);
$fn$;
REVOKE ALL ON FUNCTION public.daftra_bi_profit_evidence_v1(date,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_bi_profit_evidence_v1(date,date) TO authenticated;
COMMENT ON FUNCTION public.daftra_bi_profit_evidence_v1(date,date) IS 'Admin-only aggregate evidence: unique invoice date/number/gross match in Daftra read cache, plus explicit without_invoice-invoice gross. Not final accounting reconciliation; no financial writes.';
