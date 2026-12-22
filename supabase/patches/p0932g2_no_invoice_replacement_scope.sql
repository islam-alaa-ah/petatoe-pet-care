DO $check$ BEGIN
IF replace(pg_get_functiondef('petatoe_p0913.finish_no_invoice_correction(uuid,jsonb)'::regprocedure),chr(13),'') IS DISTINCT FROM $b0$CREATE OR REPLACE FUNCTION petatoe_p0913.finish_no_invoice_correction(p_cycle uuid, p_result jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; local_id uuid;
BEGIN
 IF p_cycle IS NULL THEN RETURN; END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE id=p_cycle FOR UPDATE;
 IF c.state<>'released' OR petatoe_p0913.replacement_scope_p0932f(auth.uid(),c.request_id,c.visit_ids[1],c.id) IS NOT TRUE OR petatoe_p0913.no_invoice_allowed_p0932() IS NOT TRUE OR c.replacement_issue IS NOT NULL OR c.replacement_local_invoice IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_tx_permit p WHERE p.tx=pg_current_xact_id() AND p.cycle_id=c.id AND p.actor=auth.uid() AND p.action='no_invoice')
  OR p_result->'withoutInvoice' IS DISTINCT FROM 'true'::jsonb OR p_result->'invoiceNumber' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_FINAL_PROOF'; END IF;
 local_id:=(p_result->>'invoiceId')::uuid;
 IF NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=local_id AND i.installation_request_id=c.request_id
  AND i.installation_execution_visit_id=ANY(c.visit_ids) AND i.source_type='installation' AND i.status='صادرة'
  AND i.is_without_invoice AND i.invoice_number LIKE 'NOINV-%')
  OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=ANY(c.visit_ids)
  AND (v.status IS DISTINCT FROM 'مؤكدة' OR v.confirmed_at IS NULL))
  OR EXISTS(SELECT 1 FROM public.installation_request_collection co WHERE co.installation_request_id=c.request_id
  AND nullif(btrim(co.invoice_number),'') IS NOT NULL)
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_FINAL_RESULT'; END IF;
 UPDATE petatoe_p0913.correction_cycles SET replacement_local_invoice=local_id WHERE id=c.id;
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='no_invoice';
END $function$
$b0$ THEN RAISE EXCEPTION 'P0932G2_BASELINE';END IF;
IF replace(pg_get_functiondef('petatoe_p0913.prepare_no_invoice_correction(uuid,uuid,text,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $b1$CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_no_invoice_correction(p_request uuid, p_visit uuid, p_remaining text, p_number text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; proof jsonb; r public.installation_requests%ROWTYPE;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released'
  AND replacement_issue IS NULL AND replacement_local_invoice IS NULL) THEN RETURN NULL; END IF;
 IF current_setting('transaction_isolation')<>'read committed'
  OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P09_NO_INVOICE_BUSY'; END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released'
  AND replacement_issue IS NULL AND replacement_local_invoice IS NULL FOR UPDATE;
 IF petatoe_p0913.replacement_scope_p0932f(auth.uid(),p_request,p_visit,c.id) IS NOT TRUE OR petatoe_p0913.no_invoice_allowed_p0932() IS NOT TRUE OR c.visit_ids IS DISTINCT FROM ARRAY[p_visit]
  OR p_remaining IS DISTINCT FROM 'completed' OR nullif(btrim(p_number),'') IS NOT NULL
  OR public.has_screen_permission('salesInvoices','add') IS NOT TRUE
  OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.request_id=p_request AND s.expires_at>clock_timestamp())
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_SCOPE'; END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 IF proof->>'state' IS DISTINCT FROM 'replacement_draft' OR proof->>'cycleId' IS DISTINCT FROM c.id::text
  OR proof->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb
  OR (proof->>'total')::numeric>r.final_amount OR r.final_amount IS NULL
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_PROOF'; END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,auth.uid(),'no_invoice');
 RETURN c.id;
