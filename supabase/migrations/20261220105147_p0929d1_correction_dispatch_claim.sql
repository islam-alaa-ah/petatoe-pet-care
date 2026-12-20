-- P09.29D1: immutable correction dispatch intent and single-use claim.
-- No HTTP request, new financial document, or UI activation in this migration.
ALTER TABLE petatoe_p0913.correction_cycles
 ADD COLUMN dispatch_body jsonb,
 ADD COLUMN dispatch_sha256 text,
 ADD COLUMN dispatch_claimed_at timestamptz,
 ADD CONSTRAINT p0929d_dispatch_integrity CHECK (
 (dispatch_body IS NULL AND dispatch_sha256 IS NULL AND dispatch_claimed_at IS NULL)
 OR (dispatch_body IS NOT NULL AND dispatch_sha256 IS NOT NULL AND dispatch_claimed_at IS NOT NULL
     AND jsonb_typeof(dispatch_body)='object' AND octet_length(dispatch_body::text)<=65536
     AND dispatch_sha256=encode(sha256(convert_to(dispatch_body::text,'UTF8')),'hex')));

CREATE FUNCTION petatoe_p0913.correction_dispatch_body(c petatoe_p0913.correction_cycles)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path='' AS $f$
DECLARE i jsonb:=c.origin#>'{ledger,plan,intent}'; lines jsonb; payments jsonb; h jsonb; ref text:='PETATOE-RET-'||c.id::text; disc numeric;
BEGIN
 IF c.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(c.origin::text,'UTF8')),'hex')
 OR c.reversal_plan->>'contract' IS DISTINCT FROM 'FULL_RECEIPT_REVERSAL_V1'
 OR c.reversal_plan->>'remoteInvoice' IS DISTINCT FROM c.original_remote::text
 OR c.reversal_plan->>'clientId' IS DISTINCT FROM i->>'clientId'
 OR c.reversal_plan->>'originalInvoiceJournal' IS DISTINCT FROM c.original_journal::text
 OR (c.reversal_plan->>'gross')::numeric IS DISTINCT FROM c.gross
 OR (c.reversal_plan->>'reversedTotal')::numeric IS DISTINCT FROM c.collected
 OR (c.reversal_plan->>'uncollected')::numeric IS DISTINCT FROM c.gross-c.collected
 OR coalesce(i->>'clientId','') !~ '^[1-9][0-9]{0,14}$'
 OR coalesce(i->>'storeId','') NOT IN ('2','3') OR coalesce(i->>'sourceId','') NOT IN ('1','2')
 OR (i->>'gross')::numeric IS DISTINCT FROM c.gross
 OR jsonb_typeof(i->'lines') IS DISTINCT FROM 'array'
 OR jsonb_array_length(i->'lines') NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'P0929D_BODY_SCOPE'; END IF;
 disc:=coalesce((i->>'headerDiscount')::numeric,0);
 IF disc<0 OR disc>=c.gross OR disc<>round(disc,2) THEN RAISE EXCEPTION 'P0929D_DISCOUNT'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(i->'lines') x
 WHERE coalesce(x->>'productId','') !~ '^[1-9][0-9]{0,14}$'
 OR coalesce(x->>'quantity','') !~ '^[1-9][0-9]{0,5}$'
 OR coalesce(x->>'grossUnit','') !~ '^[0-9]{1,12}([.][0-9]{1,4})?$'
 OR (x->>'grossUnit')::numeric<=0 OR x->>'taxId' IS DISTINCT FROM '1'
 OR (x->'stock' IS DISTINCT FROM 'false'::jsonb AND NOT
 (c.origin#>>'{ledger,plan,schemaVersion}'='1' AND x->>'productId'='247' AND x->>'quantity'='1' AND NOT(x?'stock'))))
 OR (SELECT count(DISTINCT x->>'productId') FROM jsonb_array_elements(i->'lines') x)<>jsonb_array_length(i->'lines') THEN
 RAISE EXCEPTION 'P0929D_LINE_SCOPE'; END IF;
 SELECT jsonb_agg(jsonb_build_object('product_id',(x->>'productId')::bigint,'quantity',(x->>'quantity')::int,
 'unit_price',(x->>'grossUnit')::numeric,'tax1',1,'tax2',null,'store_id',(i->>'storeId')::int)
 ORDER BY (x->>'productId')::bigint) INTO lines FROM jsonb_array_elements(i->'lines') x;
 IF jsonb_typeof(c.reversal_plan->'payments') IS DISTINCT FROM 'array'
 OR jsonb_array_length(c.reversal_plan->'payments')<>c.receipt_count
 OR (SELECT count(*) FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id)<>c.receipt_count
 OR (SELECT coalesce(sum(r.amount),0) FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id)<>c.collected
 OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id AND
 (r.original_date>c.issue_date OR (SELECT count(*) FROM jsonb_array_elements(c.reversal_plan->'payments') z
 WHERE z->>'remotePayment'=r.original_payment::text AND z->>'paymentJournal'=r.original_journal::text
 AND (z->>'amount')::numeric=r.amount AND z->>'method'=r.method AND z->>'treasuryId'=r.treasury_id::text
 AND z->>'date'=r.original_date::text AND z->>'reference'=r.original_reference)<>1))
 THEN RAISE EXCEPTION 'P0929D_RECEIPT_SCOPE'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('amount',r.amount,'payment_method',r.method,'treasury_id',r.treasury_id,
 'date',c.issue_date,'transaction_id','PETATOE-REV-'||c.id::text||'-'||r.original_payment::text)
 ORDER BY r.original_payment),'[]'::jsonb) INTO payments FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id;
 h:=jsonb_build_object('subscription_id',c.original_remote,'client_id',(i->>'clientId')::bigint,
 'store_id',(i->>'storeId')::int,'branch_id',1,'order_source_id',(i->>'sourceId')::int,
 'currency_code','SAR','date',c.issue_date,'issue_date',c.issue_date,'po_number',ref,
 'notes',ref||' | '||c.reason,'draft',false,'is_offline',true);
 IF disc>0 THEN h:=h||jsonb_build_object('discount_amount',disc); END IF;
 RETURN jsonb_build_object('Invoice',h,'InvoiceItem',lines)||
 CASE WHEN c.receipt_count>0 THEN jsonb_build_object('Payment',payments) ELSE '{}'::jsonb END;
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.correction_dispatch_body(petatoe_p0913.correction_cycles) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.daftra_p0929_correction_dispatch_port(p_actor uuid,p_issue uuid,p_revision bigint,p_action text,p_payload jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE st jsonb; c petatoe_p0913.correction_cycles%ROWTYPE; body jsonb; sha text; o jsonb;
BEGIN
 -- Existing port supplies the same actor/revision/request-lock policy as C.
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'P0929D_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('status','claim') OR (p_action='status' AND p_payload IS NOT NULL)
 THEN RAISE EXCEPTION 'P0929D_INPUT'; END IF;
 st:=public.daftra_p0929_correction_port(p_actor,p_issue,p_revision,'status',null);
 IF st->>'state'='none' THEN
  IF p_action='claim' THEN RAISE EXCEPTION 'P0929D_NO_CYCLE'; END IF;
  RETURN jsonb_build_object('state','none','claimed',false,'dispatchAllowed',false,'retryAllowed',false,'unlockAllowed',false);
 END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE original_issue=p_issue FOR UPDATE;
 body:=petatoe_p0913.correction_dispatch_body(c);
 sha:=encode(sha256(convert_to(body::text,'UTF8')),'hex');
 IF c.dispatch_claimed_at IS NOT NULL AND
 (c.dispatch_body IS DISTINCT FROM body OR c.dispatch_sha256 IS DISTINCT FROM sha)
 THEN RAISE EXCEPTION 'P0929D_DISPATCH_INTEGRITY'; END IF;
 IF p_action='claim' THEN
  IF c.dispatch_claimed_at IS NOT NULL THEN RAISE EXCEPTION 'P0929D_ALREADY_CLAIMED'; END IF;
  IF c.state<>'reserved' OR c.issue_date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
   OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.controlled_mode_active(p_revision)
   OR NOT petatoe_p0913.controlled_coverage_fresh()
   OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue')
   OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp())
  THEN RAISE EXCEPTION 'P0929D_CLAIM_HOLD'; END IF;
  IF p_payload IS DISTINCT FROM jsonb_build_object('cycleId',c.id,'originSha256',c.origin_sha256,'body',body)
  THEN RAISE EXCEPTION 'P0929D_BODY_MISMATCH'; END IF;
  o:=petatoe_p0913.correction_origin(p_actor,p_issue,p_revision);
  IF o->>'originSha256' IS DISTINCT FROM c.origin_sha256 THEN RAISE EXCEPTION 'P0929D_ORIGIN_CHANGED'; END IF;
  UPDATE petatoe_p0913.correction_cycles SET dispatch_body=body,dispatch_sha256=sha,dispatch_claimed_at=clock_timestamp()
  WHERE id=c.id AND dispatch_claimed_at IS NULL RETURNING * INTO STRICT c;
 END IF;
 RETURN jsonb_build_object('state',CASE WHEN c.state='reserved' AND c.dispatch_claimed_at IS NOT NULL THEN 'sent_unknown' ELSE c.state END,
 'claimed',p_action='claim','claimRecorded',c.dispatch_claimed_at IS NOT NULL,'cycleId',c.id,
 'originSha256',c.origin_sha256,'reference','PETATOE-RET-'||c.id::text,'date',c.issue_date,
 'body',body,'bodySha256',sha,'reversalPlan',c.reversal_plan,
 'originalPlan',c.origin#>'{ledger,plan}','claimedAt',c.dispatch_claimed_at,
 'refund',c.remote_refund::text,'refundJournal',c.refund_journal::text,'replacementIssue',c.replacement_issue,
 'dispatchAllowed',false,'retryAllowed',false,'unlockAllowed',false);
END $f$;
REVOKE ALL ON FUNCTION public.daftra_p0929_correction_dispatch_port(uuid,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0929_correction_dispatch_port(uuid,uuid,bigint,text,jsonb) TO service_role;
