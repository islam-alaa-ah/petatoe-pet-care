-- Report verified later receipts by bank/cash/card on the actual posting dates.
SET LOCAL lock_timeout='3s';
CREATE FUNCTION public.daftra_p0930_later_collection_report(p_year integer,p_month integer)
RETURNS TABLE(method text,receipt_count bigint,received numeric,reversed numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $function$
DECLARE
 first_date date;
 last_date date;
BEGIN
 IF auth.uid() IS NULL OR public.has_screen_permission('salesReports','view') IS NOT TRUE THEN
  RAISE EXCEPTION 'P0930_REPORT_DENIED' USING ERRCODE='42501';
 END IF;
 IF p_year IS NULL OR (p_year<>0 AND p_year NOT BETWEEN 2000 AND 9998)
   OR p_month IS NULL OR p_month NOT BETWEEN 0 AND 12 THEN
  RAISE EXCEPTION 'P0930_REPORT_PERIOD' USING ERRCODE='22023';
 END IF;
 IF p_year>0 THEN
  first_date:=make_date(p_year,greatest(p_month,1),1);
  last_date:=(first_date+CASE WHEN p_month=0 THEN interval '1 year' ELSE interval '1 month' END)::date;
 END IF;
 RETURN QUERY
 WITH verified AS (
  SELECT l.issue,f.local_invoice,l.remote_payment,l.method,l.amount,l.paid_date
  FROM petatoe_p0913.later_collection_receipts l
  JOIN petatoe_p12.finalization_evidence f ON f.issue=l.issue AND f.local_invoice=l.local_invoice
  JOIN public.sales_invoices i ON i.id=f.local_invoice
  WHERE l.state='complete' AND l.remote_payment IS NOT NULL AND l.payment_journal IS NOT NULL
    AND f.executed_by='p0928_collection_v4' AND NOT i.is_without_invoice
    AND (i.representative_id IS NULL OR public.can_access_representative(i.representative_id))
 ), entries AS (
  SELECT v.method,v.paid_date AS posted_date,v.amount AS received,0::numeric AS reversed,1 AS receipts
  FROM verified v
  UNION ALL
  SELECT v.method,c.issue_date,0::numeric,v.amount,0
  FROM verified v
  JOIN petatoe_p0913.correction_cycles c ON c.original_issue=v.issue AND c.original_invoice=v.local_invoice
  JOIN petatoe_p0913.correction_receipts r ON r.cycle_id=c.id AND r.original_payment=v.remote_payment
    AND r.amount=v.amount AND r.method=v.method
  WHERE c.state IN ('financial_verified','released') AND r.reverse_payment IS NOT NULL AND r.reverse_journal IS NOT NULL
 )
 SELECT e.method,sum(e.receipts),sum(e.received),sum(e.reversed)
 FROM entries e
 WHERE (first_date IS NULL OR e.posted_date>=first_date AND e.posted_date<last_date)
  AND (p_year<>0 OR p_month=0 OR extract(month from e.posted_date)=p_month)
 GROUP BY e.method ORDER BY e.method;
END;
$function$;
REVOKE ALL ON FUNCTION public.daftra_p0930_later_collection_report(integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0930_later_collection_report(integer,integer) TO authenticated;
