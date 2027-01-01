-- P10 session invoices: fill nullable VAT columns only during trusted, transaction-bound finalization.
DO $guard$
BEGIN
 IF md5(pg_get_functiondef('public.p10_guard_session_local_invoice()'::regprocedure)) <> '60944f92d74c4f12af237bb60d8b1874' THEN RAISE EXCEPTION 'P10_LOCAL_INVOICE_BASELINE_CHANGED'; END IF;
 IF md5(pg_get_functiondef('public.p090607b_protect_queued_request()'::regprocedure)) <> '64d5d1173b243005577fe751a467eae3' THEN RAISE EXCEPTION 'P10_QUEUE_GUARD_BASELINE_CHANGED'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION public.p10_guard_session_local_invoice() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $fn$
DECLARE s public.p10_contract_sessions%rowtype; gross numeric; net numeric; vat numeric; rate numeric;
BEGIN
 SELECT * INTO s FROM public.p10_contract_sessions WHERE request_id=NEW.installation_request_id;
 IF NOT FOUND THEN RETURN NEW; END IF;
 -- Never infer payment or bypass the verified finalizer. The local insert supplies a net amount;
 -- its legacy final_amount/tax columns are nullable, so use the already verified immutable plan.
 IF NEW.is_without_invoice IS DISTINCT FROM false THEN
  RAISE EXCEPTION 'P10_SESSION_PROTECTED_INVOICE_REQUIRED' USING ERRCODE='23514';
 END IF;
 SELECT (q.snapshot->>'gross')::numeric,(q.snapshot->>'net')::numeric,(q.snapshot->>'taxRate')::numeric
 INTO gross,net,rate
 FROM petatoe_p0913.local_finalize_permit f
 JOIN public.daftra_invoice_issue_requests q ON q.id=f.issue
 JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation
 WHERE f.tx=pg_current_xact_id() AND f.actor=auth.uid()
 AND f.request_id=s.request_id AND f.request_id=NEW.installation_request_id
 AND f.canonical_visit=NEW.installation_execution_visit_id
 AND f.invoice_number=NEW.invoice_number AND f.invoice_date=NEW.invoice_date
 AND f.customer_id=NEW.customer_id AND f.net=NEW.invoice_amount
 AND NEW.source_type='installation' AND NEW.status='صادرة'
 AND q.status='awaiting_issue' AND q.request_id=s.request_id AND q.anchor_visit_id=s.initial_visit_id
 AND q.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4' AND q.snapshot->'receipts'='[]'::jsonb
 AND (q.snapshot->>'cumulativeCollectionInformational')::numeric=0
 AND q.snapshot_sha256=encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 AND l.state='remote_verified' AND l.remote_id=f.remote_invoice
 AND l.plan->>'issueRequestId'=q.id::text AND l.plan->>'snapshotSha256'=q.snapshot_sha256
 AND l.plan#>>'{intent,roundingContract}'='EXPANDED_COLLECTION_V4'
 AND (l.plan#>>'{intent,gross}')::numeric=(q.snapshot->>'gross')::numeric
 AND (l.plan#>>'{intent,net}')::numeric=(q.snapshot->>'net')::numeric
 AND (l.plan#>>'{intent,collected}')::numeric=0
 AND (l.plan#>>'{intent,outstanding}')::numeric=s.agreed_value
 AND (l.plan#>>'{intent,vat}')::numeric=(q.snapshot->>'gross')::numeric-(q.snapshot->>'net')::numeric
 AND f.net=(q.snapshot->>'net')::numeric;
 IF NOT FOUND OR gross IS DISTINCT FROM s.agreed_value OR net IS DISTINCT FROM NEW.invoice_amount OR rate IS DISTINCT FROM 15::numeric OR net<0 OR gross<net THEN
  RAISE EXCEPTION 'P10_SESSION_PROTECTED_INVOICE_REQUIRED' USING ERRCODE='23514';
 END IF;
 vat:=gross-net;
 IF (NEW.final_amount IS NOT NULL AND NEW.final_amount IS DISTINCT FROM gross)
 OR (NEW.tax_rate IS NOT NULL AND NEW.tax_rate IS DISTINCT FROM rate)
 OR (NEW.tax_amount IS NOT NULL AND NEW.tax_amount IS DISTINCT FROM vat) THEN
  RAISE EXCEPTION 'P10_SESSION_PROTECTED_INVOICE_REQUIRED' USING ERRCODE='23514';
 END IF;
 NEW.final_amount:=gross; NEW.tax_rate:=rate; NEW.tax_amount:=vat;
 RETURN NEW;
END $fn$;
DO $verify$
BEGIN
 IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_guard_session_local_invoice()'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres}'
 OR md5(pg_get_functiondef('public.p090607b_protect_queued_request()'::regprocedure)) <> '64d5d1173b243005577fe751a467eae3'
 THEN RAISE EXCEPTION 'P10_LOCAL_INVOICE_ACL_OR_GUARD_CHANGED'; END IF;
END $verify$;
-- Non-financial test fixture: use a temporary copy, not the real invoice table.
CREATE TEMP TABLE p10_local_guard_fixture (LIKE public.sales_invoices) ON COMMIT DROP;
CREATE TRIGGER p10_test_guard BEFORE INSERT ON p10_local_guard_fixture FOR EACH ROW EXECUTE FUNCTION public.p10_guard_session_local_invoice();
DO $test$
DECLARE s public.p10_contract_sessions%rowtype; c uuid; test_count integer:=0;
BEGIN
 SELECT * INTO s FROM public.p10_contract_sessions ORDER BY id LIMIT 1;
 IF FOUND THEN
  SELECT customer_id INTO STRICT c FROM public.installation_requests WHERE id=s.request_id;
  BEGIN
   INSERT INTO pg_temp.p10_local_guard_fixture(id,invoice_number,customer_id,installation_request_id,installation_execution_visit_id,invoice_amount,final_amount,invoice_date,source_type,status,is_without_invoice)
   VALUES(gen_random_uuid(),'FIXTURE-NO-PERMIT',c,s.request_id,s.initial_visit_id,round(s.agreed_value/1.15,2),s.agreed_value,s.scheduled_date,'installation','صادرة',false);
   RAISE EXCEPTION 'P10_TEST_UNPROTECTED_INSERT_ALLOWED';
  EXCEPTION WHEN check_violation THEN
   IF SQLERRM<>'P10_SESSION_PROTECTED_INVOICE_REQUIRED' THEN RAISE; END IF;
   test_count:=test_count+1;
  END;
  BEGIN
   INSERT INTO pg_temp.p10_local_guard_fixture(id,invoice_number,customer_id,installation_request_id,installation_execution_visit_id,invoice_amount,invoice_date,source_type,status,is_without_invoice)
   VALUES(gen_random_uuid(),'FIXTURE-NO-INVOICE',c,s.request_id,s.initial_visit_id,round(s.agreed_value/1.15,2),s.scheduled_date,'installation','صادرة',true);
   RAISE EXCEPTION 'P10_TEST_NO_INVOICE_ALLOWED';
  EXCEPTION WHEN check_violation THEN
   IF SQLERRM<>'P10_SESSION_PROTECTED_INVOICE_REQUIRED' THEN RAISE; END IF;
   test_count:=test_count+1;
  END;
  IF test_count<>2 THEN RAISE EXCEPTION 'P10_TEST_GUARD_FAILED'; END IF;
 END IF;
END $test$;
