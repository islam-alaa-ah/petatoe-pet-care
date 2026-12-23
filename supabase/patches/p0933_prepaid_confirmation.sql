DO $guard$ BEGIN
 IF md5(pg_get_functiondef('public.complete_installation_collection_stage_safe_v1(uuid,uuid,numeric,text,text,text,text)'::regprocedure)) IS DISTINCT FROM '1aae61b14b56d66318fd3d17984ecf5f'
 OR md5(pg_get_functiondef('public.daftra_p0931_confirmation_receipts(uuid,uuid)'::regprocedure)) IS DISTINCT FROM 'c8fee19e34a5cc6092cab1ab2614e56d' THEN RAISE EXCEPTION 'P0933_PREPAID_BASELINE_CHANGED'; END IF;
END $guard$;

-- An attested previously recorded receipt, not a new cash movement.
-- The initial row is only a prefill; the next event and the actual successful
-- collection operation establish user confirmation. Both events remain immutable.
CREATE FUNCTION petatoe_p0913.prepaid_confirmation_origin(p public.installation_collection_receipt_evidence)
RETURNS bigint LANGUAGE sql STABLE SET search_path TO '' AS $fn$
 SELECT a.event_id
 FROM public.installation_collection_events a
 JOIN public.installation_collection_events b ON b.request_id=a.request_id AND b.event_id=p.event_id
 JOIN public.installation_financial_operations o ON o.user_id=p.actor_id AND o.operation_key=p.operation_key
 WHERE a.request_id=p.request_id AND a.event_id=(SELECT min(z.event_id) FROM public.installation_collection_events z WHERE z.request_id=p.request_id)
 AND b.event_id=(SELECT min(z.event_id) FROM public.installation_collection_events z WHERE z.request_id=p.request_id AND z.event_id>a.event_id)
 AND a.change_kind='INSERT' AND a.old_amount IS NULL AND a.old_method IS NULL
 AND a.old_reference IS NULL AND a.old_collected_at IS NULL AND a.old_collected_by IS NULL
 AND a.new_amount=p.amount AND a.new_method=p.payment_method AND a.new_collected_at IS NULL AND a.new_collected_by IS NULL
 AND (a.new_reference IS NULL OR a.new_reference IS NOT DISTINCT FROM b.new_reference)
 AND b.change_kind='UPDATE' AND b.old_amount=p.amount AND b.new_amount=p.amount
 AND b.old_method=p.payment_method AND b.new_method=p.payment_method
 AND b.old_collected_at IS NULL AND b.old_collected_by IS NULL AND b.old_reference IS NOT DISTINCT FROM a.new_reference
 AND b.actor_id=p.actor_id AND b.new_collected_by=p.actor_id AND b.new_collected_at=p.collected_at
 AND p.amount>0 AND p.amount=round(p.amount,2) AND p.amount<=999999999999.99
 AND p.payment_method IN ('نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة')
 AND p.anchor_visit_id IS NOT NULL AND p.visit_ids=ARRAY[p.anchor_visit_id]
 AND o.operation_type='collection' AND o.payload_hash=p.payload_hash AND o.installation_request_id=p.request_id
 AND o.installation_execution_visit_id=p.anchor_visit_id AND o.created_at=p.collected_at
 AND o.result->'ok'='true'::jsonb AND o.result->'amountCollected'=to_jsonb(p.amount)
 AND o.result->>'paymentMethod'=p.payment_method AND o.result->'collectionAt'=to_jsonb(p.collected_at)
 AND o.result->'visitIds'=to_jsonb(p.visit_ids)
 AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=a.event_id)
