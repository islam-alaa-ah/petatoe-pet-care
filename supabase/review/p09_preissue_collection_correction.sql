-- Atomic pre-invoice receipt correction; immutable original events/evidence are retained.
DO $pre$
BEGIN
 IF to_regclass('petatoe_p0913.preissue_collection_revisions') IS NOT NULL
 OR md5(pg_get_functiondef('public.daftra_p0931_confirmation_receipts(uuid,uuid)'::regprocedure))<>'cf5fc5aa50df7f919e8b039bfc18c575'
 OR md5(pg_get_functiondef('petatoe_p0913.correction_receipt_floor(uuid)'::regprocedure))<>'413d35db46339db3ad235d51a3f3b40d'
 OR md5(pg_get_functiondef('petatoe_p0913.controlled_candidate(uuid,uuid,jsonb)'::regprocedure))<>'6e5808e9d851be2b0c7a91bf9716e56c'
 OR md5(pg_get_functiondef('petatoe_p0913.fixed_discount_candidate(uuid,uuid,jsonb,date)'::regprocedure))<>'623eb790b5fd9cf5047681e66002370f'
 OR md5(pg_get_functiondef('petatoe_p0913.prepare_general_issue_request(uuid,uuid,uuid[],bigint,text,jsonb,text,jsonb,text,text)'::regprocedure))<>'ac9164f14d477ad8a1de0419c601c5bf'
 THEN RAISE EXCEPTION 'P09_PREISSUE_BASELINE_HOLD'; END IF;
END $pre$;
CREATE TABLE petatoe_p0913.preissue_collection_revisions(
 batch_id uuid PRIMARY KEY, request_id uuid NOT NULL, visit_id uuid NOT NULL, actor_id uuid NOT NULL,
 reset_event bigint NOT NULL UNIQUE REFERENCES public.installation_collection_events(event_id),
 target_event bigint NOT NULL REFERENCES public.installation_collection_receipt_evidence(event_id),
 old_total numeric NOT NULL CHECK(old_total>0), new_total numeric NOT NULL CHECK(new_total>=0),
 old_amount numeric NOT NULL CHECK(old_amount>0), new_amount numeric NOT NULL CHECK(new_amount>=0),
 previous_proof jsonb NOT NULL, expected_hash text NOT NULL CHECK(expected_hash ~ '^[a-f0-9]{64}$'),
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 3 AND 500),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(new_total=old_total-old_amount+new_amount), CHECK(old_amount<>new_amount)
);
CREATE INDEX preissue_collection_revisions_request_idx ON petatoe_p0913.preissue_collection_revisions(request_id,reset_event DESC);
ALTER TABLE petatoe_p0913.preissue_collection_revisions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.preissue_collection_revisions FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.preissue_receipt_floor(p_request uuid) RETURNS bigint LANGUAGE sql STABLE SET search_path TO '' AS $f$
 SELECT coalesce(max(reset_event),0::bigint) FROM petatoe_p0913.preissue_collection_revisions WHERE request_id=p_request
