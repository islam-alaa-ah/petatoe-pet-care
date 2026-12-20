
BEGIN;
CREATE TEMP TABLE user_profiles (id uuid,is_active boolean,role text) ON COMMIT DROP;
CREATE TEMP TABLE daftra_integration_settings (singleton boolean,revision bigint,requested_mode text) ON COMMIT DROP;
CREATE TEMP TABLE daftra_invoice_issue_requests (id uuid,actor_id uuid,status text,request_id uuid) ON COMMIT DROP;
CREATE TEMP TABLE finalization_evidence (issue uuid,approved_actor uuid,executed_by text,local_invoice uuid,remote_invoice bigint,remote_payment bigint,invoice_journal bigint,payment_journal bigint) ON COMMIT DROP;
CREATE TEMP TABLE collection_finalization (issue uuid,gross numeric,collected numeric,outstanding numeric,payment_count int) ON COMMIT DROP;
CREATE TEMP TABLE sales_invoices (id uuid,installation_request_id uuid,invoice_number text,status text,is_without_invoice boolean) ON COMMIT DROP;
CREATE TEMP TABLE installation_request_collection (installation_request_id uuid,invoice_number text,amount_collected numeric,collection_reference text) ON COMMIT DROP;
CREATE TEMP TABLE controlled_mode (singleton boolean,enabled boolean,settings_revision bigint) ON COMMIT DROP;
CREATE TEMP TABLE activation (singleton boolean,enabled boolean) ON COMMIT DROP;
CREATE TEMP TABLE payment_route_review (local_method text,remote_method text,treasury_id bigint) ON COMMIT DROP;
CREATE TEMP TABLE collection_payment_evidence (remote_payment bigint,payment_journal bigint) ON COMMIT DROP;
CREATE TEMP TABLE inventory_finalization_evidence (stock_journal bigint) ON COMMIT DROP;
CREATE TEMP TABLE warehouse_actions (stock_journal bigint) ON COMMIT DROP;
CREATE TEMP TABLE installation_collection_events (request_id uuid,new_reference text,old_reference text) ON COMMIT DROP;
CREATE TEMP TABLE test_config (role text,enabled boolean) ON COMMIT DROP;
INSERT INTO test_config VALUES ('service_role',true);
CREATE FUNCTION pg_temp.test_role() RETURNS text LANGUAGE sql AS $$ SELECT role FROM pg_temp.test_config $$;
CREATE FUNCTION pg_temp.test_active(bigint) RETURNS boolean LANGUAGE sql AS $$ SELECT enabled FROM pg_temp.test_config $$;
CREATE FUNCTION pg_temp.test_scope(uuid,uuid,text,bigint) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('reason','AUDIT_SCOPE_READY','revision',$4,'snapshot',jsonb_build_object('ledgerState','complete','remoteId','401','plan',jsonb_build_object('intent',jsonb_build_object('roundingContract','EXPANDED_COLLECTION_V4','invoiceDate','2026-12-01'))),'finalization',jsonb_build_object('remoteInvoice','401')) $$;

CREATE TEMP TABLE later_collection_receipts (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 issue uuid NOT NULL,
 local_invoice uuid NOT NULL,
 actor uuid NOT NULL,
 receipt_reference text NOT NULL CHECK(receipt_reference ~ '^[a-z0-9/_-]{3,96}$'),
 amount numeric NOT NULL CHECK(amount>0 AND amount<=10000000 AND amount=round(amount,2)),
 paid_date date NOT NULL,
 method text NOT NULL,
 treasury_id bigint NOT NULL,
 state text NOT NULL DEFAULT 'sent_unknown' CHECK(state IN ('sent_unknown','complete')),
 remote_payment bigint UNIQUE CHECK(remote_payment>0),
 payment_journal bigint UNIQUE CHECK(payment_journal>0),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 verified_at timestamptz,
 UNIQUE(method,receipt_reference),
 CHECK((method='cash' AND treasury_id=1) OR (method IN ('bank','manual_payment_20') AND treasury_id=2)),
 CHECK((state='complete' AND remote_payment IS NOT NULL AND payment_journal IS NOT NULL AND verified_at IS NOT NULL) OR (state='sent_unknown' AND remote_payment IS NULL AND payment_journal IS NULL AND verified_at IS NULL))
);
CREATE UNIQUE INDEX p0928_later_one_unknown ON pg_temp.later_collection_receipts(issue) WHERE state='sent_unknown';



