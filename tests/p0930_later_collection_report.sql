BEGIN;
-- Fixture writes are isolated and rolled back, with no external calls.
DO $test$
DECLARE actor uuid; q uuid; invoice_id uuid; test_row record; cycle uuid;
BEGIN
 IF has_function_privilege('anon','public.daftra_p0930_later_collection_report(integer,integer)','execute')
   OR NOT has_function_privilege('authenticated','public.daftra_p0930_later_collection_report(integer,integer)','execute') THEN RAISE EXCEPTION 'P0930_REPORT_GRANTS'; END IF;
 BEGIN
  PERFORM public.daftra_p0930_later_collection_report(2026,12);
  RAISE EXCEPTION 'P0930_EXPECT_DENIED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 SELECT f.approved_actor,f.issue,f.local_invoice INTO STRICT actor,q,invoice_id
 FROM petatoe_p12.finalization_evidence f JOIN public.sales_invoices i ON i.id=f.local_invoice
 WHERE NOT i.is_without_invoice AND f.executed_by<>'p0928_collection_v4' ORDER BY f.issue LIMIT 1;
 PERFORM set_config('request.jwt.claim.sub',actor::text,true);
 PERFORM set_config('request.jwt.claim.role','authenticated',true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',actor,'role','authenticated')::text,true);
 BEGIN
  PERFORM public.daftra_p0930_later_collection_report(2026,13);
  RAISE EXCEPTION 'P0930_EXPECT_INVALID_PERIOD';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 UPDATE petatoe_p12.finalization_evidence SET executed_by='p0928_collection_v4',remote_payment=NULL,payment_journal=NULL WHERE issue=q;
 INSERT INTO petatoe_p0913.collection_finalization(issue,gross,collected,outstanding,payment_count) VALUES(q,120,0,120,0);
 INSERT INTO petatoe_p0913.later_collection_receipts(issue,local_invoice,actor,receipt_reference,amount,paid_date,method,treasury_id,state,remote_payment,payment_journal,verified_at)
 VALUES(q,invoice_id,actor,'p0930-report-mock-paid',65,'2040-01-02','bank',2,'complete',999999999999891,999999999999892,clock_timestamp()),
       (q,invoice_id,actor,'p0930-report-mock-unknown',45,'2040-01-03','cash',1,'sent_unknown',NULL,NULL,NULL);
 SELECT * INTO STRICT test_row FROM public.daftra_p0930_later_collection_report(2040,1);
 IF test_row.method<>'bank' OR test_row.receipt_count<>1 OR test_row.received<>65 OR test_row.reversed<>0
   OR EXISTS(SELECT 1 FROM public.daftra_p0930_later_collection_report(2040,2)) THEN RAISE EXCEPTION 'P0930_REPORT_TOTALS'; END IF;

 INSERT INTO petatoe_p0913.correction_cycles(
  original_issue,request_id,original_operation,original_invoice,original_remote,original_journal,original_fingerprint,generation,visit_ids,origin,origin_sha256,
  gross,collected,receipt_count,reversal_plan,reason,actor,issue_date,state,remote_refund,refund_journal,financial_verified_at)
 SELECT q,i.request_id,f.operation,invoice_id,f.remote_invoice,f.invoice_journal,o.fingerprint,1,i.visit_ids,'{}',encode(sha256(convert_to('{}','UTF8')),'hex'),
  120,65,1,'{}','isolated receipt fixture',actor,'2040-02-01','financial_verified',999999999999893,999999999999894,clock_timestamp()
 FROM public.daftra_invoice_issue_requests i JOIN petatoe_p12.finalization_evidence f ON f.issue=i.id
 JOIN public.daftra_p0906_operation_ledger o ON o.id=f.operation WHERE i.id=q RETURNING id INTO cycle;
 INSERT INTO petatoe_p0913.correction_receipts(cycle_id,original_payment,original_journal,amount,method,treasury_id,original_date,original_reference,reverse_payment,reverse_journal,reverse_reference,reversed_at)
 VALUES(cycle,999999999999891,999999999999892,65,'bank',2,'2040-01-02','p0930-report-mock-paid',999999999999895,999999999999896,'p0930-report-mock-reverse',clock_timestamp());
 SELECT * INTO STRICT test_row FROM public.daftra_p0930_later_collection_report(2040,2);
 IF test_row.method<>'bank' OR test_row.receipt_count<>0 OR test_row.received<>0 OR test_row.reversed<>65 THEN RAISE EXCEPTION 'P0930_REPORT_REVERSAL_PERIOD'; END IF;
END $test$;

ROLLBACK;
SELECT 'P0930_LATER_COLLECTION_REPORT_PASS' result;
