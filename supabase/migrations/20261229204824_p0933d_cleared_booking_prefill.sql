CREATE OR REPLACE FUNCTION public.daftra_p0931_confirmation_receipts(p_request uuid, p_visit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE mode jsonb; ids uuid[]; co public.installation_request_collection%ROWTYPE;
 rows jsonb; observed bigint; receipts bigint; bad bigint; total numeric; last_amount numeric; last_method text; genesis bigint; prepaid_event bigint; reset_id bigint; replacement petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
  IF petatoe_p0913.confirmation_scope_p0932(p_request,p_visit) IS NOT TRUE THEN RAISE EXCEPTION 'P0932_CONFIRMATION_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 mode:=public.daftra_p0931_confirmation_mode(p_request);
 IF mode->>'selected_mode' IS DISTINCT FROM 'controlled'
 OR NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=p_visit AND v.installation_request_id=p_request AND v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.confirmed_at IS NULL)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_SCOPE_HOLD' USING ERRCODE='42501'; END IF;
 ids:=public.get_installation_execution_group_visit_ids(p_request,p_visit);
 IF coalesce(cardinality(ids),0)<>1 OR NOT coalesce(p_visit=ANY(ids),false)
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 SELECT * INTO co FROM public.installation_request_collection WHERE installation_request_id=p_request;
 SELECT * INTO replacement FROM petatoe_p0913.correction_cycles c WHERE c.request_id=p_request AND c.state='released' AND c.replacement_issue IS NULL AND c.replacement_local_invoice IS NULL;
 IF FOUND THEN
  IF NOT (petatoe_p0913.replacement_scope_p0932f(auth.uid(),p_request,p_visit,replacement.id) OR petatoe_p0913.replacement_no_invoice_scope_p0932g(p_request,p_visit,replacement.id))
  OR (coalesce(co.amount_collected,0)>0 AND public.has_screen_permission('installationExecution','edit') IS NOT TRUE)
  OR replacement.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR replacement.dispatch_claimed_at IS NULL OR replacement.release_at IS NULL OR replacement.receipt_boundary IS NULL
  OR replacement.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(replacement.origin::text,'UTF8')),'hex')
  OR replacement.remote_refund IS NULL OR replacement.refund_journal IS NULL OR replacement.financial_verified_at IS NULL
  OR (SELECT count(*) FROM petatoe_p0913.correction_receipts c WHERE c.cycle_id=replacement.id AND c.reverse_payment IS NOT NULL AND c.reverse_journal IS NOT NULL)<>replacement.receipt_count
  OR NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=replacement.original_invoice AND i.status='ملغاة' AND i.installation_request_id=p_request)
  OR petatoe_p0913.correction_active_finance(p_request)
  OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request AND e.event_id>replacement.receipt_boundary)
  OR EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.request_id=p_request)
  OR co.amount_collected IS NULL OR co.amount_collected>999999999999.99 OR co.amount_collected<0 OR co.amount_collected<>round(co.amount_collected,2) OR nullif(btrim(co.invoice_number),'') IS NOT NULL
  OR (co.amount_collected>0 AND coalesce(co.payment_method,'') NOT IN ('نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة'))
  THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false);END IF;
  RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','replacement_draft','rows','[]'::jsonb,'total',to_char(co.amount_collected,'FM999999999999990.00'),'method',co.payment_method,'cycleId',replacement.id,'dispatchAllowed',false);
 END IF;
 -- Only the earliest pristine zero INSERT is initialization, not a receipt. Website label is permitted only with a verified next positive collection.
 SELECT e.event_id INTO genesis FROM public.installation_collection_events e
 WHERE e.request_id=p_request AND e.event_id=(SELECT min(z.event_id) FROM public.installation_collection_events z WHERE z.request_id=p_request)
 AND e.change_kind='INSERT' AND e.old_amount IS NULL AND e.new_amount=0
 AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)
 AND (e.new_method IS NULL OR (e.new_method='الدفع عن طريق الموقع' AND EXISTS(
  SELECT 1 FROM public.installation_collection_events f
  JOIN public.installation_collection_receipt_evidence z ON z.event_id=f.event_id AND z.request_id=f.request_id
  WHERE f.request_id=e.request_id AND f.event_id=(SELECT min(k.event_id) FROM public.installation_collection_events k WHERE k.request_id=e.request_id AND k.event_id>e.event_id)
  AND f.change_kind='UPDATE' AND f.old_amount=0 AND f.new_amount>0 AND f.old_method=e.new_method
  AND f.old_reference IS NULL AND f.old_collected_at IS NULL AND f.old_collected_by IS NULL
 )));
 -- A positive initial prefill is not itself a receipt. Only skip it when the
 -- following real, zero-additional-amount collection confirmation has bound evidence.
 IF genesis IS NULL THEN
  SELECT r.event_id,petatoe_p0913.prepaid_confirmation_origin(r) INTO prepaid_event,genesis
  FROM public.installation_collection_receipt_evidence r
  WHERE r.request_id=p_request AND r.anchor_visit_id=p_visit
   AND petatoe_p0913.prepaid_confirmation_origin(r) IS NOT NULL;
 END IF;
 -- A booking prefill cleared before any collection is not money received.
 -- Require the immediately following receipt and operation to agree. The
 -- standard verification below still checks every row after this zero.
 IF genesis IS NULL THEN
 SELECT b.event_id INTO genesis
 FROM public.installation_collection_events a
 JOIN public.installation_collection_events b ON b.request_id=a.request_id
   AND b.event_id=(SELECT min(x.event_id) FROM public.installation_collection_events x WHERE x.request_id=a.request_id AND x.event_id>a.event_id)
 JOIN public.installation_collection_events c ON c.request_id=b.request_id
   AND c.event_id=(SELECT min(x.event_id) FROM public.installation_collection_events x WHERE x.request_id=b.request_id AND x.event_id>b.event_id)
 JOIN public.installation_collection_receipt_evidence z ON z.event_id=c.event_id AND z.request_id=c.request_id
 JOIN public.installation_financial_operations o ON o.operation_key=z.operation_key AND o.user_id=z.actor_id AND o.payload_hash=z.payload_hash
 WHERE a.request_id=p_request AND a.event_id=(SELECT min(x.event_id) FROM public.installation_collection_events x WHERE x.request_id=p_request)
 AND a.change_kind='INSERT' AND a.old_amount IS NULL AND a.old_method IS NULL AND a.old_reference IS NULL
 AND a.old_collected_by IS NULL AND a.old_collected_at IS NULL
 AND a.new_amount>0 AND a.new_amount=round(a.new_amount,2)
 AND a.new_reference IS NULL AND a.new_collected_by IS NULL AND a.new_collected_at IS NULL
 AND b.change_kind='UPDATE' AND b.old_amount=a.new_amount AND b.old_method IS NOT DISTINCT FROM a.new_method
 AND b.old_reference IS NULL AND b.old_collected_by IS NULL AND b.old_collected_at IS NULL
 AND b.new_amount=0 AND b.new_method IS NULL AND b.new_reference IS NULL
 AND b.new_collected_at IS NULL AND b.new_collected_by IS NULL
 AND a.observed_at<=b.observed_at AND b.observed_at<c.observed_at
 AND NOT EXISTS(SELECT FROM public.installation_collection_receipt_evidence earlier WHERE earlier.event_id IN (a.event_id,b.event_id))
 AND NOT EXISTS(SELECT FROM public.installation_financial_operations earlier WHERE earlier.installation_request_id=p_request AND earlier.operation_type='collection' AND earlier.created_at<=b.observed_at)
 AND c.change_kind='UPDATE' AND c.old_amount=0 AND c.old_method IS NULL AND c.old_reference IS NULL
 AND c.old_collected_by IS NULL AND c.old_collected_at IS NULL
 AND c.new_amount=z.amount AND z.amount>0 AND c.new_method=z.payment_method
 AND c.new_collected_at=z.collected_at AND c.new_collected_by=z.actor_id AND c.actor_id=z.actor_id
 AND z.anchor_visit_id=p_visit AND z.visit_ids=ARRAY[p_visit]
 AND o.operation_type='collection' AND o.installation_request_id=p_request AND o.installation_execution_visit_id=p_visit
 AND o.created_at=z.collected_at AND o.result->'ok'='true'::jsonb
 AND o.result->'amountCollected'=to_jsonb(z.amount) AND o.result->>'paymentMethod'=z.payment_method
 AND o.result->'collectionAt'=to_jsonb(z.collected_at) AND o.result->'visitIds'=to_jsonb(z.visit_ids);
 END IF;
 reset_id:=petatoe_p0913.preissue_receipt_floor(p_request);
 IF reset_id>0 THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.preissue_collection_revisions a JOIN public.installation_collection_events e ON e.event_id=a.reset_event
    WHERE a.reset_event=reset_id AND a.request_id=p_request AND a.visit_id=p_visit AND e.request_id=p_request AND e.change_kind='UPDATE' AND e.actor_id=a.actor_id AND e.old_amount=a.old_total AND e.new_amount=0 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
    AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) THEN
    RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
  genesis:=reset_id;prepaid_event:=NULL;
 END IF;
 SELECT count(*) INTO observed FROM (SELECT 1 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0) AND NOT (petatoe_p0913.card_label_only(e) AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) LIMIT 1001) x;
 SELECT count(*) INTO receipts FROM (SELECT 1 FROM public.installation_collection_receipt_evidence WHERE request_id=p_request AND event_id>coalesce(genesis,0) LIMIT 21) x;
 IF observed=0 AND receipts=0 AND coalesce(co.amount_collected,0)=0 AND co.payment_method IS NULL AND co.collection_reference IS NULL AND co.collected_at IS NULL AND co.collected_by IS NULL THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','uncollected','rows','[]'::jsonb,'total','0.00','dispatchAllowed',false); END IF;
 IF observed<>receipts OR receipts NOT BETWEEN 1 AND 20 THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 WITH chain AS (
 SELECT e.*,lag(e.new_amount,1,0::numeric) OVER(ORDER BY e.event_id) prior,
 lag(e.new_method) OVER(ORDER BY e.event_id) prior_method,
 lag(e.new_reference) OVER(ORDER BY e.event_id) prior_reference,
 lag(e.new_collected_at) OVER(ORDER BY e.event_id) prior_stamp,
 lag(e.new_collected_by) OVER(ORDER BY e.event_id) prior_actor,
 petatoe_p0913.card_label_only(e) label_only
 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0)
 )
 SELECT count(*) INTO bad FROM chain e LEFT JOIN public.installation_collection_receipt_evidence r ON r.event_id=e.event_id
 WHERE CASE WHEN e.label_only AND r.event_id IS NULL THEN
 NOT (e.old_amount IS NOT DISTINCT FROM e.prior AND e.old_method IS NOT DISTINCT FROM e.prior_method
 AND e.old_reference IS NOT DISTINCT FROM e.prior_reference AND e.old_collected_at IS NOT DISTINCT FROM e.prior_stamp
 AND e.old_collected_by IS NOT DISTINCT FROM e.prior_actor)
 ELSE r.event_id IS NULL OR e.change_kind NOT IN ('INSERT','UPDATE') OR (e.change_kind='UPDATE' AND e.old_amount IS NULL)
 OR e.new_amount IS NULL
 OR CASE WHEN e.event_id=prepaid_event THEN
      e.prior IS DISTINCT FROM 0::numeric OR e.old_amount IS DISTINCT FROM r.amount OR e.new_amount IS DISTINCT FROM r.amount
      OR petatoe_p0913.prepaid_confirmation_origin(r) IS DISTINCT FROM genesis
    ELSE coalesce(e.old_amount,0) IS DISTINCT FROM e.prior OR e.new_amount-coalesce(e.old_amount,0) IS DISTINCT FROM r.amount END
 OR r.amount<=0 OR r.amount<>round(r.amount,2)
 OR r.request_id IS DISTINCT FROM p_request OR r.anchor_visit_id IS DISTINCT FROM p_visit
 OR r.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR e.actor_id IS DISTINCT FROM r.actor_id
 OR e.new_collected_by IS DISTINCT FROM r.actor_id OR e.new_collected_at IS DISTINCT FROM r.collected_at
 OR e.new_method IS DISTINCT FROM r.payment_method
 OR r.payment_method NOT IN ('نقدي','تحويل','تحويل بنكي','بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة','دفع إلكتروني','دفع الكتروني','الدفع عن طريق الموقع','دفع عن طريق الموقع')
 OR NOT EXISTS(SELECT 1 FROM public.installation_financial_operations o
 WHERE o.user_id=r.actor_id AND o.operation_key=r.operation_key AND o.operation_type='collection'
 AND o.payload_hash=r.payload_hash AND o.installation_request_id=p_request AND o.installation_execution_visit_id=p_visit
 AND o.result->'amountCollected'=to_jsonb(e.new_amount) AND o.result->>'paymentMethod'=r.payment_method) END;
 SELECT sum(r.amount),jsonb_agg(jsonb_build_object('eventId',r.event_id::text,'amount',to_char(r.amount,'FM999999999999990.00'),
 'method',r.payment_method,'reference',e.new_reference,'collectedAt',r.collected_at) ORDER BY r.event_id)
 INTO total,rows FROM public.installation_collection_receipt_evidence r JOIN public.installation_collection_events e ON e.event_id=r.event_id
 WHERE r.request_id=p_request AND r.event_id>coalesce(genesis,0);
 SELECT new_amount,new_method INTO last_amount,last_method FROM public.installation_collection_events
 WHERE request_id=p_request ORDER BY event_id DESC LIMIT 1;
 IF bad<>0 OR jsonb_array_length(rows) IS DISTINCT FROM receipts OR total IS DISTINCT FROM co.amount_collected OR total IS DISTINCT FROM last_amount OR co.payment_method IS DISTINCT FROM last_method THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state',case when exists(select from jsonb_array_elements(rows) x where x->>'method' in ('دفع إلكتروني','دفع الكتروني','الدفع عن طريق الموقع','دفع عن طريق الموقع')) then 'method_required' else 'verified' end,'rows',rows,
 'total',to_char(total,'FM999999999999990.00'),'dispatchAllowed',false);
END;
$function$
;