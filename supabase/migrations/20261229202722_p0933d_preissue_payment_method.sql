-- Maintain legacy amount-only calls and immutable historical receipts.
alter table petatoe_p0913.preissue_collection_revisions
 add column corrected_method text,
 drop constraint preissue_collection_revisions_check1,
 add constraint preissue_correction_delta check(
   (old_amount<>new_amount and corrected_method is null) or
   (corrected_method is not null and corrected_method in ('نقدي','تحويل بنكي','بطاقة / شبكة') and new_amount>0 and
   jsonb_path_exists(previous_proof,'$.rows[*] ? (@.eventId == $event && @.method != $method)',jsonb_build_object('event',target_event::text,'method',corrected_method)) is true));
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
CREATE OR REPLACE FUNCTION public.daftra_p0931_correct_confirmation_receipt(p_request uuid, p_visit uuid, p_revision bigint, p_generation bigint, p_batch uuid, p_expected_events jsonb, p_expected_total numeric, p_target_event bigint, p_new_amount numeric, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 requested_method text;
 uid uuid:=auth.uid(); m jsonb; proof jsonb; actual_events jsonb; row_data jsonb; target jsonb; prior petatoe_p0913.preissue_collection_revisions%ROWTYPE;
 r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; co public.installation_request_collection%ROWTYPE;
 old_total numeric; new_total numeric; amt numeric; running numeric:=0; method text; ref text; stamp timestamptz; key text; ph text; digest text; boundary bigint; ev bigint; n bigint; idx int:=0; expected_rows jsonb:='[]'; day date; reason_text text:=btrim(coalesce(p_reason,''));
BEGIN
 IF petatoe_p0913.confirmation_scope_p0932(p_request,p_visit) IS NOT TRUE OR petatoe_p0913.receipt_allowed_p0932() IS NOT TRUE THEN RAISE EXCEPTION 'P0932_RECEIPT_DENIED' USING ERRCODE='42501'; END IF;
 IF jsonb_typeof(p_expected_events)='object' THEN
  requested_method:=p_expected_events->>'newMethod';
  IF requested_method IS NULL OR requested_method NOT IN ('نقدي','تحويل بنكي','بطاقة / شبكة') OR p_new_amount IS NULL OR p_new_amount<=0
    OR (p_expected_events-'events'-'newMethod')<>'{}'::jsonb OR p_expected_events->'events' IS NULL THEN RAISE EXCEPTION 'P09_METHOD_INPUT';END IF;
  p_expected_events:=p_expected_events->'events';
 END IF;
 IF p_batch IS NULL OR p_request IS NULL OR p_visit IS NULL OR p_target_event IS NULL OR p_target_event<=0
 OR p_expected_total IS NULL OR p_expected_total<=0 OR p_expected_total<>round(p_expected_total,2) OR p_expected_total>9999999999.99
 OR p_new_amount IS NULL OR p_new_amount<0 OR p_new_amount<>round(p_new_amount,2) OR p_new_amount>9999999999.99
 OR jsonb_typeof(p_expected_events) IS DISTINCT FROM 'array' OR jsonb_array_length(p_expected_events) NOT BETWEEN 1 AND 20
 OR length(reason_text) NOT BETWEEN 3 AND 500 THEN RAISE EXCEPTION 'P09_PREISSUE_INPUT';END IF;
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 m:=public.daftra_p0931_confirmation_mode(p_request);
 IF m->>'selected_mode' IS DISTINCT FROM 'controlled' OR m->>'revision' IS DISTINCT FROM p_revision::text
 OR m->>'controlled_generation' IS DISTINCT FROM p_generation::text OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
 THEN RAISE EXCEPTION 'P09_PREISSUE_MODE_HOLD';END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P09_PREISSUE_BUSY';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('p09:preissue:'||p_batch::text,0));
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 SELECT * INTO STRICT co FROM public.installation_request_collection WHERE installation_request_id=p_request FOR UPDATE;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.confirmed_at IS NOT NULL OR day IS NULL OR day>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
 OR date_trunc('month',day::timestamp)<>date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh')
 OR (v.collection_at IS NULL AND r.collection_at IS NULL)
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 OR public.get_installation_execution_group_visit_ids(p_request,p_visit) IS DISTINCT FROM ARRAY[p_visit]
 OR nullif(btrim(co.invoice_number),'') IS NOT NULL
 OR EXISTS(SELECT 1 FROM public.p10_contract_sessions WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_amount_correction WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE request_id=p_request AND expires_at>clock_timestamp())
 OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_visits WHERE visit_id=p_visit)
 OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_ledger WHERE kind='invoice' AND plan->>'requestId'=p_request::text)
 THEN RAISE EXCEPTION 'P09_PREISSUE_SCOPE_HOLD';END IF;
 digest:=encode(sha256(convert_to(jsonb_build_object('request',p_request,'visit',p_visit,'revision',p_revision,'generation',p_generation,'events',p_expected_events,'total',p_expected_total,'target',p_target_event,'newAmount',p_new_amount,'reason',reason_text)::text,'UTF8')),'hex');
 IF requested_method IS NOT NULL THEN digest:=encode(sha256(convert_to(digest||':'||requested_method,'UTF8')),'hex');END IF;
 SELECT * INTO prior FROM petatoe_p0913.preissue_collection_revisions WHERE batch_id=p_batch;
 IF FOUND THEN
  IF prior.request_id<>p_request OR prior.visit_id<>p_visit OR prior.actor_id<>uid OR prior.expected_hash<>digest
    OR petatoe_p0913.preissue_receipt_floor(p_request)<>prior.reset_event THEN RAISE EXCEPTION 'P09_PREISSUE_REPLAY_HOLD';END IF;
  proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
  IF proof->>'state' NOT IN ('verified','uncollected','method_required') OR (proof->>'total')::numeric IS DISTINCT FROM prior.new_total THEN RAISE EXCEPTION 'P09_PREISSUE_REPLAY_READ_HOLD';END IF;
  RETURN proof||jsonb_build_object('batchId',p_batch,'replay',true);
 END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 IF (proof->>'state' IS DISTINCT FROM 'verified' AND (proof->>'state' IS DISTINCT FROM 'method_required' OR requested_method IS NULL)) OR (proof->>'total')::numeric IS DISTINCT FROM p_expected_total OR co.amount_collected IS DISTINCT FROM p_expected_total THEN RAISE EXCEPTION 'P09_PREISSUE_HISTORY_HOLD';END IF;
 SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY ord),'[]'::jsonb) INTO actual_events FROM jsonb_array_elements(proof->'rows') WITH ORDINALITY z(x,ord);
 IF actual_events IS DISTINCT FROM p_expected_events THEN RAISE EXCEPTION 'P09_PREISSUE_HISTORY_HOLD';END IF;
 SELECT x INTO STRICT target FROM jsonb_array_elements(proof->'rows') x WHERE x->>'eventId'=p_target_event::text;
 old_total:=p_expected_total;new_total:=old_total-(target->>'amount')::numeric+p_new_amount;
 IF requested_method IS NOT NULL AND p_new_amount IS DISTINCT FROM (target->>'amount')::numeric THEN RAISE EXCEPTION 'P09_METHOD_AMOUNT';END IF;
 IF requested_method IS NOT NULL AND requested_method=(CASE WHEN target->>'method' IN ('بطاقة','شبكة','بطاقة/شبكة') THEN 'بطاقة / شبكة' WHEN target->>'method'='تحويل' THEN 'تحويل بنكي' ELSE target->>'method' END) THEN RAISE EXCEPTION 'P09_METHOD_UNCHANGED';END IF;
 IF (requested_method IS NULL AND p_new_amount=(target->>'amount')::numeric) OR r.final_amount IS NULL OR new_total<0 OR new_total>r.final_amount THEN RAISE EXCEPTION 'P09_PREISSUE_AMOUNT_HOLD';END IF;
 FOR row_data IN SELECT value FROM jsonb_array_elements(proof->'rows') LOOP
  stamp:=(row_data->>'collectedAt')::timestamptz;
  IF stamp IS NULL OR (stamp AT TIME ZONE 'Asia/Riyadh')::date<day OR stamp>clock_timestamp() THEN RAISE EXCEPTION 'P09_PREISSUE_RECEIPT_DATE_HOLD';END IF;
 END LOOP;
 SELECT coalesce(max(event_id),0) INTO boundary FROM public.installation_collection_events WHERE request_id=p_request;
 UPDATE public.installation_request_collection SET amount_collected=0,collection_status='غير محصل',payment_method=NULL,collection_reference=NULL,collected_at=NULL,collected_by=NULL,updated_at=clock_timestamp() WHERE installation_request_id=p_request;
 SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND event_id>boundary AND transaction_id=pg_current_xact_id() AND change_kind='UPDATE' AND old_amount=old_total AND new_amount=0 AND actor_id=uid AND new_method IS NULL AND new_reference IS NULL AND new_collected_at IS NULL AND new_collected_by IS NULL;
 IF n<>1 THEN RAISE EXCEPTION 'P09_PREISSUE_RESET_CAPTURE_HOLD';END IF;
 INSERT INTO petatoe_p0913.preissue_collection_revisions(batch_id,request_id,visit_id,actor_id,reset_event,target_event,old_total,new_total,old_amount,new_amount,previous_proof,expected_hash,reason,corrected_method)
 VALUES(p_batch,p_request,p_visit,uid,ev,p_target_event,old_total,new_total,(target->>'amount')::numeric,p_new_amount,proof,digest,reason_text,requested_method);
 boundary:=ev;
 FOR row_data IN SELECT value FROM jsonb_array_elements(proof->'rows') LOOP
  amt:=CASE WHEN row_data->>'eventId'=p_target_event::text THEN p_new_amount ELSE (row_data->>'amount')::numeric END;
  IF amt=0 THEN CONTINUE;END IF;
  idx:=idx+1;method:=CASE WHEN requested_method IS NOT NULL AND row_data->>'eventId'=p_target_event::text THEN requested_method ELSE row_data->>'method' END;ref:=row_data->>'reference';stamp:=(row_data->>'collectedAt')::timestamptz;
  key:='p09-preissue:'||p_batch::text||':'||idx::text;
  ph:=md5(jsonb_build_object('revision',digest,'sourceEvent',row_data->>'eventId','amount',amt,'method',method,'collectedAt',stamp,'reference',ref)::text);
  PERFORM public.assert_installation_financial_replay_guard(key,'collection',ph);
  UPDATE public.installation_request_collection SET amount_collected=running+amt,collection_status=CASE WHEN running+amt=r.final_amount THEN 'محصل بالكامل' ELSE 'محصل جزئيًا' END,payment_method=method,collection_reference=ref,collected_at=stamp,collected_by=uid,updated_at=clock_timestamp() WHERE installation_request_id=p_request;
  SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND event_id>boundary AND transaction_id=pg_current_xact_id() AND old_amount=running AND new_amount=running+amt AND actor_id=uid AND new_collected_by=uid AND new_collected_at=stamp AND new_method=method AND new_reference IS NOT DISTINCT FROM ref;
  IF n<>1 THEN RAISE EXCEPTION 'P09_PREISSUE_RECEIPT_CAPTURE_HOLD';END IF;
  running:=running+amt;boundary:=ev;
  INSERT INTO public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
  VALUES(uid,key,'collection',p_request,p_visit,ph,jsonb_build_object('ok',true,'amountCollected',running,'paymentMethod',method,'collectionAt',stamp,'visitIds',jsonb_build_array(p_visit),'preissueCorrection',p_batch,'supersededEvent',row_data->>'eventId'));
  INSERT INTO public.installation_collection_receipt_evidence(event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,amount,payment_method,collected_at)
  VALUES(ev,uid,key,ph,p_request,p_visit,ARRAY[p_visit],amt,method,stamp);
  expected_rows:=expected_rows||jsonb_build_array(jsonb_build_object('eventId',ev::text,'amount',to_char(amt,'FM999999999999990.00'),'method',method,'reference',ref,'collectedAt',stamp));
 END LOOP;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 IF running<>new_total OR proof->>'state' IS DISTINCT FROM (CASE WHEN new_total=0 THEN 'uncollected' WHEN EXISTS(SELECT FROM jsonb_array_elements(expected_rows) x WHERE x->>'method' IN ('دفع إلكتروني','دفع الكتروني','الدفع عن طريق الموقع','دفع عن طريق الموقع')) THEN 'method_required' ELSE 'verified' END) OR (proof->>'total')::numeric IS DISTINCT FROM new_total OR proof->'rows' IS DISTINCT FROM expected_rows THEN RAISE EXCEPTION 'P09_PREISSUE_FINAL_READ_HOLD';END IF;
 RETURN proof||jsonb_build_object('batchId',p_batch,'replay',false);
END $function$
;