$f$;
REVOKE ALL ON FUNCTION petatoe_p0913.preissue_receipt_floor(uuid) FROM PUBLIC,anon,authenticated,service_role;
DO $patch$
DECLARE d text; f regprocedure;
BEGIN
 f:='petatoe_p0913.correction_receipt_floor(uuid)'::regprocedure;
 SELECT pg_get_functiondef(f) INTO d;
 d:=replace(d,'SELECT coalesce((SELECT','SELECT greatest(petatoe_p0913.preissue_receipt_floor(p_request),coalesce((SELECT');
 d:=replace(d,'LIMIT 1),0::bigint)','LIMIT 1),0::bigint))');
 IF d NOT LIKE '%greatest(petatoe_p0913.preissue_receipt_floor%' THEN RAISE EXCEPTION 'P09_FLOOR_PATCH_HOLD';END IF;EXECUTE d;
 f:='public.daftra_p0931_confirmation_receipts(uuid,uuid)'::regprocedure;
 SELECT pg_get_functiondef(f) INTO d;
 d:=replace(d,'genesis bigint;','genesis bigint; reset_id bigint;');
 d:=replace(d,' SELECT count(*) INTO observed FROM',' reset_id:=petatoe_p0913.preissue_receipt_floor(p_request);
 IF reset_id>0 THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.preissue_collection_revisions a JOIN public.installation_collection_events e ON e.event_id=a.reset_event
    WHERE a.reset_event=reset_id AND a.request_id=p_request AND a.visit_id=p_visit AND e.request_id=p_request AND e.change_kind=''UPDATE'' AND e.actor_id=a.actor_id AND e.old_amount=a.old_total AND e.new_amount=0 AND e.new_method IS NULL AND e.new_reference IS NULL AND e.new_collected_at IS NULL AND e.new_collected_by IS NULL
    AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) THEN
    RETURN jsonb_build_object(''code'',''P0931_CONFIRMATION_RECEIPTS'',''state'',''review_required'',''rows'',''[]''::jsonb,''dispatchAllowed'',false); END IF;
  genesis:=reset_id;
 END IF;
 SELECT count(*) INTO observed FROM');
 d:=replace(d,'event_id IS DISTINCT FROM genesis','event_id>coalesce(genesis,0)');
 d:=replace(d,'FROM public.installation_collection_receipt_evidence WHERE request_id=p_request LIMIT 21','FROM public.installation_collection_receipt_evidence WHERE request_id=p_request AND event_id>coalesce(genesis,0) LIMIT 21');
 d:=replace(d,'WHERE r.request_id=p_request;','WHERE r.request_id=p_request AND r.event_id>coalesce(genesis,0);');
 IF d NOT LIKE '%genesis:=reset_id%' OR d NOT LIKE '%r.event_id>coalesce(genesis,0)%' THEN RAISE EXCEPTION 'P09_READ_PATCH_HOLD';END IF;EXECUTE d;
 f:='petatoe_p0913.controlled_candidate(uuid,uuid,jsonb)'::regprocedure;
 SELECT pg_get_functiondef(f) INTO d;
 d:=replace(d,' IF petatoe_p0913.multi_service_candidate',' IF petatoe_p0913.preissue_receipt_floor(p_request)>0 THEN RETURN petatoe_p0913.expanded_dispatch_active((SELECT revision FROM public.daftra_integration_settings WHERE singleton)) AND day IS NOT NULL AND day<=(statement_timestamp() AT TIME ZONE ''Asia/Riyadh'')::date AND date_trunc(''month'',day::timestamp)=date_trunc(''month'',statement_timestamp() AT TIME ZONE ''Asia/Riyadh'') AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day);END IF;
 IF petatoe_p0913.multi_service_candidate');
 IF d NOT LIKE '%preissue_receipt_floor(p_request)>0%' THEN RAISE EXCEPTION 'P09_CANDIDATE_PATCH_HOLD';END IF;EXECUTE d;
 f:='petatoe_p0913.fixed_discount_candidate(uuid,uuid,jsonb,date)'::regprocedure;
 SELECT pg_get_functiondef(f) INTO d;
 d:=replace(d,'BEGIN
 IF jsonb_typeof(p_lines)','BEGIN
 IF petatoe_p0913.preissue_receipt_floor(p_request)>0 THEN RETURN false;END IF;
 IF jsonb_typeof(p_lines)');
 IF d NOT LIKE '%preissue_receipt_floor(p_request)>0%' THEN RAISE EXCEPTION 'P09_FIXED_PATCH_HOLD';END IF;EXECUTE d;
 f:='petatoe_p0913.prepare_general_issue_request(uuid,uuid,uuid[],bigint,text,jsonb,text,jsonb,text,text)'::regprocedure;
 SELECT pg_get_functiondef(f) INTO d;
 d:=replace(d,' IF petatoe_p0913.correction_active_finance(p_request) THEN',' IF petatoe_p0913.preissue_receipt_floor(p_request)>0 AND expanded_issue_date IS NULL THEN RAISE EXCEPTION ''P09_PREISSUE_V4_REQUIRED'';END IF;
 IF petatoe_p0913.correction_active_finance(p_request) THEN');
 IF d NOT LIKE '%P09_PREISSUE_V4_REQUIRED%' THEN RAISE EXCEPTION 'P09_HANDOFF_PATCH_HOLD';END IF;EXECUTE d;
END $patch$;
CREATE FUNCTION public.daftra_p0931_correct_confirmation_receipt(
 p_request uuid,p_visit uuid,p_revision bigint,p_generation bigint,p_batch uuid,p_expected_events jsonb,
 p_expected_total numeric,p_target_event bigint,p_new_amount numeric,p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
 uid uuid:=auth.uid(); m jsonb; proof jsonb; actual_events jsonb; row_data jsonb; target jsonb; prior petatoe_p0913.preissue_collection_revisions%ROWTYPE;
 r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; co public.installation_request_collection%ROWTYPE;
 old_total numeric; new_total numeric; amt numeric; running numeric:=0; method text; ref text; stamp timestamptz; key text; ph text; digest text; boundary bigint; ev bigint; n bigint; idx int:=0; expected_rows jsonb:='[]'; day date; reason_text text:=btrim(coalesce(p_reason,''));
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=uid AND is_active AND role='super_admin')
 OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE OR public.has_screen_permission('installationExecution','edit') IS NOT TRUE
 OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE THEN RAISE EXCEPTION 'P09_PREISSUE_DENIED' USING ERRCODE='42501';END IF;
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
 SELECT * INTO prior FROM petatoe_p0913.preissue_collection_revisions WHERE batch_id=p_batch;
 IF FOUND THEN
  IF prior.request_id<>p_request OR prior.visit_id<>p_visit OR prior.actor_id<>uid OR prior.expected_hash<>digest
    OR petatoe_p0913.preissue_receipt_floor(p_request)<>prior.reset_event THEN RAISE EXCEPTION 'P09_PREISSUE_REPLAY_HOLD';END IF;
  proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
  IF proof->>'state' NOT IN ('verified','uncollected') OR (proof->>'total')::numeric IS DISTINCT FROM prior.new_total THEN RAISE EXCEPTION 'P09_PREISSUE_REPLAY_READ_HOLD';END IF;
  RETURN proof||jsonb_build_object('batchId',p_batch,'replay',true);
 END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 IF proof->>'state' IS DISTINCT FROM 'verified' OR (proof->>'total')::numeric IS DISTINCT FROM p_expected_total OR co.amount_collected IS DISTINCT FROM p_expected_total THEN RAISE EXCEPTION 'P09_PREISSUE_HISTORY_HOLD';END IF;
 SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY ord),'[]'::jsonb) INTO actual_events FROM jsonb_array_elements(proof->'rows') WITH ORDINALITY z(x,ord);
 IF actual_events IS DISTINCT FROM p_expected_events THEN RAISE EXCEPTION 'P09_PREISSUE_HISTORY_HOLD';END IF;
 SELECT x INTO STRICT target FROM jsonb_array_elements(proof->'rows') x WHERE x->>'eventId'=p_target_event::text;
 old_total:=p_expected_total;new_total:=old_total-(target->>'amount')::numeric+p_new_amount;
 IF p_new_amount=(target->>'amount')::numeric OR r.final_amount IS NULL OR new_total<0 OR new_total>r.final_amount THEN RAISE EXCEPTION 'P09_PREISSUE_AMOUNT_HOLD';END IF;
 FOR row_data IN SELECT value FROM jsonb_array_elements(proof->'rows') LOOP
  stamp:=(row_data->>'collectedAt')::timestamptz;
  IF stamp IS NULL OR (stamp AT TIME ZONE 'Asia/Riyadh')::date<day OR stamp>clock_timestamp() THEN RAISE EXCEPTION 'P09_PREISSUE_RECEIPT_DATE_HOLD';END IF;
 END LOOP;
 SELECT coalesce(max(event_id),0) INTO boundary FROM public.installation_collection_events WHERE request_id=p_request;
 UPDATE public.installation_request_collection SET amount_collected=0,collection_status='غير محصل',payment_method=NULL,collection_reference=NULL,collected_at=NULL,collected_by=NULL,updated_at=clock_timestamp() WHERE installation_request_id=p_request;
 SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND event_id>boundary AND transaction_id=pg_current_xact_id() AND change_kind='UPDATE' AND old_amount=old_total AND new_amount=0 AND actor_id=uid AND new_method IS NULL AND new_reference IS NULL AND new_collected_at IS NULL AND new_collected_by IS NULL;
 IF n<>1 THEN RAISE EXCEPTION 'P09_PREISSUE_RESET_CAPTURE_HOLD';END IF;
 INSERT INTO petatoe_p0913.preissue_collection_revisions(batch_id,request_id,visit_id,actor_id,reset_event,target_event,old_total,new_total,old_amount,new_amount,previous_proof,expected_hash,reason)
 VALUES(p_batch,p_request,p_visit,uid,ev,p_target_event,old_total,new_total,(target->>'amount')::numeric,p_new_amount,proof,digest,reason_text);
 boundary:=ev;
 FOR row_data IN SELECT value FROM jsonb_array_elements(proof->'rows') LOOP
  amt:=CASE WHEN row_data->>'eventId'=p_target_event::text THEN p_new_amount ELSE (row_data->>'amount')::numeric END;
  IF amt=0 THEN CONTINUE;END IF;
  idx:=idx+1;method:=row_data->>'method';ref:=row_data->>'reference';stamp:=(row_data->>'collectedAt')::timestamptz;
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
 IF running<>new_total OR proof->>'state' IS DISTINCT FROM (CASE WHEN new_total=0 THEN 'uncollected' ELSE 'verified' END) OR (proof->>'total')::numeric IS DISTINCT FROM new_total OR proof->'rows' IS DISTINCT FROM expected_rows THEN RAISE EXCEPTION 'P09_PREISSUE_FINAL_READ_HOLD';END IF;
 RETURN proof||jsonb_build_object('batchId',p_batch,'replay',false);
END $f$;
REVOKE ALL ON FUNCTION public.daftra_p0931_correct_confirmation_receipt(uuid,uuid,bigint,bigint,uuid,jsonb,numeric,bigint,numeric,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0931_correct_confirmation_receipt(uuid,uuid,bigint,bigint,uuid,jsonb,numeric,bigint,numeric,text) TO authenticated;