$fn$;
REVOKE ALL ON FUNCTION petatoe_p0913.prepaid_confirmation_origin(public.installation_collection_receipt_evidence) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION petatoe_p0913.record_prepaid_confirmation(p_request uuid,p_visit uuid,p_actor uuid,p_key text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SET search_path TO '' AS $fn$
DECLARE r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; c public.installation_request_collection%ROWTYPE;
 o public.installation_financial_operations%ROWTYPE; e public.installation_collection_receipt_evidence%ROWTYPE; origin bigint;
BEGIN
 -- Same lock order as ordinary collection. Never alter the aggregate, events or operation.
 SELECT * INTO r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN false; END IF;
 SELECT * INTO c FROM public.installation_request_collection WHERE installation_request_id=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN false; END IF;
 SELECT * INTO v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 IF NOT FOUND THEN RETURN false; END IF;
 IF p_actor IS NULL OR p_key IS NULL OR v.confirmed_at IS NOT NULL OR v.status NOT IN ('قيد التنفيذ','بانتظار التأكيد')
 OR c.amount_collected IS NULL OR c.amount_collected<=0 OR c.amount_collected IS DISTINCT FROM r.final_amount
 OR c.collection_status IS DISTINCT FROM 'محصل بالكامل' OR c.collected_at IS NULL OR c.collected_by IS DISTINCT FROM p_actor
 OR c.collected_at IS DISTINCT FROM v.collection_at OR c.collected_at IS DISTINCT FROM r.collection_at
 OR nullif(btrim(c.invoice_number),'') IS NOT NULL
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 OR public.get_installation_execution_group_visit_ids(p_request,p_visit) IS DISTINCT FROM ARRAY[p_visit]
 OR EXISTS(SELECT 1 FROM public.p10_contract_sessions WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE request_id=p_request)
 OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence WHERE request_id=p_request)
 OR (SELECT count(*) FROM public.installation_collection_events WHERE request_id=p_request)<>2
 OR (SELECT count(*) FROM public.installation_financial_operations WHERE installation_request_id=p_request AND operation_type='collection')<>1
 THEN RETURN false; END IF;
 SELECT * INTO o FROM public.installation_financial_operations WHERE user_id=p_actor AND operation_key=p_key AND operation_type='collection' AND installation_request_id=p_request AND installation_execution_visit_id=p_visit;
 IF NOT FOUND OR o.payload_hash IS DISTINCT FROM md5(jsonb_build_object('requestId',p_request,'visitId',p_visit,'amount',0.00::numeric,
 'paymentMethod',coalesce(c.payment_method,''),'reference',coalesce(c.collection_reference,''),'notes',coalesce(c.collection_notes,''))::text) THEN RETURN false; END IF;
 SELECT max(event_id) INTO e.event_id FROM public.installation_collection_events WHERE request_id=p_request;
 e.actor_id:=p_actor;e.operation_key:=p_key;e.payload_hash:=o.payload_hash;e.request_id:=p_request;e.anchor_visit_id:=p_visit;e.visit_ids:=ARRAY[p_visit];
 e.amount:=c.amount_collected;e.payment_method:=c.payment_method;e.collected_at:=c.collected_at;
 origin:=petatoe_p0913.prepaid_confirmation_origin(e);
 IF origin IS NULL OR NOT EXISTS(SELECT 1 FROM public.installation_collection_events b WHERE b.event_id=e.event_id AND b.new_reference IS NOT DISTINCT FROM c.collection_reference) THEN RETURN false; END IF;
 INSERT INTO public.installation_collection_receipt_evidence(event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,amount,payment_method,collected_at)
 VALUES(e.event_id,e.actor_id,e.operation_key,e.payload_hash,e.request_id,e.anchor_visit_id,e.visit_ids,e.amount,e.payment_method,e.collected_at);
 RETURN true;