CREATE FUNCTION pg_temp.daftra_p0928_later_collection_port(p_actor uuid,p_issue uuid,p_revision bigint,p_action text,p_payload jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE s pg_temp.daftra_integration_settings%ROWTYPE; q pg_temp.daftra_invoice_issue_requests%ROWTYPE; f pg_temp.finalization_evidence%ROWTYPE; c pg_temp.collection_finalization%ROWTYPE; l pg_temp.later_collection_receipts%ROWTYPE; sc jsonb; rows jsonb; due numeric; n integer; can_send boolean; a numeric; meth text; ref text; dt date; tr bigint; rp bigint; pj bigint; result jsonb;
BEGIN
 IF pg_temp.test_role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM pg_temp.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0928_LATER_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM pg_temp.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0928_LATER_REVISION'; END IF;
 SELECT * INTO STRICT q FROM pg_temp.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0928_LATER_BUSY';END IF;
 SELECT * INTO STRICT q FROM pg_temp.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete' FOR UPDATE;
 SELECT * INTO STRICT f FROM pg_temp.finalization_evidence WHERE issue=q.id AND approved_actor=p_actor AND executed_by='p0928_collection_v4';
 SELECT * INTO STRICT c FROM pg_temp.collection_finalization WHERE issue=q.id;
 IF NOT EXISTS(SELECT 1 FROM pg_temp.sales_invoices i JOIN pg_temp.installation_request_collection co ON co.installation_request_id=i.installation_request_id AND co.invoice_number=i.invoice_number WHERE i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice AND co.amount_collected=c.collected) THEN RAISE EXCEPTION 'P0928_LATER_LOCAL_HOLD';END IF;
 sc:=pg_temp.test_scope(p_actor,q.id,'audit',p_revision);
 IF sc->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR sc#>>'{snapshot,ledgerState}' IS DISTINCT FROM 'complete' OR sc#>>'{snapshot,plan,intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR sc#>>'{snapshot,remoteId}' IS DISTINCT FROM f.remote_invoice::text OR sc#>>'{finalization,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text THEN RAISE EXCEPTION 'P0928_LATER_SCOPE'; END IF;
 SELECT c.outstanding-coalesce(sum(amount) FILTER(WHERE state='complete'),0),count(*)::int,coalesce(jsonb_agg(jsonb_build_object('id',id,'state',state,'amount',to_char(amount,'FM999999999999990.00'),'date',paid_date,'method',method,'treasuryId',treasury_id::text,'reference','PETATOE-PAY-'||id::text,'remotePayment',remote_payment::text,'paymentJournal',payment_journal::text) ORDER BY created_at,id),'[]'::jsonb) INTO due,n,rows FROM pg_temp.later_collection_receipts WHERE issue=q.id;
 IF due<0 OR n>20 THEN RAISE EXCEPTION 'P0928_LATER_TOTAL';END IF;
 can_send:=pg_temp.test_active(p_revision) AND ((s.requested_mode='manual' AND EXISTS(SELECT 1 FROM pg_temp.controlled_mode WHERE singleton AND enabled AND settings_revision=p_revision)) OR (s.requested_mode='live' AND EXISTS(SELECT 1 FROM pg_temp.activation WHERE singleton AND enabled)));
 result:=jsonb_build_object('scope',sc,'receipts',rows,'outstanding',to_char(due,'FM999999999999990.00'),'canSend',can_send,'count',n);
 IF p_action='status' AND p_payload IS NULL THEN RETURN result;END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'P0928_LATER_INPUT';END IF;
 IF p_action='claim' THEN
  IF NOT can_send OR n>=20 OR EXISTS(SELECT 1 FROM pg_temp.later_collection_receipts WHERE issue=q.id AND state='sent_unknown') THEN RAISE EXCEPTION 'P0928_LATER_DISPATCH_HOLD';END IF;
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['amount','date','expectedCount','expectedOutstanding','method','receiptReference'] OR coalesce(p_payload->>'amount','') !~ '^[0-9]{1,8}[.][0-9]{2}$' OR coalesce(p_payload->>'receiptReference','') !~ '^[a-z0-9/_-]{3,96}$' OR p_payload->>'expectedCount' IS DISTINCT FROM n::text OR p_payload->>'expectedOutstanding' IS DISTINCT FROM to_char(due,'FM999999999999990.00') THEN RAISE EXCEPTION 'P0928_LATER_INPUT';END IF;
  a:=(p_payload->>'amount')::numeric;dt:=(p_payload->>'date')::date;meth:=p_payload->>'method';ref:=p_payload->>'receiptReference';tr:=CASE WHEN meth='cash' THEN 1 WHEN meth IN ('bank','manual_payment_20') THEN 2 ELSE NULL END;
  IF a<=0 OR a>due OR a>10000000 OR dt IS NULL OR dt IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR dt<(sc#>>'{snapshot,plan,intent,invoiceDate}')::date OR tr IS NULL OR (meth IN ('cash','bank') AND EXISTS(SELECT 1 FROM pg_temp.payment_route_review WHERE (local_method=CASE WHEN meth='cash' THEN 'نقدي' ELSE 'تحويل بنكي' END AND (remote_method IS DISTINCT FROM meth OR treasury_id IS DISTINCT FROM tr)) OR (remote_method=meth AND treasury_id IS DISTINCT FROM tr))) OR (meth='manual_payment_20' AND (NOT EXISTS(SELECT 1 FROM pg_temp.payment_route_review WHERE local_method='بطاقة' AND remote_method=meth AND treasury_id=tr) OR EXISTS(SELECT 1 FROM pg_temp.payment_route_review WHERE local_method IN ('بطاقة','بطاقة / شبكة') AND (remote_method IS DISTINCT FROM meth OR treasury_id IS DISTINCT FROM tr)))) THEN RAISE EXCEPTION 'P0928_LATER_PAYMENT_HOLD';END IF;
  IF EXISTS(SELECT 1 FROM pg_temp.installation_collection_events WHERE request_id=q.request_id AND (lower(btrim(new_reference))=ref OR lower(btrim(old_reference))=ref)) OR EXISTS(SELECT 1 FROM pg_temp.installation_request_collection WHERE installation_request_id=q.request_id AND lower(btrim(collection_reference))=ref) THEN RAISE EXCEPTION 'P0928_LATER_REFERENCE_REUSED';END IF;
  INSERT INTO pg_temp.later_collection_receipts(issue,local_invoice,actor,receipt_reference,amount,paid_date,method,treasury_id) VALUES(q.id,f.local_invoice,p_actor,ref,a,dt,meth,tr) RETURNING * INTO l;
  RETURN jsonb_build_object('claimed',true,'id',l.id,'state',l.state,'remoteInvoice',f.remote_invoice::text,'amount',to_char(a,'FM999999999999990.00'),'date',dt,'method',meth,'treasuryId',tr::text,'reference','PETATOE-PAY-'||l.id::text);
 ELSIF p_action='finalize' THEN
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['amount','date','id','method','paymentJournal','reference','remoteInvoice','remotePayment','treasuryId'] OR coalesce(p_payload->>'remotePayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_payload->>'paymentJournal','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0928_LATER_PROOF';END IF;
  SELECT * INTO STRICT l FROM pg_temp.later_collection_receipts WHERE id=(p_payload->>'id')::uuid AND issue=q.id AND actor=p_actor FOR UPDATE;
  rp:=(p_payload->>'remotePayment')::bigint;pj:=(p_payload->>'paymentJournal')::bigint;
  IF p_payload->>'remoteInvoice' IS DISTINCT FROM f.remote_invoice::text OR p_payload->>'reference' IS DISTINCT FROM 'PETATOE-PAY-'||l.id::text OR p_payload->>'amount' IS DISTINCT FROM to_char(l.amount,'FM999999999999990.00') OR p_payload->>'date' IS DISTINCT FROM l.paid_date::text OR p_payload->>'method' IS DISTINCT FROM l.method OR p_payload->>'treasuryId' IS DISTINCT FROM l.treasury_id::text THEN RAISE EXCEPTION 'P0928_LATER_PROOF';END IF;
  IF l.state='complete' THEN IF l.remote_payment IS DISTINCT FROM rp OR l.payment_journal IS DISTINCT FROM pj THEN RAISE EXCEPTION 'P0928_LATER_CONFLICT';END IF; RETURN jsonb_build_object('complete',true,'replay',true,'outstanding',to_char(due,'FM999999999999990.00'));END IF;
  IF l.amount>due OR EXISTS(SELECT 1 FROM pg_temp.finalization_evidence WHERE remote_payment=rp OR invoice_journal=pj OR payment_journal=pj) OR EXISTS(SELECT 1 FROM pg_temp.collection_payment_evidence WHERE remote_payment=rp OR payment_journal=pj) OR EXISTS(SELECT 1 FROM pg_temp.inventory_finalization_evidence WHERE stock_journal=pj) OR EXISTS(SELECT 1 FROM pg_temp.warehouse_actions WHERE stock_journal=pj) THEN RAISE EXCEPTION 'P0928_LATER_CONFLICT';END IF;
  UPDATE pg_temp.later_collection_receipts SET state='complete',remote_payment=rp,payment_journal=pj,verified_at=clock_timestamp() WHERE id=l.id AND state='sent_unknown';
  RETURN jsonb_build_object('complete',true,'replay',false,'outstanding',to_char(due-l.amount,'FM999999999999990.00'));
 END IF;
 RAISE EXCEPTION 'P0928_LATER_ACTION';
END $fn$;

INSERT INTO pg_temp.user_profiles VALUES ('11111111-1111-4111-8111-111111111111',true,'super_admin');
INSERT INTO pg_temp.daftra_integration_settings VALUES(true,6,'manual');
INSERT INTO pg_temp.daftra_invoice_issue_requests VALUES('22222222-2222-4222-8222-222222222222','11111111-1111-4111-8111-111111111111','complete','33333333-3333-4333-8333-333333333333');
INSERT INTO pg_temp.finalization_evidence VALUES('22222222-2222-4222-8222-222222222222','11111111-1111-4111-8111-111111111111','p0928_collection_v4','44444444-4444-4444-8444-444444444444',401,NULL,501,NULL);
INSERT INTO pg_temp.collection_finalization VALUES('22222222-2222-4222-8222-222222222222',287.50,50,237.50,1);
INSERT INTO pg_temp.sales_invoices VALUES('44444444-4444-4444-8444-444444444444','33333333-3333-4333-8333-333333333333','TEST-1','صادرة',false);
INSERT INTO pg_temp.installation_request_collection VALUES('33333333-3333-4333-8333-333333333333','TEST-1',50,'old-ref');
INSERT INTO pg_temp.controlled_mode VALUES(true,true,6);
INSERT INTO pg_temp.activation VALUES(true,false);
INSERT INTO pg_temp.payment_route_review VALUES('بطاقة','manual_payment_20',2);
INSERT INTO pg_temp.installation_collection_events VALUES('33333333-3333-4333-8333-333333333333','old-ref',NULL);
DO $t$
DECLARE a uuid:='11111111-1111-4111-8111-111111111111';i uuid:='22222222-2222-4222-8222-222222222222';x jsonb;cl jsonb;proof jsonb;input jsonb;cnt int:=0;
BEGIN
 input:=jsonb_build_object('amount','80.00','date',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date,'expectedCount',0,'expectedOutstanding','237.50','method','bank','receiptReference','new-ref');
 x:=pg_temp.daftra_p0928_later_collection_port(a,i,6,'status',NULL);
 IF x->>'outstanding'<>'237.50' OR x->>'canSend'<>'true' OR x->>'count'<>'0' THEN RAISE EXCEPTION 'TEST_STATUS';END IF;cnt:=cnt+1;
 UPDATE pg_temp.test_config SET role='authenticated';
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'status',NULL);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN insufficient_privilege THEN cnt:=cnt+1;END;
 UPDATE pg_temp.test_config SET role='service_role',enabled=false;
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0928_LATER_DISPATCH_HOLD' THEN RAISE;END IF;cnt:=cnt+1;END;
 UPDATE pg_temp.test_config SET enabled=true;
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input||'{"amount":"300.00"}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0928_LATER_PAYMENT_HOLD' THEN RAISE;END IF;cnt:=cnt+1;END;
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input||'{"receiptReference":"old-ref"}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0928_LATER_REFERENCE_REUSED' THEN RAISE;END IF;cnt:=cnt+1;END;
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input||'{"expectedOutstanding":"1.00"}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0928_LATER_INPUT' THEN RAISE;END IF;cnt:=cnt+1;END;

 -- Same route inventory as production: only card has an explicit review row.
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input||'{"method":"cash","receiptReference":"cash-ref"}'); RAISE EXCEPTION 'TEST_CASH_PASS_ROLLBACK'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'TEST_CASH_PASS_ROLLBACK' THEN RAISE;END IF;cnt:=cnt+1; END;
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input||'{"method":"manual_payment_20","receiptReference":"card-ref"}'); RAISE EXCEPTION 'TEST_CARD_PASS_ROLLBACK'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'TEST_CARD_PASS_ROLLBACK' THEN RAISE;END IF;cnt:=cnt+1; END;
 INSERT INTO pg_temp.payment_route_review VALUES('تحويل بنكي','bank',1);
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0928_LATER_PAYMENT_HOLD' THEN RAISE;END IF;cnt:=cnt+1;END;
 DELETE FROM pg_temp.payment_route_review WHERE local_method='تحويل بنكي';
 INSERT INTO pg_temp.payment_route_review VALUES('بطاقة / شبكة','bank',2);
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input||'{"method":"manual_payment_20","receiptReference":"card-ref"}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0928_LATER_PAYMENT_HOLD' THEN RAISE;END IF;cnt:=cnt+1;END;
 DELETE FROM pg_temp.payment_route_review WHERE local_method='بطاقة / شبكة';
 cl:=pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input);
 IF cl->>'state'<>'sent_unknown' OR cl->>'claimed'<>'true' OR cl->>'remoteInvoice'<>'401' THEN RAISE EXCEPTION 'TEST_CLAIM';END IF;cnt:=cnt+1;
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input);RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0928_LATER_DISPATCH_HOLD' THEN RAISE;END IF;cnt:=cnt+1;END;
 proof:=(cl-ARRAY['claimed','state'])||jsonb_build_object('remotePayment','403','paymentJournal','503');
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'finalize',proof||'{"amount":"81.00"}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0928_LATER_PROOF' THEN RAISE;END IF;cnt:=cnt+1;END;
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'finalize',proof||'{"paymentJournal":"501"}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0928_LATER_CONFLICT' THEN RAISE;END IF;cnt:=cnt+1;END;
 UPDATE pg_temp.test_config SET enabled=false;
 x:=pg_temp.daftra_p0928_later_collection_port(a,i,6,'finalize',proof);
 IF x->>'complete'<>'true' OR x->>'outstanding'<>'157.50' OR x->>'replay'<>'false' THEN RAISE EXCEPTION 'TEST_FINALIZE';END IF;cnt:=cnt+1;
 x:=pg_temp.daftra_p0928_later_collection_port(a,i,6,'finalize',proof);
 IF x->>'replay'<>'true' OR x->>'outstanding'<>'157.50' THEN RAISE EXCEPTION 'TEST_REPLAY';END IF;cnt:=cnt+1;
 IF (SELECT amount_collected FROM pg_temp.installation_request_collection)<>50 OR (SELECT count(*) FROM pg_temp.later_collection_receipts WHERE state='complete')<>1 THEN RAISE EXCEPTION 'TEST_ORIGINAL_UNCHANGED';END IF;cnt:=cnt+1;
 UPDATE pg_temp.test_config SET enabled=true;
 BEGIN PERFORM pg_temp.daftra_p0928_later_collection_port(a,i,6,'claim',input||'{"expectedOutstanding":"157.50","expectedCount":1}');RAISE EXCEPTION 'TEST_EXPECT';EXCEPTION WHEN unique_violation THEN cnt:=cnt+1;END;
 IF cnt<>18 THEN RAISE EXCEPTION 'TEST_COUNT %',cnt;END IF;
END $t$;
SELECT 'P0928D1_SQL_18_PASS' AS result;
ROLLBACK;
