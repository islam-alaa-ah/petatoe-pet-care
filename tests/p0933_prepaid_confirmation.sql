BEGIN;

DO $verify$
DECLARE a record; actor record; d jsonb; e public.installation_collection_receipt_evidence%ROWTYPE; n int:=0; before_count bigint;
BEGIN
 SELECT r.id request_id,v.id visit_id,c.amount_collected,c.collected_at INTO STRICT a FROM public.installation_requests r JOIN public.installation_execution_visits v ON v.installation_request_id=r.id JOIN public.installation_request_collection c ON c.installation_request_id=r.id WHERE r.request_number='INS-2026-000814' AND v.visit_no=1;
 IF a.amount_collected<>317.00 THEN RAISE EXCEPTION 'P0933_AMOUNT_CHANGED';END IF;
 SELECT * INTO STRICT e FROM public.installation_collection_receipt_evidence WHERE request_id=a.request_id;
 IF e.event_id<>148 OR e.amount<>317.00 OR e.collected_at IS DISTINCT FROM a.collected_at OR petatoe_p0913.prepaid_confirmation_origin(e)<>138 THEN RAISE EXCEPTION 'P0933_PROVENANCE';END IF;
 IF (SELECT count(*) FROM public.installation_collection_events WHERE request_id=a.request_id)<>2 OR (SELECT count(*) FROM public.installation_financial_operations WHERE installation_request_id=a.request_id AND operation_type='collection')<>1 THEN RAISE EXCEPTION 'P0933_DUPLICATE_MOVEMENT';END IF;
 IF petatoe_p0913.record_prepaid_confirmation(a.request_id,a.visit_id,e.actor_id,e.operation_key) THEN RAISE EXCEPTION 'P0933_DUPLICATE_PROOF';END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=a.request_id) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=a.request_id) THEN RAISE EXCEPTION 'P0933_UNEXPECTED_INVOICE';END IF;
 IF EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e2 JOIN public.installation_requests r ON r.id=e2.request_id WHERE r.request_number='INS-2026-000815') THEN RAISE EXCEPTION 'P0933_ALREADY_CONFIRMED_TOUCHED';END IF;
 FOR actor IN SELECT id FROM public.user_profiles WHERE is_active AND petatoe_p0913.invoice_visit_p0932c(id,a.request_id,a.visit_id) LOOP
  PERFORM set_config('request.jwt.claim.sub',actor.id::text,true);PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',actor.id,'role','authenticated')::text,true);
  d:=public.daftra_p0931_confirmation_receipts(a.request_id,a.visit_id);
  IF d->>'state' IS DISTINCT FROM 'verified' OR d->>'total' IS DISTINCT FROM '317.00' OR jsonb_array_length(d->'rows')<>1 OR d#>>'{rows,0,eventId}' IS DISTINCT FROM '148' OR d->>'dispatchAllowed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'P0933_RECEIPT_READ_FAILED %',d;END IF;
  n:=n+1;
 END LOOP;
 IF n=0 THEN RAISE EXCEPTION 'P0933_NO_ACTOR';END IF;
 IF has_function_privilege('authenticated','petatoe_p0913.record_prepaid_confirmation(uuid,uuid,uuid,text)','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.prepaid_confirmation_origin(public.installation_collection_receipt_evidence)','EXECUTE') THEN RAISE EXCEPTION 'P0933_GRANT_LEAK';END IF;
 PERFORM set_config('p0933.result',jsonb_build_object('authorizedActors',n,'receiptState','verified','amount',e.amount,'eventId',e.event_id,'originEventId',138,'newFinancialOperations',0,'invoiceCreated',false)::text,true);
END $verify$;
SELECT current_setting('p0933.result')::jsonb result;

ROLLBACK;