END $fn$;
REVOKE ALL ON FUNCTION petatoe_p0913.record_prepaid_confirmation(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.complete_installation_collection_stage_safe_v1(p_request_id uuid, p_visit_id uuid DEFAULT NULL::uuid, p_amount_received numeric DEFAULT 0, p_payment_method text DEFAULT NULL::text, p_reference text DEFAULT NULL::text, p_notes text DEFAULT NULL::text, p_operation_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  uid uuid:=auth.uid();
  op_key text:=nullif(btrim(coalesce(p_operation_key,'')),'');
  payload_hash text;
  existing public.installation_financial_operations%rowtype;
  result jsonb;
  collection_row public.installation_request_collection%rowtype;
  visit_ids uuid[];
  evidence_watermark bigint;
  evidence_event bigint;
  evidence_count bigint;
  evidence_received numeric:=round(greatest(coalesce(p_amount_received,0),0),2);
begin
  if uid is null then raise exception 'جلسة المستخدم غير صالحة'; end if;
  if op_key is null then raise exception 'معرّف العملية المالية مطلوب'; end if;
  payload_hash:=md5(jsonb_build_object(
    'requestId',p_request_id,'visitId',p_visit_id,'amount',round(greatest(coalesce(p_amount_received,0),0),2),
    'paymentMethod',coalesce(p_payment_method,''),'reference',coalesce(p_reference,''),'notes',coalesce(p_notes,'')
  )::text);
  perform pg_advisory_xact_lock(hashtextextended(uid::text||':'||op_key,0));
  select * into existing from public.installation_financial_operations where user_id=uid and operation_key=op_key;
  if found then
    if existing.operation_type<>'collection' or existing.payload_hash<>payload_hash then raise exception 'تمت إعادة استخدام معرّف العملية ببيانات مختلفة'; end if;
    return existing.result||jsonb_build_object('idempotentReplay',true);
  end if;

  perform public.assert_installation_financial_replay_guard(op_key,'collection',payload_hash);

  -- Match only observations produced by this invocation, never earlier in the transaction.
  select coalesce(max(event_id),0) into evidence_watermark
  from public.installation_collection_events
  where transaction_id=pg_catalog.pg_current_xact_id() and request_id=p_request_id;
  perform public.complete_installation_collection_stage(p_request_id,p_visit_id,p_amount_received,p_payment_method,p_reference,p_notes);
  select * into collection_row from public.installation_request_collection where installation_request_id=p_request_id;
  if p_visit_id is not null then
    visit_ids:=public.get_installation_execution_group_visit_ids(p_request_id,p_visit_id);
    if coalesce(cardinality(visit_ids),0)=0 then visit_ids:=array[p_visit_id]; end if;
  else visit_ids:=array[]::uuid[]; end if;
  result:=jsonb_build_object(
    'ok',true,'amountCollected',coalesce(collection_row.amount_collected,0),'collectionAt',collection_row.collected_at,
    'paymentMethod',collection_row.payment_method,'visitIds',to_jsonb(visit_ids)
  );
  insert into public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
  values(uid,op_key,'collection',p_request_id,p_visit_id,payload_hash,result);
  -- No proof is manufactured for zero collection or ambiguous changes.
  if evidence_received>0 then
    select count(*),min(e.event_id) into evidence_count,evidence_event
    from public.installation_collection_events e
    where e.transaction_id=pg_catalog.pg_current_xact_id()
      and e.request_id=p_request_id and e.event_id>evidence_watermark;
    if evidence_count=1 and exists (
      select 1 from public.installation_collection_events e
      where e.event_id=evidence_event and e.change_kind in ('INSERT','UPDATE')
        and e.new_amount-coalesce(e.old_amount,0)=evidence_received
        and e.new_method is not distinct from nullif(btrim(coalesce(p_payment_method,'')),'')
        and e.new_collected_at is not distinct from collection_row.collected_at
        and e.new_collected_by=uid and e.actor_id=uid
        and e.new_reference is not distinct from nullif(btrim(coalesce(p_reference,'')),'')
    ) then
      insert into public.installation_collection_receipt_evidence(
        event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,
        amount,payment_method,collected_at)
      values(evidence_event,uid,op_key,payload_hash,p_request_id,p_visit_id,visit_ids,
        evidence_received,collection_row.payment_method,collection_row.collected_at);
    end if;
  end if;
  if p_amount_received=0 AND evidence_received=0 AND p_visit_id IS NOT NULL AND nullif(btrim(coalesce(p_payment_method,'')),'')=collection_row.payment_method then
    perform petatoe_p0913.record_prepaid_confirmation(p_request_id,p_visit_id,uid,op_key);
  end if;
  return result;
end;
$function$
;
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
 OR r.payment_method NOT IN ('نقدي','تحويل','تحويل بنكي','بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة')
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
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','verified','rows',rows,
 'total',to_char(total,'FM999999999999990.00'),'dispatchAllowed',false);
END;
$function$
;

-- Recover only the owner's reported appointment, from its already saved user action.
-- Skip if the appointment changed or another financial route has already completed.
DO $recover$
DECLARE a record;
BEGIN
 SELECT r.id request_id,v.id visit_id,o.user_id,o.operation_key INTO a
 FROM public.installation_requests r JOIN public.installation_execution_visits v ON v.installation_request_id=r.id
 JOIN public.installation_financial_operations o ON o.installation_request_id=r.id AND o.installation_execution_visit_id=v.id AND o.operation_type='collection'
 WHERE r.request_number='INS-2026-000814' AND v.visit_no=1 AND v.status='بانتظار التأكيد';
 IF FOUND THEN PERFORM petatoe_p0913.record_prepaid_confirmation(a.request_id,a.visit_id,a.user_id,a.operation_key); END IF;
END $recover$;
