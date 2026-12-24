-- BI-03C3: read-only scope for exact-ID live evidence checks, separate from invoice digest.
CREATE FUNCTION petatoe_bi_private.receipt_review_scope(p_year integer,p_offset integer,p_kind text) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $fn$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') OR public.has_screen_permission('daftraCenter','view') IS DISTINCT FROM true OR public.has_screen_permission('salesInvoices','view') IS DISTINCT FROM true OR public.has_screen_permission('installationCompletion','view') IS DISTINCT FROM true THEN RAISE EXCEPTION 'BI_RECON_DENIED' USING ERRCODE='42501'; END IF;
 IF p_year IS NULL OR p_year NOT BETWEEN 2025 AND 2100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 100000 OR p_kind IS NULL OR p_kind NOT IN ('payments','returns') THEN RAISE EXCEPTION 'BI_EVIDENCE_INVALID' USING ERRCODE='22023'; END IF;
 WITH links AS (
 SELECT i.id issue, CASE WHEN count(*)=1 THEN min(l.remote_id) END invoice FROM public.daftra_invoice_issue_requests i JOIN public.daftra_p0906_operation_ledger l ON l.plan->>'issueRequestId'=i.id::text AND l.kind='invoice' AND l.state='complete' AND l.remote_id IS NOT NULL WHERE i.status='complete' GROUP BY i.id
 ), payments AS (
 SELECT e.issue, e.remote_payment remote_id, e.proof->>'amount' amount,e.proof->>'date' evidence_date,e.proof->>'method' method,e.proof->>'treasuryId' treasury,e.proof->>'reference' reference,'initial' origin FROM petatoe_p0913.collection_payment_evidence e
 UNION ALL SELECT e.issue,e.remote_payment,e.amount::text,e.paid_date::text,e.method,e.treasury_id::text,e.receipt_reference,'later' FROM petatoe_p0913.later_collection_receipts e WHERE e.state='complete' AND e.verified_at IS NOT NULL
 ), counted AS (
 SELECT p.*,count(*) over(partition by remote_id) claims FROM payments p
 ), rows AS (
 SELECT p.remote_id::text id,l.invoice::text invoice,p.amount,p.evidence_date,p.method,p.treasury,p.reference,p.origin, NULL::text reversed, (p.remote_id IS NOT NULL AND p.claims=1 AND l.invoice IS NOT NULL) eligible
 FROM counted p LEFT JOIN links l ON l.issue=p.issue WHERE p_kind='payments' AND left(p.evidence_date,4)=p_year::text
 UNION ALL
 SELECT c.remote_refund::text,c.original_remote::text,c.gross::text,c.issue_date::text,NULL,NULL,NULL,'correction',c.collected::text,(c.remote_refund IS NOT NULL AND c.original_remote IS NOT NULL AND c.financial_verified_at IS NOT NULL AND c.state='released' AND (SELECT count(*) FROM petatoe_p0913.correction_cycles z WHERE z.remote_refund=c.remote_refund)=1)
 FROM petatoe_p0913.correction_cycles c WHERE p_kind='returns' AND c.issue_date>=make_date(p_year,1,1) AND c.issue_date<make_date(p_year+1,1,1)
 ), paged AS (SELECT * FROM rows ORDER BY evidence_date DESC,id NULLS LAST,invoice NULLS LAST OFFSET p_offset LIMIT 20)
 SELECT jsonb_build_object('version',1,'kind',p_kind,'year',p_year,'offset',p_offset,'total',(SELECT count(*) FROM rows),'rows',coalesce((SELECT jsonb_agg(to_jsonb(paged) ORDER BY evidence_date DESC,id NULLS LAST,invoice NULLS LAST) FROM paged),'[]'::jsonb),'fullCoverageProven',false) INTO result;
 RETURN result;
END $fn$;
REVOKE ALL ON FUNCTION petatoe_bi_private.receipt_review_scope(integer,integer,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION petatoe_bi_private.receipt_review_scope(integer,integer,text) TO authenticated;
CREATE FUNCTION public.daftra_bi_receipt_review_scope_v1(p_year integer,p_offset integer,p_kind text) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $fn$ SELECT petatoe_bi_private.receipt_review_scope(p_year,p_offset,p_kind) $fn$;
REVOKE ALL ON FUNCTION public.daftra_bi_receipt_review_scope_v1(integer,integer,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_bi_receipt_review_scope_v1(integer,integer,text) TO authenticated;