END $function$
$b1$ THEN RAISE EXCEPTION 'P0932G2_BASELINE';END IF;
IF replace(pg_get_functiondef('public.daftra_p0931_confirmation_receipts(uuid,uuid)'::regprocedure),chr(13),'') IS DISTINCT FROM $b2$CREATE OR REPLACE FUNCTION public.daftra_p0931_confirmation_receipts(p_request uuid, p_visit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE mode jsonb; ids uuid[]; co public.installation_request_collection%ROWTYPE;
 rows jsonb; observed bigint; receipts bigint; bad bigint; total numeric; last_amount numeric; last_method text; genesis bigint; reset_id bigint; replacement petatoe_p0913.correction_cycles%ROWTYPE;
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
  IF petatoe_p0913.replacement_scope_p0932f(auth.uid(),p_request,p_visit,replacement.id) IS NOT TRUE
  OR public.has_screen_permission('installationExecution','edit') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE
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
 -- Only the earliest pristine zero INSERT is initialization, not a receipt.
 SELECT e.event_id INTO genesis FROM public.installation_collection_events e
 WHERE e.request_id=p_request AND e.event_id=(SELECT min(z.event_id) FROM public.installation_collection_events z WHERE z.request_id=p_request)
 AND e.change_kind='INSERT' AND e.old_amount IS NULL AND e.new_amount=0
 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id);
 reset_id:=petatoe_p0913.preissue_receipt_floor(p_request);
 IF reset_id>0 THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.preissue_collection_revisions a JOIN public.installation_collection_events e ON e.event_id=a.reset_event
    WHERE a.reset_event=reset_id AND a.request_id=p_request AND a.visit_id=p_visit AND e.request_id=p_request AND e.change_kind='UPDATE' AND e.actor_id=a.actor_id AND e.old_amount=a.old_total AND e.new_amount=0 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
    AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) THEN
    RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
  genesis:=reset_id;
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
$b2$ THEN RAISE EXCEPTION 'P0932G2_BASELINE';END IF;
END $check$;
CREATE FUNCTION petatoe_p0913.replacement_no_invoice_scope_p0932g(p_request uuid,p_visit uuid,p_cycle uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $f$
 SELECT petatoe_p0913.confirmation_scope_p0932(p_request,p_visit) AND petatoe_p0913.no_invoice_allowed_p0932() AND EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.id=p_cycle AND c.request_id=p_request AND p_visit=ANY(c.visit_ids) AND c.state='released' AND c.replacement_issue IS NULL AND c.replacement_local_invoice IS NULL AND petatoe_p0913.actor_visit_scope_p0932c(auth.uid(),p_request,c.visit_ids))
 $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.replacement_no_invoice_scope_p0932g(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION petatoe_p0913.finish_no_invoice_correction(p_cycle uuid, p_result jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; local_id uuid;
BEGIN
 IF p_cycle IS NULL THEN RETURN; END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE id=p_cycle FOR UPDATE;
 IF c.state<>'released' OR petatoe_p0913.replacement_no_invoice_scope_p0932g(c.request_id,c.visit_ids[1],c.id) IS NOT TRUE OR c.replacement_issue IS NOT NULL OR c.replacement_local_invoice IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_tx_permit p WHERE p.tx=pg_current_xact_id() AND p.cycle_id=c.id AND p.actor=auth.uid() AND p.action='no_invoice')
  OR p_result->'withoutInvoice' IS DISTINCT FROM 'true'::jsonb OR p_result->'invoiceNumber' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_FINAL_PROOF'; END IF;
 local_id:=(p_result->>'invoiceId')::uuid;
 IF NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=local_id AND i.installation_request_id=c.request_id
  AND i.installation_execution_visit_id=ANY(c.visit_ids) AND i.source_type='installation' AND i.status='صادرة'
  AND i.is_without_invoice AND i.invoice_number LIKE 'NOINV-%')
  OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=ANY(c.visit_ids)
  AND (v.status IS DISTINCT FROM 'مؤكدة' OR v.confirmed_at IS NULL))
  OR EXISTS(SELECT 1 FROM public.installation_request_collection co WHERE co.installation_request_id=c.request_id
  AND nullif(btrim(co.invoice_number),'') IS NOT NULL)
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_FINAL_RESULT'; END IF;
 UPDATE petatoe_p0913.correction_cycles SET replacement_local_invoice=local_id WHERE id=c.id;
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='no_invoice';
END $function$;
CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_no_invoice_correction(p_request uuid, p_visit uuid, p_remaining text, p_number text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; proof jsonb; r public.installation_requests%ROWTYPE;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released'
  AND replacement_issue IS NULL AND replacement_local_invoice IS NULL) THEN RETURN NULL; END IF;
 IF current_setting('transaction_isolation')<>'read committed'
  OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P09_NO_INVOICE_BUSY'; END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released'
  AND replacement_issue IS NULL AND replacement_local_invoice IS NULL FOR UPDATE;
 IF petatoe_p0913.replacement_no_invoice_scope_p0932g(p_request,p_visit,c.id) IS NOT TRUE OR c.visit_ids IS DISTINCT FROM ARRAY[p_visit]
  OR p_remaining IS DISTINCT FROM 'completed' OR nullif(btrim(p_number),'') IS NOT NULL
  OR public.has_screen_permission('salesInvoices','add') IS NOT TRUE
  OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.request_id=p_request AND s.expires_at>clock_timestamp())
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_SCOPE'; END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 IF proof->>'state' IS DISTINCT FROM 'replacement_draft' OR proof->>'cycleId' IS DISTINCT FROM c.id::text
  OR proof->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb
  OR (proof->>'total')::numeric>r.final_amount OR r.final_amount IS NULL
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_PROOF'; END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,auth.uid(),'no_invoice');
 RETURN c.id;
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0931_confirmation_receipts(p_request uuid, p_visit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE mode jsonb; ids uuid[]; co public.installation_request_collection%ROWTYPE;
 rows jsonb; observed bigint; receipts bigint; bad bigint; total numeric; last_amount numeric; last_method text; genesis bigint; reset_id bigint; replacement petatoe_p0913.correction_cycles%ROWTYPE;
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
 -- Only the earliest pristine zero INSERT is initialization, not a receipt.
 SELECT e.event_id INTO genesis FROM public.installation_collection_events e
 WHERE e.request_id=p_request AND e.event_id=(SELECT min(z.event_id) FROM public.installation_collection_events z WHERE z.request_id=p_request)
 AND e.change_kind='INSERT' AND e.old_amount IS NULL AND e.new_amount=0
 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id);
 reset_id:=petatoe_p0913.preissue_receipt_floor(p_request);
 IF reset_id>0 THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.preissue_collection_revisions a JOIN public.installation_collection_events e ON e.event_id=a.reset_event
    WHERE a.reset_event=reset_id AND a.request_id=p_request AND a.visit_id=p_visit AND e.request_id=p_request AND e.change_kind='UPDATE' AND e.actor_id=a.actor_id AND e.old_amount=a.old_total AND e.new_amount=0 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
    AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) THEN
    RETURN jsonb_build_object('code','P0931_CONFIRMATION_RECEIPTS','state','review_required','rows','[]'::jsonb,'dispatchAllowed',false); END IF;
  genesis:=reset_id;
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
$function$;
DO $test$ BEGIN IF has_function_privilege('authenticated','petatoe_p0913.replacement_no_invoice_scope_p0932g(uuid,uuid,uuid)','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.replacement_no_invoice_scope_p0932g(uuid,uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'P0932G2_ACL';END IF;END $test$;