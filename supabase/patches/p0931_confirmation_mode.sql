-- P09.31C candidate patch; reviewed separately before production deployment.
-- A scoped UI mode read; no financial permission or setting mutation.
BEGIN;
CREATE FUNCTION public.daftra_p0931_confirmation_mode(p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE;
 m petatoe_p0913.controlled_mode%ROWTYPE;
 enabled boolean;
 caller uuid:=auth.uid();
BEGIN
 IF caller IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=caller AND is_active)
 OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE
 OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE
 OR NOT EXISTS(SELECT 1 FROM public.installation_requests r WHERE r.id=p_request
 AND public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) IS TRUE)
 THEN RAISE EXCEPTION 'P0931_MODE_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 SELECT * INTO STRICT m FROM petatoe_p0913.controlled_mode WHERE singleton;
 enabled:=petatoe_p0913.controlled_mode_active(s.revision);
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_MODE','requested_mode',s.requested_mode,
 'selected_mode',CASE WHEN enabled THEN 'controlled' ELSE s.requested_mode END,
 'controlled_enabled',enabled,'revision',s.revision,'controlled_generation',m.generation,
 'dispatchAllowed',false);
END;
$function$;
REVOKE ALL ON FUNCTION public.daftra_p0931_confirmation_mode(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.daftra_p0931_confirmation_mode(uuid) TO authenticated;

-- Read only the existing receipt history. Never synthesize a receipt from the
-- aggregate amount/method or silently certify a correction or a history gap.
CREATE FUNCTION public.daftra_p0931_confirmation_receipts(p_request uuid,p_visit uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE mode jsonb; ids uuid[]; co public.installation_request_collection%ROWTYPE;
 rows jsonb; observed bigint; receipts bigint; bad bigint; total numeric; last_amount numeric; last_method text; genesis bigint;
BEGIN
 mode:=public.daftra_p0931_confirmation_mode(p_request);
 IF mode->>'selected_mode' IS DISTINCT FROM 'controlled'
 OR NOT EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=p_visit AND v.installation_request_id=p_request AND v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.confirmed_at IS NULL)
 THEN RAISE EXCEPTION 'P0931_RECEIPT_SCOPE_HOLD' USING ERRCODE='42501'; END IF;
 ids:=public.get_installation_execution_group_visit_ids(p_request,p_visit);
 IF coalesce(cardinality(ids),0)<>1 OR NOT coalesce(p_visit=ANY(ids),false)
 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1
 THEN RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 SELECT * INTO co FROM public.installation_request_collection WHERE installation_request_id=p_request;
 -- Only the earliest pristine zero INSERT is initialization, not a receipt.
 SELECT e.event_id INTO genesis FROM public.installation_collection_events e
 WHERE e.request_id=p_request AND e.event_id=(SELECT min(z.event_id) FROM public.installation_collection_events z WHERE z.request_id=p_request)
 AND e.change_kind='INSERT' AND e.old_amount IS NULL AND e.new_amount=0
 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id);
 SELECT count(*) INTO observed FROM (SELECT 1 FROM public.installation_collection_events WHERE request_id=p_request AND event_id IS DISTINCT FROM genesis LIMIT 1001) x;
 SELECT count(*) INTO receipts FROM (SELECT 1 FROM public.installation_collection_receipt_evidence WHERE request_id=p_request LIMIT 21) x;
 IF observed=0 AND receipts=0 AND coalesce(co.amount_collected,0)=0 AND co.payment_method IS NULL AND co.collection_reference IS NULL AND co.collected_at IS NULL AND co.collected_by IS NULL THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','uncollected','rows','[]'::jsonb,'total','0.00','dispatchAllowed',false); END IF;
 IF observed<>receipts OR receipts NOT BETWEEN 1 AND 20 THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 WITH chain AS (
 SELECT e.*,lag(e.new_amount,1,0::numeric) OVER(ORDER BY e.event_id) prior
 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id IS DISTINCT FROM genesis
 )
 SELECT count(*) INTO bad FROM chain e LEFT JOIN public.installation_collection_receipt_evidence r ON r.event_id=e.event_id
 WHERE r.event_id IS NULL OR e.change_kind NOT IN ('INSERT','UPDATE') OR (e.change_kind='UPDATE' AND e.old_amount IS NULL)
 OR coalesce(e.old_amount,0) IS DISTINCT FROM e.prior OR e.new_amount IS NULL
 OR e.new_amount-coalesce(e.old_amount,0) IS DISTINCT FROM r.amount OR r.amount<=0 OR r.amount<>round(r.amount,2)
 OR r.request_id IS DISTINCT FROM p_request OR r.anchor_visit_id IS DISTINCT FROM p_visit
 OR r.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR e.actor_id IS DISTINCT FROM r.actor_id
 OR e.new_collected_by IS DISTINCT FROM r.actor_id OR e.new_collected_at IS DISTINCT FROM r.collected_at
 OR e.new_method IS DISTINCT FROM r.payment_method
 OR r.payment_method NOT IN ('نقدي','تحويل','تحويل بنكي','بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة')
 OR NOT EXISTS(SELECT 1 FROM public.installation_financial_operations o
 WHERE o.user_id=r.actor_id AND o.operation_key=r.operation_key AND o.operation_type='collection'
 AND o.payload_hash=r.payload_hash AND o.installation_request_id=p_request AND o.installation_execution_visit_id=p_visit
 AND o.result->'amountCollected'=to_jsonb(e.new_amount) AND o.result->>'paymentMethod'=r.payment_method);
 SELECT sum(r.amount),jsonb_agg(jsonb_build_object('eventId',r.event_id::text,'amount',to_char(r.amount,'FM999999999999990.00'),
 'method',r.payment_method,'reference',e.new_reference,'collectedAt',r.collected_at) ORDER BY r.event_id)
 INTO total,rows FROM public.installation_collection_receipt_evidence r JOIN public.installation_collection_events e ON e.event_id=r.event_id
 WHERE r.request_id=p_request;
 SELECT new_amount,new_method INTO last_amount,last_method FROM public.installation_collection_events
 WHERE request_id=p_request ORDER BY event_id DESC LIMIT 1;
 IF bad<>0 OR jsonb_array_length(rows) IS DISTINCT FROM receipts OR total IS DISTINCT FROM co.amount_collected OR total IS DISTINCT FROM last_amount OR co.payment_method IS DISTINCT FROM last_method THEN
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','verified','rows',rows,
 'total',to_char(total,'FM999999999999990.00'),'dispatchAllowed',false);
END;
$function$;
REVOKE ALL ON FUNCTION public.daftra_p0931_confirmation_receipts(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.daftra_p0931_confirmation_receipts(uuid,uuid) TO authenticated;

COMMIT;
