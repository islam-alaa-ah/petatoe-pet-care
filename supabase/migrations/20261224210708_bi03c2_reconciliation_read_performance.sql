-- BI-03C2: read-only reconciliation query optimization; preserve all existing access checks and output/digest semantics.
DO $guard$ BEGIN IF md5(pg_get_functiondef('petatoe_bi_private.reconcile_documents(date,date,integer,integer,text)'::regprocedure)) <> '5720037575606631daacd3e23c304396' THEN RAISE EXCEPTION 'BI_RECON_BASELINE_CHANGED'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION petatoe_bi_private.reconcile_documents(p_from date, p_through date, p_offset integer, p_limit integer, p_digest text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
 OR public.has_screen_permission('daftraCenter','view') IS DISTINCT FROM true
 OR public.has_screen_permission('salesInvoices','view') IS DISTINCT FROM true
 OR public.has_screen_permission('installationCompletion','view') IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'BI_RECON_DENIED' USING ERRCODE='42501';END IF;
 IF p_from IS NULL OR p_through IS NULL OR p_from>p_through OR p_through-p_from>1096
 OR p_offset IS NULL OR p_offset<0 OR p_offset>100000 OR p_limit IS NULL OR p_limit<1 OR p_limit>2000
 OR (p_digest IS NOT NULL AND p_digest !~ '^[0-9a-f]{64}$') THEN RAISE EXCEPTION 'BI_RECON_INVALID' USING ERRCODE='22023';END IF;
 WITH historical AS MATERIALIZED (
  SELECT x r FROM jsonb_array_elements(public.sales_invoices_historical_registry_r44r38r20()->'rows') x
 ), raw AS MATERIALIZED (
  SELECT s.id::text id,s.invoice_date report_date,btrim(coalesce(s.invoice_number,'')) no,s.source_type source,s.status,s.is_without_invoice without_invoice,
   round(s.invoice_amount,2) net,
   round(coalesce(s.final_amount,s.invoice_amount*(1+greatest(0,coalesce(s.tax_rate,15))/100)),2) gross,
   s.installation_request_id request_id,s.installation_execution_visit_id visit_id
  FROM public.sales_invoices s
  UNION ALL
  SELECT r->>'id',(r->>'invoiceDate')::date,btrim(coalesce(nullif(r->>'storedInvoiceNumber',''),r->>'invoiceNumber','')),
   'historical',r->>'status',(r->>'isWithoutInvoice')::boolean,round((r->>'invoiceAmount')::numeric,2),round((r->>'invoiceAmountInclTax')::numeric,2),NULL::uuid,NULL::uuid FROM historical
 ), local_counts AS (
  SELECT no,count(*) n FROM raw WHERE status='صادرة' AND without_invoice IS FALSE AND gross>=0 AND no<>'' GROUP BY no
 ), completed_links AS MATERIALIZED (
  SELECT i.request_id,i.anchor_visit_id,i.id issue,l.remote_id
  FROM public.daftra_invoice_issue_requests i
  JOIN public.daftra_p0906_operation_ledger l ON l.plan->>'issueRequestId'=i.id::text AND l.kind='invoice' AND l.state='complete' AND l.remote_id IS NOT NULL
  WHERE i.status='complete'
 ), direct_links AS MATERIALIZED (
  SELECT r.id,i.issue,i.remote_id
  FROM raw r JOIN completed_links i ON i.request_id=r.request_id AND i.anchor_visit_id=r.visit_id
  WHERE r.status='صادرة' AND r.without_invoice IS FALSE AND r.source='installation'
 ), direct_counts AS (
  SELECT id,count(*) n,min(remote_id) remote_id,min(issue::text)::uuid issue FROM direct_links GROUP BY id
 ), direct_claims AS (
  SELECT remote_id,count(*) n FROM direct_links GROUP BY remote_id
 ), docs AS MATERIALIZED (
  SELECT external_id,btrim(document_no) no,document_date,round(gross,2) gross
  FROM public.daftra_read_documents WHERE document_type='0' AND currency='SAR'
 ), by_number AS (
  SELECT no,count(*) n,min(external_id) remote_id FROM docs WHERE no<>'' GROUP BY no
 ), resolved AS (
  SELECT r.*,c.issue,
    CASE WHEN c.n=1 AND dc.n=1 THEN c.remote_id END direct_id,
    CASE WHEN coalesce(c.n,0)>1 OR coalesce(dc.n,0)>1 THEN 2 ELSE coalesce(c.n,0) END direct_count,
    coalesce(lc.n,0) local_count,coalesce(bn.n,0) remote_count,bn.remote_id candidate_id,coalesce(cc.n,0) candidate_claim_count
  FROM raw r LEFT JOIN direct_counts c ON c.id=r.id LEFT JOIN direct_claims dc ON dc.remote_id=c.remote_id
  LEFT JOIN local_counts lc ON lc.no=r.no LEFT JOIN by_number bn ON bn.no=r.no LEFT JOIN direct_claims cc ON cc.remote_id=bn.remote_id
 ), classified AS MATERIALIZED (
  SELECT r.*,petatoe_bi_private.reconcile_state(status,without_invoice,source,gross,no,direct_id,direct_count,local_count,remote_count) prelim FROM resolved r
 ), identities AS MATERIALIZED (
  SELECT r.*,CASE WHEN prelim='number_candidate' AND candidate_claim_count>0 THEN 'number_claimed_by_execution' ELSE prelim END identity FROM classified r
 ), comparisons AS MATERIALIZED (
  SELECT r.id,r.report_date,r.no,r.source,r.status,r.without_invoice,r.net,r.gross,r.identity,
   r.local_count,r.remote_count,CASE WHEN r.identity='execution_link' THEN r.direct_id END linked_remote_id,d.external_id remote_id,d.no remote_no,d.document_date remote_date,d.gross remote_gross,
   CASE WHEN r.identity NOT IN ('execution_link','number_candidate') THEN 'not_compared'
    WHEN d.external_id IS NULL THEN 'linked_document_not_cached'
    WHEN d.gross IS NULL OR r.gross IS NULL OR d.document_date IS NULL OR d.no IS NULL THEN 'incomplete_document'
    WHEN d.no<>r.no THEN 'number_difference'
    WHEN d.document_date<>r.report_date AND d.gross<>r.gross THEN 'date_and_amount_difference'
    WHEN d.document_date<>r.report_date THEN 'date_difference'
    WHEN d.gross<>r.gross THEN 'amount_difference' ELSE 'exact' END comparison,
   CASE WHEN d.gross IS NOT NULL AND r.gross IS NOT NULL THEN d.gross-r.gross END gross_difference,
   CASE WHEN r.identity='execution_link' THEN cf.gross END execution_gross,
   CASE WHEN r.identity='execution_link' THEN cf.collected END execution_collected,
   CASE WHEN r.identity='execution_link' THEN cf.outstanding END execution_outstanding,
   CASE WHEN r.identity='execution_link' THEN cf.payment_count END execution_payment_count
  FROM identities r
  LEFT JOIN docs d ON d.external_id=CASE WHEN r.identity='execution_link' THEN r.direct_id WHEN r.identity='number_candidate' THEN r.candidate_id END
  LEFT JOIN petatoe_p0913.collection_finalization cf ON r.identity='execution_link' AND cf.issue=r.issue
 ), period_rows AS MATERIALIZED (
  SELECT * FROM comparisons WHERE report_date BETWEEN p_from AND p_through
 ), groups AS (
  SELECT identity,comparison,count(*) n,sum(gross) gross,sum(net) net FROM period_rows GROUP BY 1,2
 ), metadata AS (
  SELECT jsonb_build_object('cacheFrom',min(document_date),'cacheThrough',max(document_date),
   'cachedInPeriod',count(*) FILTER(WHERE document_date BETWEEN p_from AND p_through),
   'cacheNotAssociatedInPeriod',count(*) FILTER(WHERE document_date BETWEEN p_from AND p_through AND associated.remote_id IS NULL),
   'readSyncAt',(SELECT last_success FROM public.daftra_read_cursor WHERE singleton),
   'cursorScope',(SELECT scope FROM public.daftra_read_cursor WHERE singleton),
   'cursorComplete',(SELECT complete FROM public.daftra_read_cursor WHERE singleton),
   'fullCoverageProven',false,'remotePaymentComparisonAvailable',false,'remoteReturnComparisonAvailable',false) data FROM docs
  LEFT JOIN (SELECT DISTINCT remote_id FROM comparisons WHERE remote_id IS NOT NULL) associated ON associated.remote_id=docs.external_id
 ), correction AS (
  SELECT jsonb_build_object('cycles',count(*),'released',count(*) FILTER(WHERE state='released'),
   'financialEvidenceRecorded',count(*) FILTER(WHERE financial_verified_at IS NOT NULL AND remote_refund IS NOT NULL))
   data FROM petatoe_p0913.correction_cycles WHERE issue_date BETWEEN p_from AND p_through
 ), digest AS (
  SELECT encode(sha256(convert_to(jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(period_rows) ORDER BY report_date DESC,id),'[]'::jsonb),
   'meta',(SELECT data FROM metadata),'corrections',(SELECT data FROM correction))::text,'UTF8')),'hex') value FROM period_rows
 ), paged AS (
  SELECT * FROM period_rows ORDER BY report_date DESC,id OFFSET p_offset LIMIT p_limit
 )
 SELECT jsonb_build_object('version',1,'from',p_from,'through',p_through,'digest',digest.value,
 'changed',p_digest IS NOT NULL AND p_digest<>digest.value,
 'total',(SELECT count(*) FROM period_rows),'offset',p_offset,'limit',p_limit,
 'coverage',(SELECT data FROM metadata),'correctionEvidence',(SELECT data FROM correction),
 'groups',coalesce((SELECT jsonb_agg(to_jsonb(groups) ORDER BY identity,comparison) FROM groups),'[]'::jsonb),
 'rows',CASE WHEN p_digest IS NOT NULL AND p_digest<>digest.value THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(to_jsonb(paged) ORDER BY report_date DESC,id) FROM paged),'[]'::jsonb) END)
 INTO result FROM digest;
 RETURN result;
END $function$
;
