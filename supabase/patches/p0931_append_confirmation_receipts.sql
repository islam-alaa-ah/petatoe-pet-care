-- P09.31D candidate. Append newly and explicitly received funds; never
-- reinterpret a previous receipt as a split or manufacture receipt evidence.
BEGIN;
CREATE FUNCTION public.daftra_p0931_append_confirmation_receipts(
 p_request uuid,p_visit uuid,p_revision bigint,p_generation bigint,
 p_expected_total numeric,p_expected_final numeric,p_expected_events jsonb,
 p_batch uuid,p_receipts jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); m jsonb; proof jsonb; r public.installation_requests%ROWTYPE;
 v public.installation_execution_visits%ROWTYPE; co public.installation_request_collection%ROWTYPE;
 item jsonb; idx int:=0; amt numeric; subtotal numeric:=0; running numeric;
 method text; ref text; key text; ph text; batch_hash text; stamp timestamptz;
 floor bigint; ev bigint; n bigint; result jsonb; eids jsonb; existing record;
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=uid AND is_active AND role='super_admin')
 OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE
 OR public.has_screen_permission('installationExecution','edit') IS NOT TRUE
 OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE
 THEN RAISE EXCEPTION 'P0931_RECEIPT_DENIED' USING ERRCODE='42501'; END IF;
 IF p_batch IS NULL OR p_expected_total IS NULL OR p_expected_total<0 OR p_expected_total<>round(p_expected_total,2)
 OR p_expected_final IS NULL OR p_expected_final<=0 OR p_expected_final<>round(p_expected_final,2)
 OR jsonb_typeof(p_expected_events) IS DISTINCT FROM 'array' OR jsonb_array_length(p_expected_events)>20
 OR jsonb_typeof(p_receipts) IS DISTINCT FROM 'array' OR jsonb_array_length(p_receipts) NOT BETWEEN 1 AND 20
 THEN RAISE EXCEPTION 'P0931_RECEIPT_INPUT'; END IF;
 -- Strict positive cent amounts, supported routes, no arbitrary fields or backdating.
 FOR item IN SELECT value FROM jsonb_array_elements(p_receipts) LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR NOT(item ?& ARRAY['amount','method','reference'])
  OR (SELECT count(*) FROM jsonb_object_keys(item))<>3
  OR jsonb_typeof(item->'amount') IS DISTINCT FROM 'string'
  OR coalesce(item->>'amount','') !~ '^[0-9]{1,10}[.][0-9]{2}$'
  OR (item->>'amount')::numeric<=0
  OR coalesce(item->>'method','') NOT IN ('نقدي','تحويل بنكي','بطاقة / شبكة')
  OR jsonb_typeof(item->'reference') NOT IN ('string','null')
  OR length(coalesce(item->>'reference',''))>200
  THEN RAISE EXCEPTION 'P0931_RECEIPT_INPUT'; END IF;
  subtotal:=subtotal+(item->>'amount')::numeric;
 END LOOP;
 IF p_expected_total+subtotal>p_expected_final THEN RAISE EXCEPTION 'P0931_RECEIPT_OVERPAYMENT'; END IF;
 IF (SELECT count(*) FROM jsonb_array_elements(p_receipts) x WHERE nullif(btrim(x->>'reference'),'') IS NOT NULL)
 <> (SELECT count(DISTINCT btrim(x->>'reference')) FROM jsonb_array_elements(p_receipts) x WHERE nullif(btrim(x->>'reference'),'') IS NOT NULL)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_REFERENCE_DUPLICATE'; END IF;
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 m:=public.daftra_p0931_confirmation_mode(p_request);
 IF m->>'selected_mode' IS DISTINCT FROM 'controlled' OR (m->>'revision')::bigint IS DISTINCT FROM p_revision
 OR (m->>'controlled_generation')::bigint IS DISTINCT FROM p_generation OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_MODE_HOLD'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0));
 PERFORM pg_advisory_xact_lock(hashtextextended(uid::text||':p0931:'||p_batch::text,0));
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 SELECT * INTO STRICT co FROM public.installation_request_collection WHERE installation_request_id=p_request FOR UPDATE;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.completed_at IS NULL OR v.confirmed_at IS NOT NULL
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 OR (v.completed_at AT TIME ZONE 'Asia/Riyadh')::date>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
 OR date_trunc('month',v.completed_at AT TIME ZONE 'Asia/Riyadh')<>date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh')
 OR (v.collection_at IS NULL AND r.collection_at IS NULL)
 OR nullif(btrim(co.invoice_number),'') IS NOT NULL
 OR petatoe_p0913.correction_active_finance(p_request) OR petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL
 OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.sales_invoices q WHERE q.installation_request_id=p_request AND q.status IS DISTINCT FROM 'ملغاة')
 THEN RAISE EXCEPTION 'P0931_RECEIPT_SCOPE_HOLD'; END IF;
 batch_hash:=encode(sha256(convert_to(jsonb_build_object('request',p_request,'visit',p_visit,'revision',p_revision,
 'generation',p_generation,'expectedTotal',p_expected_total,'expectedFinal',p_expected_final,'expectedEvents',p_expected_events,'receipts',p_receipts)::text,'UTF8')),'hex');
 -- A completed exact batch may be read back; partial or changed replay is denied.
 SELECT count(*) INTO n FROM public.installation_financial_operations o
 WHERE o.user_id=uid AND o.operation_key LIKE 'p0931:'||p_batch::text||':%';
 IF n>0 THEN
  IF n<>jsonb_array_length(p_receipts) OR EXISTS(SELECT 1 FROM public.installation_financial_operations o
   WHERE o.user_id=uid AND o.operation_key LIKE 'p0931:'||p_batch::text||':%'
   AND (o.installation_request_id IS DISTINCT FROM p_request OR o.installation_execution_visit_id IS DISTINCT FROM p_visit
   OR o.result->>'batchHash' IS DISTINCT FROM batch_hash))
  THEN RAISE EXCEPTION 'P0931_RECEIPT_REPLAY_HOLD'; END IF;
  proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
  IF proof->>'state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'P0931_RECEIPT_REPLAY_READ_HOLD'; END IF;
  RETURN proof||jsonb_build_object('batchId',p_batch,'replay',true);
 END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY ord),'[]'::jsonb) INTO eids FROM jsonb_array_elements(proof->'rows') WITH ORDINALITY z(x,ord);
 IF proof->>'state' NOT IN ('verified','uncollected') OR proof->>'total' IS NULL
 OR (proof->>'total')::numeric IS DISTINCT FROM p_expected_total OR co.amount_collected IS DISTINCT FROM p_expected_total
 OR r.final_amount IS DISTINCT FROM p_expected_final OR eids IS DISTINCT FROM p_expected_events
 OR jsonb_array_length(eids)+jsonb_array_length(p_receipts)>20
 THEN RAISE EXCEPTION 'P0931_RECEIPT_HISTORY_OR_TOTAL_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_receipts) x JOIN public.installation_collection_events e ON e.request_id=p_request AND e.new_reference=nullif(btrim(x->>'reference'),''))
 THEN RAISE EXCEPTION 'P0931_RECEIPT_REFERENCE_DUPLICATE'; END IF;
 running:=p_expected_total;
 FOR item IN SELECT value FROM jsonb_array_elements(p_receipts) LOOP
  idx:=idx+1;amt:=(item->>'amount')::numeric;method:=item->>'method';ref:=nullif(btrim(item->>'reference'),'');
  key:='p0931:'||p_batch::text||':'||idx::text;
  ph:=md5(jsonb_build_object('requestId',p_request,'visitId',p_visit,'amount',amt,'paymentMethod',method,'reference',ref,'batchHash',batch_hash,'index',idx)::text);
  PERFORM public.assert_installation_financial_replay_guard(key,'collection',ph);
  SELECT coalesce(max(event_id),0) INTO floor FROM public.installation_collection_events WHERE request_id=p_request AND transaction_id=pg_current_xact_id();
  stamp:=clock_timestamp();
  UPDATE public.installation_request_collection SET amount_collected=running+amt,
    collection_status=CASE WHEN running+amt=r.final_amount THEN 'محصل بالكامل' ELSE 'محصل جزئيًا' END,
    payment_method=method,collection_reference=ref,collected_at=stamp,collected_by=uid,updated_at=stamp
  WHERE installation_request_id=p_request;
  SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND transaction_id=pg_current_xact_id() AND event_id>floor;
  IF n<>1 OR NOT EXISTS(SELECT 1 FROM public.installation_collection_events WHERE event_id=ev AND old_amount=running AND new_amount=running+amt AND actor_id=uid AND new_collected_by=uid AND new_collected_at=stamp AND new_method=method AND new_reference IS NOT DISTINCT FROM ref)
  THEN RAISE EXCEPTION 'P0931_RECEIPT_CAPTURE_HOLD'; END IF;
  running:=running+amt;
  result:=jsonb_build_object('ok',true,'amountCollected',running,'paymentMethod',method,'collectionAt',stamp,'visitIds',jsonb_build_array(p_visit),'batchHash',batch_hash);
  INSERT INTO public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
  VALUES(uid,key,'collection',p_request,p_visit,ph,result);
  INSERT INTO public.installation_collection_receipt_evidence(event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,amount,payment_method,collected_at)
  VALUES(ev,uid,key,ph,p_request,p_visit,ARRAY[p_visit],amt,method,stamp);
 END LOOP;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 IF proof->>'state' IS DISTINCT FROM 'verified' OR (proof->>'total')::numeric IS DISTINCT FROM running THEN RAISE EXCEPTION 'P0931_RECEIPT_FINAL_READ_HOLD'; END IF;
 RETURN proof||jsonb_build_object('batchId',p_batch,'replay',false);
END;
$function$;
REVOKE ALL ON FUNCTION public.daftra_p0931_append_confirmation_receipts(uuid,uuid,bigint,bigint,numeric,numeric,jsonb,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.daftra_p0931_append_confirmation_receipts(uuid,uuid,bigint,bigint,numeric,numeric,jsonb,uuid,jsonb) TO authenticated;
COMMIT;
