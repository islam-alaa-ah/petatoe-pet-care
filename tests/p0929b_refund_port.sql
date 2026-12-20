BEGIN;
-- Isolated rehearsal: no external write and no persistent evidence change.
DO $test$
DECLARE q record;sc jsonb;i jsonb;payload jsonb;claim jsonb;proof jsonb;st jsonb;n integer:=0;
BEGIN
 IF has_function_privilege('anon','public.daftra_p0929_refund_port(uuid,uuid,bigint,text,jsonb)','execute') OR has_function_privilege('authenticated','public.daftra_p0929_refund_port(uuid,uuid,bigint,text,jsonb)','execute') OR NOT has_function_privilege('service_role','public.daftra_p0929_refund_port(uuid,uuid,bigint,text,jsonb)','execute') OR has_table_privilege('service_role','petatoe_p0913.refund_operations','insert') THEN RAISE EXCEPTION 'TEST_ACL';END IF;n:=n+1;
 SELECT a.id,a.actor_id,f.remote_invoice,f.invoice_journal,l.plan INTO STRICT q FROM public.daftra_invoice_issue_requests a JOIN petatoe_p12.finalization_evidence f ON f.issue=a.id JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation WHERE a.status='complete' AND l.plan->>'schemaVersion'='1' ORDER BY a.created_at LIMIT 1;
 PERFORM set_config('request.jwt.claim.role','service_role',true);PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
 UPDATE petatoe_p0913.linked_audit_baseline SET observed_at=clock_timestamp(),expires_at=clock_timestamp()+interval '15 minutes';
 sc:=public.daftra_p0929_refund_port(q.actor_id,q.id,6,'status',null);
 IF sc->>'active'<>'true' OR sc->'operation'<>'null'::jsonb THEN RAISE EXCEPTION 'TEST_STATUS';END IF;n:=n+1;
 i:=q.plan->'intent';
 payload:=jsonb_build_object('date',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date,'gross',to_char((i->>'gross')::numeric,'FM999999999999990.00'),'retained',to_char((i->>'gross')::numeric,'FM999999999999990.00'),'reason','isolated rehearsal only','plan',jsonb_build_object('client',i->>'clientId','discount',0,'gross',to_char((i->>'gross')::numeric,'FM999999999999990.00'),'invoiceDate',i->>'executionDate','journal',jsonb_build_object('id',q.invoice_journal::text),'lines',i->'lines','net',i->>'net','paid',q.plan->'paymentEvents','remoteInvoice',q.remote_invoice::text,'source',i->>'sourceId','store',i->>'storeId','vat',i->>'vat'));
 BEGIN PERFORM public.daftra_p0929_refund_port(q.actor_id,q.id,7,'status',null);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929_REVISION' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_refund_port('00000000-0000-4000-8000-000000000001',q.id,6,'status',null);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN insufficient_privilege THEN n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_refund_port(q.actor_id,q.id,6,'claim',payload||'{"gross":"0.01"}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929_CLAIM_INPUT' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_refund_port(q.actor_id,q.id,6,'claim',payload||'{"plan":{}}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929_FROZEN_PLAN_HOLD' THEN RAISE;END IF;n:=n+1;END;
 claim:=public.daftra_p0929_refund_port(q.actor_id,q.id,6,'claim',payload);
 IF claim->>'claimed'<>'true' OR claim->>'state'<>'sent_unknown' THEN RAISE EXCEPTION 'TEST_CLAIM';END IF;n:=n+1;
 st:=public.daftra_p0929_refund_port(q.actor_id,q.id,6,'status',null);
 IF st->'operation' IS DISTINCT FROM (claim-'claimed') THEN RAISE EXCEPTION 'TEST_READBACK';END IF;n:=n+1;
 BEGIN PERFORM public.daftra_p0929_refund_port(q.actor_id,q.id,6,'claim',payload);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929_CLAIM_HOLD' THEN RAISE;END IF;n:=n+1;END;
 CREATE TEMP TABLE receipt_fence_rehearsal(issue uuid) ON COMMIT DROP;
 CREATE TRIGGER receipt_fence_test BEFORE INSERT ON receipt_fence_rehearsal FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.block_receipt_after_return();
 BEGIN INSERT INTO receipt_fence_rehearsal VALUES(q.id);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929_REFUND_RECEIPT_FENCE' THEN RAISE;END IF;n:=n+1;END;
 INSERT INTO receipt_fence_rehearsal VALUES('00000000-0000-4000-8000-000000000001');n:=n+1;
 proof:=jsonb_build_object('id',claim->>'id','reference',claim->>'reference','remoteRefund','999999999999901','refundJournal','999999999999902');
 BEGIN PERFORM public.daftra_p0929_refund_port(q.actor_id,q.id,6,'finalize',proof||'{"reference":"wrong"}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929_PROOF_HOLD' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_refund_port(q.actor_id,q.id,6,'finalize',proof||jsonb_build_object('refundJournal',q.invoice_journal::text));RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929_PROOF_CONFLICT' THEN RAISE;END IF;n:=n+1;END;
 IF (public.daftra_p0929_refund_port(q.actor_id,q.id,6,'finalize',proof)->>'verified')<>'true' THEN RAISE EXCEPTION 'TEST_FINALIZE';END IF;n:=n+1;
 IF (public.daftra_p0929_refund_port(q.actor_id,q.id,6,'finalize',proof)->>'replay')<>'true' THEN RAISE EXCEPTION 'TEST_REPLAY';END IF;n:=n+1;
 IF NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE id=q.id AND status='complete') OR NOT EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND remote_invoice=q.remote_invoice) THEN RAISE EXCEPTION 'TEST_HISTORY';END IF;n:=n+1;
 IF n<>16 THEN RAISE EXCEPTION 'TEST_COUNT %',n;END IF;
END $test$;
SELECT 'P0929B_SQL_16_PASS' result;
ROLLBACK;