DO $patch$
DECLARE f regprocedure; d text; e text;
BEGIN
 f:='public.update_installation_completion_workspace(uuid,uuid,jsonb,numeric,jsonb)'::regprocedure;
 SELECT pg_get_functiondef(f) INTO d;
 IF md5(d)<>'5e9fe3229999008f9e360c67c47619e0' THEN RAISE EXCEPTION 'P09_PREISSUE_WORKSPACE_BASELINE_HOLD';END IF;
 d:=replace(d,chr(13)||chr(10),chr(10));
 d:=replace(d,'  v_was_fully_collected boolean:=false;','  v_was_fully_collected boolean:=false;
  v_receipt_corrected boolean:=false; v_preserved_method text;');
 d:=replace(d,'  select * into r
  from public.installation_requests','  v_receipt_corrected:=petatoe_p0913.preissue_receipt_floor(p_request_id)>0 AND NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=p_request_id);
  IF v_receipt_corrected THEN
    PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
    IF NOT pg_try_advisory_xact_lock(hashtextextended(''p090607b:request:''||p_request_id::text,0)) THEN RAISE EXCEPTION ''P09_PREISSUE_BUSY''; END IF;
  END IF;
  select * into r
  from public.installation_requests');
 d:=replace(d,'  v_was_fully_collected:=v_previous_status','  IF v_receipt_corrected THEN
    SELECT payment_method INTO STRICT v_preserved_method FROM public.installation_request_collection WHERE installation_request_id=p_request_id FOR UPDATE;
    IF v_amount IS DISTINCT FROM v_previous_amount OR v_invoice_number IS NOT NULL OR
     (CASE WHEN v_payment IN (''بطاقة'',''شبكة'',''بطاقة/شبكة'') THEN ''بطاقة / شبكة'' WHEN v_payment=''تحويل'' THEN ''تحويل بنكي'' ELSE v_payment END)
      IS DISTINCT FROM
     (CASE WHEN v_preserved_method IN (''بطاقة'',''شبكة'',''بطاقة/شبكة'') THEN ''بطاقة / شبكة'' WHEN v_preserved_method=''تحويل'' THEN ''تحويل بنكي'' ELSE v_preserved_method END)
    THEN RAISE EXCEPTION ''P09_PREISSUE_USE_CORRECTION_RPC''; END IF;
    v_payment:=v_preserved_method;
  END IF;
  v_was_fully_collected:=v_previous_status');
 d:=replace(d,'  if v_was_fully_collected
','  if not v_receipt_corrected and v_was_fully_collected
');
 IF d NOT LIKE '%P09_PREISSUE_USE_CORRECTION_RPC%' OR d NOT LIKE '%if not v_receipt_corrected and v_was_fully_collected%' THEN RAISE EXCEPTION 'P09_PREISSUE_WORKSPACE_PATCH_HOLD';END IF;
 EXECUTE d;
 f:='petatoe_p0913.prepare_general_issue_request(uuid,uuid,uuid[],bigint,text,jsonb,text,jsonb,text,text)'::regprocedure;
 SELECT pg_get_functiondef(f) INTO e;
 IF md5(e)<>'e9076f356849d8c69a090645a9680e24' THEN RAISE EXCEPTION 'P09_PREISSUE_HANDOFF_BASELINE_HOLD';END IF;
 e:=replace(e,'expanded_issue_date date; op_key','expanded_issue_date date; corrected_proof jsonb; op_key');
 e:=replace(e,' IF petatoe_p0913.preissue_receipt_floor(p_request)>0 AND expanded_issue_date IS NULL THEN RAISE EXCEPTION ''P09_PREISSUE_V4_REQUIRED'';END IF;',' IF petatoe_p0913.preissue_receipt_floor(p_request)>0 AND petatoe_p0913.correction_open_cycle(p_request) IS NULL THEN
  IF expanded_issue_date IS NULL THEN RAISE EXCEPTION ''P09_PREISSUE_V4_REQUIRED'';END IF;
  corrected_proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
  IF coalesce(corrected_proof->>''state'','''') NOT IN (''verified'',''uncollected'') OR NOT EXISTS(SELECT 1 FROM public.installation_request_collection c WHERE c.installation_request_id=p_request AND c.amount_collected=(corrected_proof->>''total'')::numeric) THEN RAISE EXCEPTION ''P09_PREISSUE_FINAL_HISTORY_HOLD'';END IF;
 END IF;');
 IF e NOT LIKE '%P09_PREISSUE_FINAL_HISTORY_HOLD%' THEN RAISE EXCEPTION 'P09_PREISSUE_HANDOFF_PATCH_HOLD';END IF;EXECUTE e;
END $patch$;