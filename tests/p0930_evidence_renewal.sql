BEGIN;
-- Exercise the existing worker save RPC without contacting Daftra or persisting test evidence.
DO $$ DECLARE b petatoe_p0913.linked_audit_baseline%ROWTYPE; j petatoe_p0913.controlled_mode%ROWTYPE; n uuid:=gen_random_uuid(); qty bigint; request jsonb; BEGIN
IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') THEN RAISE EXCEPTION 'busy'; END IF;
SELECT * INTO STRICT b FROM petatoe_p0913.linked_audit_baseline WHERE branch_id=1 AND staff_id=3 AND role_id=4;
SELECT * INTO STRICT j FROM petatoe_p0913.controlled_mode WHERE singleton;
SELECT count(*) INTO qty FROM petatoe_p0913.expanded_stock_admin_baseline;
UPDATE petatoe_p0913.evidence_job SET result='reading',nonce=n,sent_at=clock_timestamp(),revision=j.settings_revision,generation=j.generation WHERE singleton;
request:=jsonb_build_object('source','integration_readback','identity',b.username_sha256,'permissions',b.permissions,'refunds',b.refunds,'credits',b.credits,'stores',NULL);
IF public.daftra_p0926_evidence(gen_random_uuid(),'save',request) <> 'DENIED' THEN RAISE EXCEPTION 'nonce'; END IF;
IF public.daftra_p0926_evidence(n,'save',jsonb_set(request,'{refunds}',b.refunds||jsonb_build_array(jsonb_build_array('999999999999999','1','3','1','6','0',null,null,'1')))) <> 'BASELINE_HOLD' THEN RAISE EXCEPTION 'unexpected refund'; END IF;
IF public.daftra_p0926_evidence(n,'save',jsonb_set(request,'{refunds}',b.refunds-0)) <> 'BASELINE_HOLD' THEN RAISE EXCEPTION 'missing refund'; END IF;
IF public.daftra_p0926_evidence(n,'save',request) <> 'VERIFIED' THEN RAISE EXCEPTION 'financial evidence'; END IF;
IF (SELECT count(*) FROM petatoe_p0913.expanded_stock_admin_baseline) <> qty OR NOT petatoe_p0913.controlled_coverage_fresh() THEN RAISE EXCEPTION 'stock separation'; END IF;
IF has_function_privilege('anon','public.daftra_p0930_replacement_history(uuid,uuid,bigint)','EXECUTE')
OR has_function_privilege('authenticated','public.daftra_p0930_replacement_history(uuid,uuid,bigint)','EXECUTE')
OR NOT has_function_privilege('service_role','public.daftra_p0930_replacement_history(uuid,uuid,bigint)','EXECUTE') THEN RAISE EXCEPTION 'grants'; END IF;
END $$;
ROLLBACK;
SELECT 'P0930_EVIDENCE_ROLLBACK_PASS' result;
