-- Private rollback-only exercise of canonical reservation and one-shot claim.
DO $test$
DECLARE v uuid:=gen_random_uuid(); w uuid:=gen_random_uuid(); a uuid; r jsonb; replay jsonb; op uuid; fp text; baseline bigint; plan jsonb:='{"schemaVersion":1,"testOnly":true}'::jsonb;
BEGIN
 SELECT actor_id INTO STRICT a FROM public.daftra_invoice_issue_requests WHERE status='complete' ORDER BY created_at DESC LIMIT 1;
 SELECT count(*) INTO baseline FROM public.daftra_p0906_operation_ledger;
 BEGIN
 r:=public.daftra_p0906_ledger_reserve('invoice',NULL,a,plan,ARRAY[v,w]);
 op:=(r->>'id')::uuid; fp:=r->>'fingerprint';
 IF r->>'replay' IS DISTINCT FROM 'false' OR r->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'P0913_TEST_RESERVE'; END IF;
 replay:=public.daftra_p0906_ledger_reserve('invoice',NULL,a,plan,ARRAY[w,v]);
 IF replay->>'id' IS DISTINCT FROM op::text OR replay->>'replay' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'P0913_TEST_REPLAY'; END IF;
 BEGIN
 PERFORM public.daftra_p0906_ledger_reserve('invoice',NULL,a,plan,ARRAY[v]);
 RAISE EXCEPTION 'P0913_TEST_OVERLAP_FAILED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0906_VISIT_ALREADY_RESERVED' THEN RAISE; END IF; END;
 BEGIN
 PERFORM public.daftra_p0906_ledger_reserve('invoice',NULL,a,plan||'{"different":true}'::jsonb,ARRAY[v,w]);
 RAISE EXCEPTION 'P0913_TEST_CONFLICT_FAILED';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'P0906_SCOPE_CONFLICT' THEN RAISE; END IF; END;
 r:=public.daftra_p0906_ledger_advance_locked(op,0,fp,a,'claim');
 IF r->>'state' IS DISTINCT FROM 'sent_unknown' OR r->>'revision' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'P0913_TEST_CLAIM'; END IF;
 BEGIN
 PERFORM public.daftra_p0906_ledger_advance_locked(op,0,fp,a,'claim');
 RAISE EXCEPTION 'P0913_TEST_DUPLICATE_FAILED';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'P0906_STALE_TRANSITION' THEN RAISE; END IF; END;
 BEGIN
 PERFORM public.daftra_p0906_ledger_advance_locked(op,1,fp,a,'claim');
 RAISE EXCEPTION 'P0913_TEST_RESEND_FAILED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0906_INVALID_TRANSITION' THEN RAISE; END IF; END;
 RAISE EXCEPTION 'P0913_TEST_ROLLBACK';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0913_TEST_ROLLBACK' THEN RAISE; END IF;
 END;
 IF (SELECT count(*) FROM public.daftra_p0906_operation_ledger)<>baseline OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_visits WHERE visit_id IN(v,w)) OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit WHERE operation_id=op) THEN RAISE EXCEPTION 'P0913_TEST_ROLLBACK_FAILED'; END IF;
END $test$;