
CREATE TABLE petatoe_p0913.later_collection_receipts (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 issue uuid NOT NULL REFERENCES petatoe_p0913.collection_finalization(issue),
 local_invoice uuid NOT NULL REFERENCES public.sales_invoices(id),
 actor uuid NOT NULL REFERENCES public.user_profiles(id),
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
CREATE UNIQUE INDEX p0928_later_one_unknown ON petatoe_p0913.later_collection_receipts(issue) WHERE state='sent_unknown';
ALTER TABLE petatoe_p0913.later_collection_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.later_collection_receipts FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.daftra_p0928_later_collection_port(p_actor uuid,p_issue uuid,p_revision bigint,p_action text,p_payload jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE s public.daftra_integration_settings%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; c petatoe_p0913.collection_finalization%ROWTYPE; l petatoe_p0913.later_collection_receipts%ROWTYPE; sc jsonb; rows jsonb; due numeric; n integer; can_send boolean; a numeric; meth text; ref text; dt date; tr bigint; rp bigint; pj bigint; result jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0928_LATER_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0928_LATER_REVISION'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0928_LATER_BUSY';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete' FOR UPDATE;
 SELECT * INTO STRICT f FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND approved_actor=p_actor AND executed_by='p0928_collection_v4';
 SELECT * INTO STRICT c FROM petatoe_p0913.collection_finalization WHERE issue=q.id;
 IF NOT EXISTS(SELECT 1 FROM public.sales_invoices i JOIN public.installation_request_collection co ON co.installation_request_id=i.installation_request_id AND co.invoice_number=i.invoice_number WHERE i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice AND co.amount_collected=c.collected) THEN RAISE EXCEPTION 'P0928_LATER_LOCAL_HOLD';END IF;
 sc:=public.daftra_p0913_execution_port(p_actor,q.id,'audit',p_revision);
 IF sc->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR sc#>>'{snapshot,ledgerState}' IS DISTINCT FROM 'complete' OR sc#>>'{snapshot,plan,intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR sc#>>'{snapshot,remoteId}' IS DISTINCT FROM f.remote_invoice::text OR sc#>>'{finalization,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text THEN RAISE EXCEPTION 'P0928_LATER_SCOPE'; END IF;
 SELECT c.outstanding-coalesce(sum(amount) FILTER(WHERE state='complete'),0),count(*)::int,coalesce(jsonb_agg(jsonb_build_object('id',id,'state',state,'amount',to_char(amount,'FM999999999999990.00'),'date',paid_date,'method',method,'treasuryId',treasury_id::text,'reference','PETATOE-PAY-'||id::text,'remotePayment',remote_payment::text,'paymentJournal',payment_journal::text) ORDER BY created_at,id),'[]'::jsonb) INTO due,n,rows FROM petatoe_p0913.later_collection_receipts WHERE issue=q.id;
 IF due<0 OR n>20 THEN RAISE EXCEPTION 'P0928_LATER_TOTAL';END IF;
 can_send:=petatoe_p0913.expanded_dispatch_active(p_revision) AND ((s.requested_mode='manual' AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode WHERE singleton AND enabled AND settings_revision=p_revision)) OR (s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled)));
 result:=jsonb_build_object('scope',sc,'receipts',rows,'outstanding',to_char(due,'FM999999999999990.00'),'canSend',can_send,'count',n);
 IF p_action='status' AND p_payload IS NULL THEN RETURN result;END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'P0928_LATER_INPUT';END IF;
 IF p_action='claim' THEN
  IF NOT can_send OR n>=20 OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE issue=q.id AND state='sent_unknown') THEN RAISE EXCEPTION 'P0928_LATER_DISPATCH_HOLD';END IF;
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['amount','date','expectedCount','expectedOutstanding','method','receiptReference'] OR coalesce(p_payload->>'amount','') !~ '^[0-9]{1,8}[.][0-9]{2}$' OR coalesce(p_payload->>'receiptReference','') !~ '^[a-z0-9/_-]{3,96}$' OR p_payload->>'expectedCount' IS DISTINCT FROM n::text OR p_payload->>'expectedOutstanding' IS DISTINCT FROM to_char(due,'FM999999999999990.00') THEN RAISE EXCEPTION 'P0928_LATER_INPUT';END IF;
  a:=(p_payload->>'amount')::numeric;dt:=(p_payload->>'date')::date;meth:=p_payload->>'method';ref:=p_payload->>'receiptReference';tr:=CASE WHEN meth='cash' THEN 1 WHEN meth IN ('bank','manual_payment_20') THEN 2 ELSE NULL END;
  IF a<=0 OR a>due OR a>10000000 OR dt IS NULL OR dt IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR dt<(sc#>>'{snapshot,plan,intent,invoiceDate}')::date OR tr IS NULL OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review WHERE remote_method=meth AND treasury_id=tr) THEN RAISE EXCEPTION 'P0928_LATER_PAYMENT_HOLD';END IF;
  IF EXISTS(SELECT 1 FROM public.installation_collection_events WHERE request_id=q.request_id AND (lower(btrim(new_reference))=ref OR lower(btrim(old_reference))=ref)) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND lower(btrim(collection_reference))=ref) THEN RAISE EXCEPTION 'P0928_LATER_REFERENCE_REUSED';END IF;
  INSERT INTO petatoe_p0913.later_collection_receipts(issue,local_invoice,actor,receipt_reference,amount,paid_date,method,treasury_id) VALUES(q.id,f.local_invoice,p_actor,ref,a,dt,meth,tr) RETURNING * INTO l;
  RETURN jsonb_build_object('claimed',true,'id',l.id,'state',l.state,'remoteInvoice',f.remote_invoice::text,'amount',to_char(a,'FM999999999999990.00'),'date',dt,'method',meth,'treasuryId',tr::text,'reference','PETATOE-PAY-'||l.id::text);
 ELSIF p_action='finalize' THEN
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['amount','date','id','method','paymentJournal','reference','remoteInvoice','remotePayment','treasuryId'] OR coalesce(p_payload->>'remotePayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_payload->>'paymentJournal','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0928_LATER_PROOF';END IF;
  SELECT * INTO STRICT l FROM petatoe_p0913.later_collection_receipts WHERE id=(p_payload->>'id')::uuid AND issue=q.id AND actor=p_actor FOR UPDATE;
  rp:=(p_payload->>'remotePayment')::bigint;pj:=(p_payload->>'paymentJournal')::bigint;
  IF p_payload->>'remoteInvoice' IS DISTINCT FROM f.remote_invoice::text OR p_payload->>'reference' IS DISTINCT FROM 'PETATOE-PAY-'||l.id::text OR p_payload->>'amount' IS DISTINCT FROM to_char(l.amount,'FM999999999999990.00') OR p_payload->>'date' IS DISTINCT FROM l.paid_date::text OR p_payload->>'method' IS DISTINCT FROM l.method OR p_payload->>'treasuryId' IS DISTINCT FROM l.treasury_id::text THEN RAISE EXCEPTION 'P0928_LATER_PROOF';END IF;
  IF l.state='complete' THEN IF l.remote_payment IS DISTINCT FROM rp OR l.payment_journal IS DISTINCT FROM pj THEN RAISE EXCEPTION 'P0928_LATER_CONFLICT';END IF; RETURN jsonb_build_object('complete',true,'replay',true,'outstanding',to_char(due,'FM999999999999990.00'));END IF;
  IF l.amount>due OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_payment=rp OR invoice_journal=pj OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE remote_payment=rp OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=pj) THEN RAISE EXCEPTION 'P0928_LATER_CONFLICT';END IF;
  UPDATE petatoe_p0913.later_collection_receipts SET state='complete',remote_payment=rp,payment_journal=pj,verified_at=clock_timestamp() WHERE id=l.id AND state='sent_unknown';
  RETURN jsonb_build_object('complete',true,'replay',false,'outstanding',to_char(due-l.amount,'FM999999999999990.00'));
 END IF;
 RAISE EXCEPTION 'P0928_LATER_ACTION';
END $fn$;
REVOKE ALL ON FUNCTION public.daftra_p0928_later_collection_port(uuid,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.daftra_p0928_later_collection_port(uuid,uuid,bigint,text,jsonb) TO service_role;
