BEGIN;
DO $test$ DECLARE u uuid; v jsonb; BEGIN
 IF has_function_privilege('anon','public.daftra_p0927_claim_transfer(uuid,uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('authenticated','public.daftra_p0927_claim_transfer(uuid,uuid,uuid,jsonb)','EXECUTE') OR NOT has_function_privilege('service_role','public.daftra_p0927_claim_transfer(uuid,uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'ACL';END IF;
 IF has_table_privilege('authenticated','petatoe_p0913.warehouse_transfer_claims','SELECT') OR has_table_privilege('service_role','petatoe_p0913.warehouse_transfer_claims','INSERT') OR NOT(SELECT relrowsecurity FROM pg_class WHERE oid='petatoe_p0913.warehouse_transfer_claims'::regclass) THEN RAISE EXCEPTION 'RLS';END IF;
 BEGIN PERFORM public.daftra_p0927_claim_transfer('00000000-0000-4000-8000-000000000027','00000000-0000-4000-8000-000000000028','00000000-0000-4000-8000-000000000029','{}');RAISE EXCEPTION 'AUTH';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 SELECT id INTO STRICT u FROM public.user_profiles WHERE is_active AND role='super_admin' ORDER BY id LIMIT 1;
 v:=public.daftra_p0927_claim_transfer(u,'00000000-0000-4000-8000-000000000028','00000000-0000-4000-8000-000000000029','{}');IF v->'consumed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'UNKNOWN_SCOPE';END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims) THEN RAISE EXCEPTION 'UNEXPECTED_CLAIM';END IF;
END $test$;
-- Positive and replay cases use temporary, isolated fixtures, not CRM or Daftra documents.
CREATE TEMP TABLE p0927_claim_test_users(id uuid PRIMARY KEY,is_active boolean,role text);
CREATE TEMP TABLE p0927_claim_test_pending(issue uuid PRIMARY KEY,operation uuid,remote_invoice bigint,store_id bigint);
CREATE TEMP TABLE p0927_claim_test_fin(issue uuid,operation uuid,remote_invoice bigint,electronic_status text,local_invoice uuid);
CREATE TEMP TABLE p0927_claim_test_issues(id uuid,status text,request_id uuid);
CREATE TEMP TABLE p0927_claim_test_invoices(id uuid,installation_request_id uuid,status text,is_without_invoice boolean);
CREATE TEMP TABLE p0927_claim_test_ledger(id uuid,state text,remote_id bigint,plan jsonb);
CREATE TEMP TABLE p0927_claim_test_actions(id uuid PRIMARY KEY,issue uuid,kind text,state text,plan jsonb,approved_by uuid,approved_at timestamptz);
CREATE TEMP TABLE p0927_claim_test_final(issue uuid);
CREATE TEMP TABLE p0927_claim_test_claims(action_id uuid PRIMARY KEY,issue uuid,reference text UNIQUE,plan jsonb,actor uuid);
DO $copy$ DECLARE d text; BEGIN
 d:=pg_get_functiondef('public.daftra_p0927_claim_transfer(uuid,uuid,uuid,jsonb)'::regprocedure);
 d:=replace(d,'public.daftra_p0927_claim_transfer','pg_temp.p0927_test_claim');
 d:=replace(d,'public.user_profiles','pg_temp.p0927_claim_test_users');
 d:=replace(d,'petatoe_p0913.inventory_dispatch_pending','pg_temp.p0927_claim_test_pending');
 d:=replace(d,'petatoe_p0913.warehouse_actions','pg_temp.p0927_claim_test_actions');
 d:=replace(d,'petatoe_p0913.inventory_finalization_evidence','pg_temp.p0927_claim_test_final');
 d:=replace(d,'petatoe_p12.finalization_evidence','pg_temp.p0927_claim_test_fin');
 d:=replace(d,'public.daftra_invoice_issue_requests','pg_temp.p0927_claim_test_issues');
 d:=replace(d,'public.sales_invoices','pg_temp.p0927_claim_test_invoices');
 d:=replace(d,'public.daftra_p0906_operation_ledger','pg_temp.p0927_claim_test_ledger');
 d:=replace(d,'petatoe_p0913.warehouse_transfer_claims','pg_temp.p0927_claim_test_claims');
 EXECUTE d;
END $copy$;
DO $positive$ DECLARE
 u uuid:='00000000-0000-4000-8000-000000000027';
 i1 uuid:='00000000-0000-4000-8000-000000000028';i2 uuid:='00000000-0000-4000-8000-000000000029';
 a1 uuid:='00000000-0000-4000-8000-000000000030';a2 uuid:='00000000-0000-4000-8000-000000000031';
 p jsonb:='{"sourceStore":"1","destinationStore":"2","requisitionId":"501","lines":[{"productId":"900001","quantity":1}]}';v jsonb;
BEGIN
 INSERT INTO pg_temp.p0927_claim_test_users VALUES(u,true,'super_admin');
 INSERT INTO pg_temp.p0927_claim_test_pending VALUES(i1,a1,401,2),(i2,a2,402,2);
 INSERT INTO pg_temp.p0927_claim_test_fin VALUES(i1,a1,401,'Valid',i1),(i2,a2,402,'Valid',i2);
 INSERT INTO pg_temp.p0927_claim_test_issues VALUES(i1,'complete',i1),(i2,'complete',i2);
 INSERT INTO pg_temp.p0927_claim_test_invoices VALUES(i1,i1,'صادرة',false),(i2,i2,'صادرة',false);
 INSERT INTO pg_temp.p0927_claim_test_ledger VALUES(a1,'complete',401,jsonb_build_object('issueRequestId',i1,'intent',jsonb_build_object('storeId','2'))),(a2,'complete',402,jsonb_build_object('issueRequestId',i2,'intent',jsonb_build_object('storeId','2')));
 INSERT INTO pg_temp.p0927_claim_test_actions VALUES(a1,i1,'transfer','requested',p,NULL,NULL),(a2,i2,'transfer','approved',p,u,clock_timestamp());
 v:=pg_temp.p0927_test_claim(u,i1,a1,p);IF v->'consumed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'UNAPPROVED';END IF;
 UPDATE pg_temp.p0927_claim_test_actions SET state='approved',approved_by=u,approved_at=clock_timestamp() WHERE id=a1;
 UPDATE pg_temp.p0927_claim_test_invoices SET status='cancelled' WHERE id=i1;
 v:=pg_temp.p0927_test_claim(u,i1,a1,p);IF v->'consumed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'CANCELLED_INVOICE';END IF;
 UPDATE pg_temp.p0927_claim_test_invoices SET status='صادرة' WHERE id=i1;
 v:=pg_temp.p0927_test_claim(u,i1,a1,p||'{"sourceStore":"3"}');IF v->'consumed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'CHANGED_PLAN';END IF;
 v:=pg_temp.p0927_test_claim(u,i1,a1,p);IF v->'consumed' IS DISTINCT FROM 'true'::jsonb OR v->>'reference'<>'PETATOE-TRANSFER-'||a1::text THEN RAISE EXCEPTION 'CLAIM_FAILED';END IF;
 v:=pg_temp.p0927_test_claim(u,i1,a1,p);IF v->'consumed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'REPLAY';END IF;
 v:=pg_temp.p0927_test_claim(u,i2,a2,p);IF v->'consumed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'OVERLAP';END IF;
 UPDATE pg_temp.p0927_claim_test_actions SET state='verified' WHERE id=a1;
 v:=pg_temp.p0927_test_claim(u,i2,a2,p);IF v->'consumed' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'AFTER_VERIFIED';END IF;
 IF (SELECT count(*) FROM pg_temp.p0927_claim_test_claims)<>2 THEN RAISE EXCEPTION 'COUNT';END IF;
END $positive$;
SELECT 'P0927C2C_SQL_13_PASS' AS result;

ROLLBACK;
