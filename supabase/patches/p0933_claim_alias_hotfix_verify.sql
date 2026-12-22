-- Tests the existing unsent reservation; all claim/consume changes roll back.
-- Run only while the exact issue is still awaiting_issue and reserved.
BEGIN;
SET LOCAL lock_timeout='1s';
SET LOCAL statement_timeout='20s';
CREATE TEMP TABLE p0933_probe(role text,creator boolean,result text) ON COMMIT DROP;
DO $test$ DECLARE a record; q public.daftra_invoice_issue_requests%rowtype; l public.daftra_p0906_operation_ledger%rowtype; x jsonb; y jsonb; wrong_actor uuid; wrong_denied boolean; replay_denied boolean; n int:=0; BEGIN
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id='5bfba3b6-bb8a-43f3-9c96-ee9e090c0a27';
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id='37da2270-164f-46a9-bfdf-75784baf265c';
 IF q.status<>'awaiting_issue' OR l.state<>'reserved' OR l.remote_id IS NOT NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim WHERE issue_id=q.id OR operation_id=l.id) THEN RAISE EXCEPTION 'PROBE_SCOPE_CHANGED'; END IF;
 FOR a IN SELECT u.id,u.role::text role FROM public.user_profiles u WHERE u.is_active AND petatoe_p0913.invoice_issue_p0932c(u.id,q.id) LOOP
 BEGIN
 x:=petatoe_p0913.claim_reserved(q.id,a.id,l.id,l.fingerprint,6);
 IF x->>'state'<>'sent_unknown' OR x->>'operationId'<>l.id::text OR x->>'fingerprint'<>l.fingerprint OR x->>'dispatchAllowed'<>'false' OR x->>'consumeRequired'<>'true' OR x->>'ticket' IS NULL THEN RAISE EXCEPTION 'PROBE_CLAIM_SHAPE'; END IF;
 SELECT u.id INTO STRICT wrong_actor FROM public.user_profiles u WHERE u.id<>a.id AND u.is_active AND petatoe_p0913.invoice_issue_p0932c(u.id,q.id) LIMIT 1;
 wrong_denied:=false;
 BEGIN PERFORM petatoe_p0913.consume_ticket(q.id,l.id,wrong_actor,(x->>'ticket')::uuid,l.fingerprint,6); EXCEPTION WHEN OTHERS THEN IF SQLERRM='P0913_TICKET_INVALID_OR_CONSUMED' THEN wrong_denied:=true; ELSE RAISE; END IF; END;
 IF NOT wrong_denied THEN RAISE EXCEPTION 'PROBE_WRONG_ACTOR_ALLOWED'; END IF;
 y:=petatoe_p0913.consume_ticket(q.id,l.id,a.id,(x->>'ticket')::uuid,l.fingerprint,6);
 IF y->>'consumed'<>'true' OR y->>'operationId'<>l.id::text OR y->>'fingerprint'<>l.fingerprint OR y->'plan' IS DISTINCT FROM l.plan THEN RAISE EXCEPTION 'PROBE_CONSUME_SHAPE'; END IF;
 replay_denied:=false;
 BEGIN PERFORM petatoe_p0913.consume_ticket(q.id,l.id,a.id,(x->>'ticket')::uuid,l.fingerprint,6); EXCEPTION WHEN OTHERS THEN IF SQLERRM='P0913_TICKET_INVALID_OR_CONSUMED' THEN replay_denied:=true; ELSE RAISE; END IF; END;
 IF NOT replay_denied THEN RAISE EXCEPTION 'PROBE_REPLAY_ALLOWED'; END IF;
 RAISE EXCEPTION 'PROBE_PASS' USING ERRCODE='P0002';
 EXCEPTION WHEN SQLSTATE 'P0002' THEN IF SQLERRM<>'PROBE_PASS' THEN RAISE; END IF; INSERT INTO p0933_probe VALUES(a.role,a.id=q.actor_id,'PASS'); n:=n+1;
 END;
 END LOOP;
 IF n<>3 OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim WHERE issue_id=q.id OR operation_id=l.id) OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger WHERE id=l.id AND state='reserved' AND revision=0 AND remote_id IS NULL) THEN RAISE EXCEPTION 'PROBE_ROLLBACK_FAILED'; END IF;
END $test$;
SELECT * FROM p0933_probe;
ROLLBACK;
