-- Read-only post-deployment verification in a rollback transaction. Uses actual eligible users as
-- simulated JWT claims; no financial writes and no assertion that a live user executed the action.
BEGIN;
DO $test$ DECLARE a record; req uuid; vis uuid; proof jsonb; n int:=0; BEGIN
 SELECT r.id,v.id INTO STRICT req,vis FROM public.installation_requests r JOIN public.installation_execution_visits v ON v.installation_request_id=r.id WHERE r.request_number='INS-2026-000813';
 FOR a IN SELECT id FROM public.user_profiles WHERE is_active AND petatoe_p0913.invoice_visit_p0932c(id,req,vis) LOOP
  PERFORM set_config('request.jwt.claim.sub',a.id::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a.id,'role','authenticated')::text,true);
  proof:=public.daftra_p0931_confirmation_receipts(req,vis);
  IF proof->>'state' IS DISTINCT FROM 'verified' OR proof->>'total' IS DISTINCT FROM '306.98' OR jsonb_array_length(proof->'rows')<>1 OR proof#>>'{rows,0,eventId}' IS DISTINCT FROM '140' THEN RAISE EXCEPTION 'P0933_SITE_RECEIPT_PROOF_FAILED'; END IF;
  n:=n+1;
 END LOOP;
 IF n<1 THEN RAISE EXCEPTION 'P0933_TEST_NO_ACTOR'; END IF;
END $test$;
ROLLBACK;
