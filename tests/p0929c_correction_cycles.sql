BEGIN;
-- All test writes are rolled back. No external action; no production financial document.
DO $t$
DECLARE q record; o jsonb; plan jsonb; claim jsonb; proof jsonb; st jsonb; id2 uuid; cid uuid; ids uuid[]; old_scope text; new_scope text; new_plan jsonb; led jsonb; n integer:=0; original_read jsonb; x jsonb; fresh_plan jsonb; lines jsonb; review jsonb; hand jsonb; services jsonb; expected_amount numeric:=100; baseline petatoe_p0913.linked_audit_baseline%ROWTYPE; gen bigint; nonce_test uuid:=gen_random_uuid(); payload jsonb; rolled_snapshot jsonb; rolled jsonb; old_reserved uuid; obs_renew timestamptz; other_request uuid; done_issue public.daftra_invoice_issue_requests%ROWTYPE;
BEGIN
 IF has_function_privilege('anon','public.daftra_p0929_correction_port(uuid,uuid,bigint,text,jsonb)','execute') OR has_function_privilege('authenticated','public.daftra_p0929_correction_port(uuid,uuid,bigint,text,jsonb)','execute') OR NOT has_function_privilege('service_role','public.daftra_p0929_correction_port(uuid,uuid,bigint,text,jsonb)','execute') OR has_table_privilege('service_role','petatoe_p0913.correction_cycles','insert') OR has_table_privilege('authenticated','petatoe_p0913.correction_receipts','select') THEN RAISE EXCEPTION 'TEST_ACL';END IF;n:=n+1;
 PERFORM set_config('request.jwt.claim.role','service_role',true);PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
 FOR q IN SELECT a.id,a.actor_id,a.visit_ids,f.operation,l.scope_key,l.plan FROM public.daftra_invoice_issue_requests a JOIN petatoe_p12.finalization_evidence f ON f.issue=a.id JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation WHERE a.status='complete' ORDER BY a.created_at LOOP
  st:=public.daftra_p0929_correction_port(q.actor_id,q.id,6,'status',null);
  IF st->>'state' IS DISTINCT FROM 'none' OR st#>>'{origin,origin,issue,id}' IS DISTINCT FROM q.id::text OR st#>>'{origin,origin,ledger,id}' IS DISTINCT FROM q.operation::text OR st#>>'{origin,originSha256}' IS DISTINCT FROM encode(sha256(convert_to((st#>'{origin,origin}')::text,'UTF8')),'hex') OR jsonb_array_length(st#>'{origin,receipts}')<>jsonb_array_length(q.plan->'paymentEvents') OR st#>>'{origin,generation}' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'TEST_ORIGIN %',q.id;END IF;
  SELECT array_agg(v ORDER BY v) INTO ids FROM unnest(q.visit_ids) v;
  IF petatoe_p0913.correction_invoice_scope(ids,q.id::text) IS DISTINCT FROM q.scope_key OR public.daftra_p09_internal_invoice_plan(ids)->>'operationId' IS DISTINCT FROM q.operation::text THEN RAISE EXCEPTION 'TEST_INITIAL_SCOPE';END IF;
  n:=n+1;
 END LOOP;
 IF n<>7 THEN RAISE EXCEPTION 'TEST_BASELINE_COUNT %',n;END IF;
 SELECT a.id,a.actor_id,a.request_id,a.anchor_visit_id,a.visit_ids,a.intent,a.snapshot,a.snapshot_sha256,f.operation,f.remote_invoice,f.invoice_journal,l.scope_key,l.plan INTO STRICT q FROM public.daftra_invoice_issue_requests a JOIN petatoe_p12.finalization_evidence f ON f.issue=a.id JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation WHERE a.status='complete' AND l.plan->>'schemaVersion'='1' ORDER BY a.created_at LIMIT 1;
 SELECT array_agg(v ORDER BY v) INTO ids FROM unnest(q.visit_ids) v;
 original_read:=public.daftra_p09_internal_invoice_plan(ids);
 o:=petatoe_p0913.correction_origin(q.actor_id,q.id,6);
 plan:=jsonb_build_object('contract','FULL_RECEIPT_REVERSAL_V1','remoteInvoice',q.remote_invoice::text,'clientId',q.plan#>>'{intent,clientId}','originalInvoiceJournal',q.invoice_journal::text,'gross',o->>'gross','reversedTotal',o->>'collected','uncollected',to_char((o->>'gross')::numeric-(o->>'collected')::numeric,'FM999999999999990.00'),'payments',(SELECT coalesce(jsonb_agg(z||jsonb_build_object('clientAccount','101','treasuryAccount','102')),'[]'::jsonb) FROM jsonb_array_elements(o->'receipts') z));
 fresh_plan:=jsonb_build_object('date',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date,'originSha256',o->>'originSha256','plan',plan,'reason','isolated rehearsal only');
 UPDATE petatoe_p0913.linked_audit_baseline SET observed_at=clock_timestamp(),expires_at=clock_timestamp()+interval '15 minutes';
 BEGIN PERFORM public.daftra_p0929_correction_port(q.actor_id,q.id,7,'status',null);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_REVISION' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_correction_port('00000000-0000-4000-8000-000000000001',q.id,6,'status',null);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN insufficient_privilege THEN n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_correction_port(q.actor_id,q.id,6,'reserve',fresh_plan||'{"originSha256":"wrong"}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_PLAN_MISMATCH' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_correction_port(q.actor_id,q.id,6,'reserve',fresh_plan||jsonb_build_object('plan',plan||'{"reversedTotal":"0.01"}'));RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_PLAN_MISMATCH' THEN RAISE;END IF;n:=n+1;END;
 claim:=public.daftra_p0929_correction_port(q.actor_id,q.id,6,'reserve',fresh_plan);cid:=(claim->>'cycleId')::uuid;
 IF claim->>'reserved'<>'true' OR claim->>'dispatchAllowed'<>'false' OR claim->>'unlockAllowed'<>'false' THEN RAISE EXCEPTION 'TEST_CLAIM';END IF;n:=n+1;
 st:=public.daftra_p0929_correction_port(q.actor_id,q.id,6,'status',null);
 IF st->>'state'<>'reserved' OR st->>'cycleId' IS DISTINCT FROM cid::text OR (SELECT count(*) FROM petatoe_p0913.correction_receipts WHERE cycle_id=cid)<>jsonb_array_length(o->'receipts') THEN RAISE EXCEPTION 'TEST_READBACK';END IF;n:=n+1;
 BEGIN PERFORM public.daftra_p0929_correction_port(q.actor_id,q.id,6,'reserve',fresh_plan);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_RESERVE_HOLD' THEN RAISE;END IF;n:=n+1;END;
 CREATE TEMP TABLE p0929c_fence_probe(issue uuid) ON COMMIT DROP;
 CREATE TRIGGER test_receipt BEFORE INSERT ON p0929c_fence_probe FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.block_later_receipt_during_correction();
 CREATE TRIGGER test_legacy BEFORE INSERT ON p0929c_fence_probe FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.block_legacy_refund_during_correction();
 BEGIN INSERT INTO p0929c_fence_probe VALUES(q.id);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT IN ('P0929C_RECEIPT_FENCE','P0929C_LEGACY_REFUND_FENCE') THEN RAISE;END IF;n:=n+1;END;
 INSERT INTO p0929c_fence_probe VALUES('00000000-0000-4000-8000-000000000001');n:=n+1;
 SELECT z INTO x FROM jsonb_array_elements(o->'receipts') z LIMIT 1;
 proof:=jsonb_build_object('cycleId',cid,'reference',claim->>'reference','refund','999999999999901','refundJournal','999999999999902','reversedTotal',o->>'collected','payments',jsonb_build_array(jsonb_build_object('originalPayment',x->>'remotePayment','originalJournal',x->>'paymentJournal','amount',x->>'amount','method',x->>'method','treasuryId',x->>'treasuryId','date',fresh_plan->>'date','reversePayment','999999999999903','reverseJournal','999999999999904','reference','PETATOE-REV-'||cid::text||'-'||(x->>'remotePayment'))));
 BEGIN PERFORM public.daftra_p0929_correction_port(q.actor_id,q.id,6,'verify_financial',proof||'{"payments":[]}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_PROOF_HOLD' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_correction_port(q.actor_id,q.id,6,'verify_financial',proof||jsonb_build_object('refundJournal',q.invoice_journal::text));RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_PROOF_CONFLICT' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_correction_port(q.actor_id,q.id,6,'verify_financial',jsonb_set(proof,'{payments,0,treasuryId}','"99"'));RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_PAYMENT_PROOF' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_correction_port(q.actor_id,q.id,6,'verify_financial',jsonb_set(proof,'{payments,0,reverseJournal}',to_jsonb(x->>'paymentJournal')));RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_PAYMENT_PROOF' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_correction_port(q.actor_id,q.id,6,'release',jsonb_build_object('cycleId',cid));RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_RELEASE_HOLD' THEN RAISE;END IF;n:=n+1;END;
 st:=public.daftra_p0929_correction_port(q.actor_id,q.id,6,'verify_financial',proof);
 IF st->>'financialVerified'<>'true' OR st->>'unlockAllowed'<>'false' OR st->>'replay'<>'false' THEN RAISE EXCEPTION 'TEST_VERIFY';END IF;n:=n+1;
 IF (public.daftra_p0929_correction_port(q.actor_id,q.id,6,'verify_financial',proof)->>'replay')<>'true' THEN RAISE EXCEPTION 'TEST_REPLAY';END IF;n:=n+1;
 IF public.daftra_p09_internal_invoice_plan(ids) IS DISTINCT FROM original_read OR NOT EXISTS(SELECT 1 FROM public.sales_invoices i JOIN petatoe_p12.finalization_evidence f ON f.local_invoice=i.id WHERE f.issue=q.id AND i.status='صادرة') THEN RAISE EXCEPTION 'TEST_ORIGINAL_UNCHANGED';END IF;n:=n+1;

 st:=public.daftra_p0929_correction_port(q.actor_id,q.id,6,'release',jsonb_build_object('cycleId',cid));
 IF st->>'released' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'TEST_RELEASE %',st;END IF;n:=n+1;
 IF petatoe_p0913.correction_historical_plan(q.id)->>'operationId' IS DISTINCT FROM q.operation::text THEN RAISE EXCEPTION 'TEST_ARCHIVED_PLAN';END IF;n:=n+1;
 IF EXISTS(SELECT 1 FROM public.daftra_p0906_operation_visits WHERE operation_id=q.operation) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_request_visits WHERE issue_request_id=q.id) THEN RAISE EXCEPTION 'TEST_ACTIVE_SLOT';END IF;n:=n+1;
 IF (SELECT amount_collected FROM public.installation_request_collection WHERE installation_request_id=q.request_id)<>0 OR EXISTS(SELECT 1 FROM public.sales_invoices i JOIN petatoe_p12.finalization_evidence f ON f.local_invoice=i.id WHERE f.issue=q.id AND i.status<>'ملغاة') THEN RAISE EXCEPTION 'TEST_RESET';END IF;n:=n+1;
 IF public.daftra_p0929_correction_port(q.actor_id,q.id,6,'release',jsonb_build_object('cycleId',cid))->>'replay' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'TEST_RELEASE_REPLAY';END IF;n:=n+1;
 PERFORM set_config('request.jwt.claim.sub',q.actor_id::text,true);PERFORM set_config('request.jwt.claim.role','authenticated',true);PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',q.actor_id,'role','authenticated')::text,true);
 SELECT jsonb_agg(jsonb_build_object('request_service_id',id,'service_type_id',service_type_id,'quantity',quantity,'unit_price',unit_price-10) ORDER BY id) INTO services FROM public.installation_request_services WHERE installation_request_id=q.request_id;
 PERFORM public.update_installation_completion_workspace(q.request_id,q.anchor_visit_id,services,0,jsonb_build_object('amount_collected',expected_amount,'payment_method','نقدي'));
 SELECT jsonb_agg(jsonb_build_object('requestServiceId',request_service_id,'scheduledQuantity',scheduled_quantity,'executedQuantity',scheduled_quantity) ORDER BY request_service_id) INTO lines FROM public.installation_execution_visit_services WHERE visit_id=ANY(ids);
 review:=public.daftra_p0915_review_handoff(q.request_id,q.anchor_visit_id,ids,lines);
 IF review->>'generalEligible' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'TEST_REVIEW %',review;END IF;n:=n+1;
 hand:=public.daftra_p0915_general_handoff(q.request_id,q.anchor_visit_id,ids,6,review->>'scopeSha256',lines,'completed',null,null,'p0913:'||(review->>'scopeSha256'));
 st:=public.daftra_p0915_general_handoff(q.request_id,q.anchor_visit_id,ids,6,review->>'scopeSha256',lines,'completed',null,null,'p0913:'||(review->>'scopeSha256'));
 IF st->>'id' IS DISTINCT FROM hand->>'id' OR st->>'replay' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'P0930_LOCAL_HANDOFF_REPLAY'; END IF;
 BEGIN
   PERFORM public.daftra_p0915_general_handoff(q.request_id,q.anchor_visit_id,ids,6,review->>'scopeSha256',lines,'completed',null,'changed note','p0913:'||(review->>'scopeSha256'));
   RAISE EXCEPTION 'P0930_EXPECT_REPLAY_CONFLICT';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P090607B_REPLAY_CONFLICT' THEN RAISE; END IF; END;
 SELECT replacement_issue INTO id2 FROM petatoe_p0913.correction_cycles WHERE id=cid;
 IF id2 IS NULL THEN RAISE EXCEPTION 'TEST_REPLACEMENT %',hand;END IF;n:=n+1;
 new_plan:=petatoe_p0913.build_paid_service_plan(id2);
 IF new_plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR new_plan#>>'{intent,reference}' IS NOT DISTINCT FROM q.plan#>>'{intent,reference}' OR jsonb_array_length(new_plan->'paymentEvents')<>1 OR (new_plan#>>'{paymentEvents,0,amount}')::numeric<>expected_amount OR new_plan#>>'{paymentEvents,0,reference}' IS NOT DISTINCT FROM q.plan#>>'{paymentEvents,0,reference}' THEN RAISE EXCEPTION 'TEST_REPLACEMENT_PLAN %',new_plan;END IF;n:=n+1;
 PERFORM set_config('request.jwt.claim.role','service_role',true);PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
 -- Simulate a V4 issue left reserved yesterday. Nothing is sent in this transaction.
 IF (new_plan#>>'{intent,executionDate}')::date<(new_plan#>>'{intent,issueDate}')::date THEN
   SELECT snapshot INTO rolled_snapshot FROM public.daftra_invoice_issue_requests WHERE id=id2;
   rolled_snapshot:=jsonb_set(rolled_snapshot,'{issueDate}',to_jsonb((new_plan#>>'{intent,issueDate}')::date-1));
   UPDATE public.installation_collection_receipt_evidence SET collected_at=collected_at-interval '1 day'
   WHERE event_id=(rolled_snapshot#>>'{receipts,0,eventId}')::bigint;
   rolled_snapshot:=jsonb_set(rolled_snapshot,'{receipts,0,collectedAt}',(SELECT to_jsonb(collected_at) FROM public.installation_collection_receipt_evidence
    WHERE event_id=(rolled_snapshot#>>'{receipts,0,eventId}')::bigint));
   UPDATE public.daftra_invoice_issue_requests SET snapshot=rolled_snapshot,snapshot_sha256=encode(sha256(convert_to(rolled_snapshot::text,'UTF8')),'hex') WHERE id=id2;
   rolled:=petatoe_p0913.build_paid_service_plan(id2);
   st:=public.daftra_p0906_ledger_reserve('invoice',petatoe_p0913.correction_invoice_scope(ids,id2::text),q.actor_id,rolled,ids);
   old_reserved:=(st->>'id')::uuid;
   IF old_reserved IS NULL THEN RAISE EXCEPTION 'P0930_ROLLOVER_TEST_RESERVE'; END IF;
   UPDATE petatoe_p0913.controlled_live_scope SET authorized_at=clock_timestamp()-interval '16 minutes',expires_at=clock_timestamp()-interval '2 minutes';
   obs_renew:=clock_timestamp();
   UPDATE petatoe_p0913.linked_audit_baseline SET observed_at=obs_renew,expires_at=obs_renew+interval '15 minutes';
   st:=jsonb_build_object('renewed',petatoe_p0913.renew_unsent_invoice_day(6,obs_renew));
   IF st->>'renewed' IS DISTINCT FROM id2::text
      OR petatoe_p0913.build_paid_service_plan(id2)#>>'{intent,issueDate}' IS DISTINCT FROM new_plan#>>'{intent,issueDate}'
      OR (SELECT snapshot-'issueDate' FROM public.daftra_invoice_issue_requests WHERE id=id2) IS DISTINCT FROM rolled_snapshot-'issueDate'
      OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.issue_date_renewals r WHERE r.issue_id=id2 AND r.cancelled_operation=old_reserved)
      OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger l WHERE l.id=old_reserved AND l.state='cancelled' AND l.remote_id IS NULL)
   THEN RAISE EXCEPTION 'P0930_ROLLOVER_RENEWAL %',st; END IF;
   IF petatoe_p0913.renew_unsent_invoice_day(6,obs_renew) IS NOT NULL THEN RAISE EXCEPTION 'P0930_ROLLOVER_REPLAY'; END IF;
 END IF;
 led:=public.daftra_p0913_execution_port(q.actor_id,id2,'reserve',6);
 IF led->>'state'<>'reserved' OR led->>'id'=q.operation::text OR petatoe_p0913.correction_historical_plan(q.id)->>'operationId' IS DISTINCT FROM q.operation::text THEN RAISE EXCEPTION 'TEST_NEW_LEDGER %',led;END IF;n:=n+1;
 IF public.daftra_p0913_execution_port(q.actor_id,q.id,'audit',6)#>>'{snapshot,operationId}' IS DISTINCT FROM q.operation::text THEN RAISE EXCEPTION 'TEST_ARCHIVED_AUDIT';END IF;n:=n+1;

 SELECT r.id INTO STRICT other_request
 FROM public.installation_requests r JOIN public.daftra_customer_links d ON d.crm_id=r.customer_id AND d.branch_id=1
 WHERE d.daftra_id::text<>q.plan#>>'{intent,clientId}' LIMIT 1;
 IF NOT petatoe_p0913.invoice_queue_blocks(other_request,6,true) THEN RAISE EXCEPTION 'P0930_ACTIVE_SCOPE'; END IF;

 SELECT * INTO STRICT baseline FROM petatoe_p0913.linked_audit_baseline WHERE branch_id=1 AND staff_id=3 AND role_id=4;
 SELECT generation INTO gen FROM petatoe_p0913.controlled_mode WHERE singleton;
 IF public.daftra_p0930_replacement_history(q.actor_id,id2,6)->0->>'refundId' <> '999999999999901' THEN RAISE EXCEPTION 'P0930_HISTORY';END IF;
 IF petatoe_p0913.controlled_issue_allowed(q.actor_id,id2,6) IS NOT TRUE THEN RAISE EXCEPTION 'P0930_INITIAL_SCOPE';END IF;
 UPDATE petatoe_p0913.controlled_live_scope SET authorized_at=clock_timestamp()-interval '16 minutes',expires_at=clock_timestamp()-interval '2 minutes';
 UPDATE petatoe_p0913.evidence_job SET nonce=nonce_test,sent_at=clock_timestamp(),revision=6,generation=gen,result='reading' WHERE singleton;
 payload:=jsonb_build_object('source','integration_readback','identity',baseline.username_sha256,'permissions',baseline.permissions,'credits',baseline.credits,
 'refunds',baseline.refunds||jsonb_build_array(jsonb_build_array('999999999999901',q.plan#>>'{intent,clientId}','3','1','6','0',null,null,q.remote_invoice::text)));
 IF public.daftra_p0926_evidence(nonce_test,'save',payload) <> 'VERIFIED' OR petatoe_p0913.controlled_issue_allowed(q.actor_id,id2,6) IS NOT TRUE THEN RAISE EXCEPTION 'P0930_RENEW_RESERVED';END IF;
 st:=public.daftra_p0913_execution_port(q.actor_id,id2,'status',6);
 claim:=public.daftra_p0913_execution_port(q.actor_id,id2,'claim',6,(st#>>'{ledger,operationId}')::uuid,st#>>'{ledger,fingerprint}');
 IF claim->>'state' IS DISTINCT FROM 'sent_unknown' THEN RAISE EXCEPTION 'P0930_CLAIM_FIXTURE';END IF;
 UPDATE petatoe_p0913.controlled_live_scope SET authorized_at=clock_timestamp()-interval '16 minutes',expires_at=clock_timestamp()-interval '2 minutes';
 UPDATE petatoe_p0913.evidence_job SET nonce=nonce_test,sent_at=clock_timestamp(),revision=6,generation=gen,result='reading' WHERE singleton;
 IF public.daftra_p0926_evidence(nonce_test,'save',payload) <> 'VERIFIED' OR petatoe_p0913.controlled_issue_allowed(q.actor_id,id2,6) IS TRUE THEN RAISE EXCEPTION 'P0930_REARM_UNKNOWN';END IF;

 UPDATE petatoe_p0913.dispatch_claim SET claimed_at=clock_timestamp()-interval '25 seconds' WHERE issue_id=id2;
 IF petatoe_p0913.invoice_queue_blocks(other_request,6,true) THEN RAISE EXCEPTION 'P0930_OTHER_CUSTOMER_BLOCKED'; END IF;
 IF NOT petatoe_p0913.invoice_queue_blocks(q.request_id,6,true)
   OR NOT petatoe_p0913.invoice_queue_blocks(other_request,6,false)
   OR NOT petatoe_p0913.invoice_queue_blocks(other_request,7,true)
 THEN RAISE EXCEPTION 'P0930_ISOLATION_FENCE'; END IF;
 IF public.daftra_p0913_execution_port(q.actor_id,id2,'status',6)#>>'{ledger,ledgerState}' IS DISTINCT FROM 'sent_unknown'
 THEN RAISE EXCEPTION 'P0930_RECOVERY_CHANGED'; END IF;
 BEGIN
   PERFORM public.daftra_p0913_execution_port(q.actor_id,id2,'claim',6,(claim->>'operationId')::uuid,claim->>'fingerprint');
   RAISE EXCEPTION 'P0930_REPLAY_EXPECTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0913_DISPATCH_DISABLED' THEN RAISE; END IF; END;

 SELECT src.* INTO STRICT done_issue FROM public.daftra_invoice_issue_requests src
 JOIN petatoe_p12.finalization_evidence e ON e.issue=src.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation
 WHERE src.status='complete' AND src.id<>q.id AND l.state='complete'
   AND l.plan->>'snapshotSha256'=src.snapshot_sha256 AND src.snapshot->>'scopeSha256'~'^[0-9a-f]{64}$'
 ORDER BY src.created_at LIMIT 1;
 UPDATE petatoe_p0913.controlled_live_scope
 SET request_id=done_issue.request_id,anchor_visit_id=done_issue.anchor_visit_id,actor_id=done_issue.actor_id,
     scope_sha256=done_issue.snapshot->>'scopeSha256',settings_revision=(done_issue.snapshot->>'modeRevision')::bigint;
 CREATE TEMP TABLE issue_scope_fixture (LIKE public.daftra_invoice_issue_requests) ON COMMIT DROP;
 CREATE TRIGGER p0930_test_retire AFTER UPDATE OF status ON issue_scope_fixture
 FOR EACH ROW WHEN (OLD.status='awaiting_issue' AND NEW.status='complete')
 EXECUTE FUNCTION petatoe_p0913.retire_completed_issue_scope();
 INSERT INTO issue_scope_fixture SELECT done_issue.*;
 UPDATE issue_scope_fixture SET status='awaiting_issue';
 UPDATE issue_scope_fixture SET status='complete';
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE request_id=done_issue.request_id)
 THEN RAISE EXCEPTION 'P0930_COMPLETE_SCOPE_NOT_RETIRED'; END IF;

 RAISE NOTICE 'TEST_COUNT %',n;
END $t$;
SELECT 'P0930_GO_LIVE_ROLLOVER_AND_ISOLATION_PASS' result;
ROLLBACK;
