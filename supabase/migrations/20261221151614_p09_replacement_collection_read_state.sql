-- Expose a distinct, verified replacement-collection draft only after full release.
DO $patch$
DECLARE f regprocedure:='public.daftra_p0931_confirmation_receipts(uuid,uuid)'::regprocedure; d text;
BEGIN
 SELECT pg_get_functiondef(f) INTO d;
 IF md5(d)<>'7dad1ce9a5a89b0e826b820642b54af5' THEN RAISE EXCEPTION 'P09_REPLACEMENT_READ_BASELINE_HOLD';END IF;
 d:=replace(d,'genesis bigint; reset_id bigint;','genesis bigint; reset_id bigint; replacement petatoe_p0913.correction_cycles%ROWTYPE;');
 d:=replace(d,' SELECT * INTO co FROM public.installation_request_collection WHERE installation_request_id=p_request;',
 ' SELECT * INTO co FROM public.installation_request_collection WHERE installation_request_id=p_request;
 SELECT * INTO replacement FROM petatoe_p0913.correction_cycles c WHERE c.request_id=p_request AND c.state=''released'' AND c.replacement_issue IS NULL;
 IF FOUND THEN
  IF replacement.actor IS DISTINCT FROM auth.uid() OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=auth.uid() AND u.is_active AND u.role=''super_admin'')
  OR public.has_screen_permission(''installationExecution'',''edit'') IS NOT TRUE OR public.has_screen_permission(''daftraIssueInvoice'',''add'') IS NOT TRUE
  OR replacement.visit_ids IS DISTINCT FROM ARRAY[p_visit] OR replacement.dispatch_claimed_at IS NULL OR replacement.release_at IS NULL OR replacement.receipt_boundary IS NULL
  OR replacement.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(replacement.origin::text,''UTF8'')),''hex'')
  OR replacement.remote_refund IS NULL OR replacement.refund_journal IS NULL OR replacement.financial_verified_at IS NULL
  OR (SELECT count(*) FROM petatoe_p0913.correction_receipts c WHERE c.cycle_id=replacement.id AND c.reverse_payment IS NOT NULL AND c.reverse_journal IS NOT NULL)<>replacement.receipt_count
  OR NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=replacement.original_invoice AND i.status=''ملغاة'' AND i.installation_request_id=p_request)
  OR petatoe_p0913.correction_active_finance(p_request)
  OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request AND e.event_id>replacement.receipt_boundary)
  OR EXISTS(SELECT 1 FROM public.p10_contract_sessions s WHERE s.request_id=p_request)
  OR co.amount_collected IS NULL OR co.amount_collected>999999999999.99 OR co.amount_collected<0 OR co.amount_collected<>round(co.amount_collected,2) OR nullif(btrim(co.invoice_number),'''') IS NOT NULL
  OR (co.amount_collected>0 AND coalesce(co.payment_method,'''') NOT IN (''نقدي'',''تحويل بنكي'',''بطاقة'',''بطاقة / شبكة''))
  THEN RETURN jsonb_build_object(''code'',''P0931_CONFIRMATION_RECEIPTS'',''state'',''review_required'',''rows'',''[]''::jsonb,''dispatchAllowed'',false);END IF;
  RETURN jsonb_build_object(''code'',''P0931_CONFIRMATION_RECEIPTS'',''state'',''replacement_draft'',''rows'',''[]''::jsonb,''total'',to_char(co.amount_collected,''FM999999999999990.00''),''method'',co.payment_method,''cycleId'',replacement.id,''dispatchAllowed'',false);
 END IF;');
 IF d NOT LIKE '%replacement_draft%' THEN RAISE EXCEPTION 'P09_REPLACEMENT_READ_PATCH_HOLD';END IF;
 EXECUTE d;
END $patch$;