BEGIN;
DO $t$
DECLARE q record; o jsonb; plan jsonb; reserve_body jsonb; s jsonb; a jsonb; req jsonb; cid uuid; n int:=0;
BEGIN
 IF has_function_privilege('anon','public.daftra_p0929_correction_dispatch_port(uuid,uuid,bigint,text,jsonb)','execute')
 OR has_function_privilege('authenticated','public.daftra_p0929_correction_dispatch_port(uuid,uuid,bigint,text,jsonb)','execute')
 OR NOT has_function_privilege('service_role','public.daftra_p0929_correction_dispatch_port(uuid,uuid,bigint,text,jsonb)','execute')
 OR has_table_privilege('service_role','petatoe_p0913.correction_cycles','update')
 THEN RAISE EXCEPTION 'TEST_ACL'; END IF;n:=n+1;
 PERFORM set_config('request.jwt.claim.role','service_role',true);PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
 SELECT a.id,a.actor_id,f.remote_invoice,f.invoice_journal,l.plan INTO STRICT q
 FROM public.daftra_invoice_issue_requests a JOIN petatoe_p12.finalization_evidence f ON f.issue=a.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation WHERE a.status='complete' AND l.plan->>'schemaVersion'='1' ORDER BY a.created_at LIMIT 1;
 s:=public.daftra_p0929_correction_dispatch_port(q.actor_id,q.id,6,'status',null);
 IF s->>'state' IS DISTINCT FROM 'none' OR s->>'dispatchAllowed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'TEST_EMPTY';END IF;n:=n+1;
 BEGIN PERFORM public.daftra_p0929_correction_dispatch_port(q.actor_id,q.id,6,'claim','{}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929D_NO_CYCLE' THEN RAISE;END IF;n:=n+1;END;
 o:=petatoe_p0913.correction_origin(q.actor_id,q.id,6);
 plan:=jsonb_build_object('contract','FULL_RECEIPT_REVERSAL_V1','remoteInvoice',q.remote_invoice::text,'clientId',q.plan#>>'{intent,clientId}',
 'originalInvoiceJournal',q.invoice_journal::text,'gross',o->>'gross','reversedTotal',o->>'collected',
 'uncollected',to_char((o->>'gross')::numeric-(o->>'collected')::numeric,'FM999999999999990.00'),
 'payments',(SELECT coalesce(jsonb_agg(z||jsonb_build_object('clientAccount','101','treasuryAccount','102')),'[]'::jsonb) FROM jsonb_array_elements(o->'receipts') z));
 reserve_body:=jsonb_build_object('date',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date,'originSha256',o->>'originSha256','plan',plan,'reason','isolated dispatch rehearsal');
 UPDATE petatoe_p0913.linked_audit_baseline SET observed_at=clock_timestamp(),expires_at=clock_timestamp()+interval '15 minutes';
 a:=public.daftra_p0929_correction_port(q.actor_id,q.id,6,'reserve',reserve_body);cid:=(a->>'cycleId')::uuid;
 s:=public.daftra_p0929_correction_dispatch_port(q.actor_id,q.id,6,'status',null);
 IF s->>'state' IS DISTINCT FROM 'reserved' OR s->>'claimRecorded' IS DISTINCT FROM 'false' OR s#>>'{body,Invoice,subscription_id}' IS DISTINCT FROM q.remote_invoice::text
 OR s#>>'{body,Invoice,po_number}' IS DISTINCT FROM 'PETATOE-RET-'||cid::text
 OR s#>>'{body,Invoice,notes}' IS DISTINCT FROM 'PETATOE-RET-'||cid::text||' | isolated dispatch rehearsal'
 OR jsonb_array_length(s#>'{body,InvoiceItem}')<>jsonb_array_length(q.plan#>'{intent,lines}')
 OR jsonb_array_length(s#>'{body,Payment}')<>jsonb_array_length(o->'receipts')
 OR (SELECT sum((x->>'amount')::numeric) FROM jsonb_array_elements(s#>'{body,Payment}') x)<>(o->>'collected')::numeric
 OR s#>>'{body,Payment,0,transaction_id}' IS DISTINCT FROM 'PETATOE-REV-'||cid::text||'-'||(o#>>'{receipts,0,remotePayment}')
 OR s->>'bodySha256' IS DISTINCT FROM encode(sha256(convert_to((s->'body')::text,'UTF8')),'hex')
 THEN RAISE EXCEPTION 'TEST_BODY';END IF;n:=n+1;
 req:=jsonb_build_object('cycleId',cid,'originSha256',o->>'originSha256','body',s->'body');
 BEGIN PERFORM public.daftra_p0929_correction_dispatch_port(q.actor_id,q.id,6,'claim',jsonb_set(req,'{body,Payment,0,amount}','0.01'));RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929D_BODY_MISMATCH' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_correction_dispatch_port(q.actor_id,q.id,7,'claim',req);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_REVISION' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_correction_dispatch_port('00000000-0000-4000-8000-000000000001',q.id,6,'claim',req);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN insufficient_privilege THEN n:=n+1;END;
 a:=public.daftra_p0929_correction_dispatch_port(q.actor_id,q.id,6,'claim',req);
 IF a->>'state' IS DISTINCT FROM 'sent_unknown' OR a->>'claimed' IS DISTINCT FROM 'true' OR a->>'dispatchAllowed' IS DISTINCT FROM 'false'
 OR a->>'retryAllowed' IS DISTINCT FROM 'false' OR a->>'unlockAllowed' IS DISTINCT FROM 'false' OR a->'body' IS DISTINCT FROM s->'body' THEN RAISE EXCEPTION 'TEST_CLAIM';END IF;n:=n+1;
 s:=public.daftra_p0929_correction_dispatch_port(q.actor_id,q.id,6,'status',null);
 IF s->>'claimed' IS DISTINCT FROM 'false' OR s->>'claimRecorded' IS DISTINCT FROM 'true' OR s->>'state' IS DISTINCT FROM 'sent_unknown'
 OR s->'body' IS DISTINCT FROM a->'body' OR s->>'bodySha256' IS DISTINCT FROM a->>'bodySha256'
 OR s->'reversalPlan' IS DISTINCT FROM plan THEN RAISE EXCEPTION 'TEST_RECOVERY';END IF;n:=n+1;
 BEGIN PERFORM public.daftra_p0929_correction_dispatch_port(q.actor_id,q.id,6,'claim',req);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929D_ALREADY_CLAIMED' THEN RAISE;END IF;n:=n+1;END;
 BEGIN PERFORM public.daftra_p0929_correction_port(q.actor_id,q.id,6,'release',jsonb_build_object('cycleId',cid));RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0929C_RELEASE_HOLD' THEN RAISE;END IF;n:=n+1;END;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE id=cid AND (state<>'reserved' OR remote_refund IS NOT NULL OR financial_verified_at IS NOT NULL OR release_at IS NOT NULL))
 OR NOT EXISTS(SELECT 1 FROM public.sales_invoices i JOIN petatoe_p12.finalization_evidence f ON f.local_invoice=i.id WHERE f.issue=q.id AND i.status='صادرة')
 THEN RAISE EXCEPTION 'TEST_NO_FINANCIAL_WRITE';END IF;n:=n+1;
 IF n<>12 THEN RAISE EXCEPTION 'TEST_COUNT %',n;END IF;
END $t$;
SELECT 'P0929D1_DISPATCH_CLAIM_12_PASS' result;
ROLLBACK;
