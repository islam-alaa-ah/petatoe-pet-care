-- Preserve recorded card payment identity through discount/price edits.
-- The audit row stays intact. Only strictly equivalent labels, with zero financial
-- delta and identical receipt metadata, are non-receipt events.
CREATE FUNCTION petatoe_p0913.card_label_only(e public.installation_collection_events)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $f$
 SELECT coalesce(e.change_kind='UPDATE' AND e.old_amount>0
 AND e.new_amount=e.old_amount AND e.old_method IS DISTINCT FROM e.new_method
 AND e.old_method IN ('بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة')
 AND e.new_method IN ('بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة')
 AND e.old_reference IS NOT DISTINCT FROM e.new_reference
 AND e.old_collected_at IS NOT NULL AND e.old_collected_at IS NOT DISTINCT FROM e.new_collected_at
 AND e.old_collected_by IS NOT NULL AND e.old_collected_by IS NOT DISTINCT FROM e.new_collected_by,false)
$f$;
REVOKE ALL ON FUNCTION petatoe_p0913.card_label_only(public.installation_collection_events) FROM PUBLIC,anon,authenticated,service_role;
DO $patch$
DECLARE d text;
BEGIN
 d:=pg_get_functiondef('public.daftra_p0931_confirmation_receipts(uuid,uuid)'::regprocedure);
 IF md5(d)<>'3ad254b7370e55a967e2eea82bab4e5f' THEN RAISE EXCEPTION 'P09_RECEIPT_BASELINE_CHANGED';END IF;
 d:=replace(d,'SELECT count(*) INTO observed FROM (SELECT 1 FROM public.installation_collection_events WHERE request_id=p_request AND event_id>coalesce(genesis,0) LIMIT 1001) x;',
 'SELECT count(*) INTO observed FROM (SELECT 1 FROM public.installation_collection_events e WHERE e.request_id=p_request AND e.event_id>coalesce(genesis,0) AND NOT (petatoe_p0913.card_label_only(e) AND NOT EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence z WHERE z.event_id=e.event_id)) LIMIT 1001) x;');
 d:=replace(d,'SELECT e.*,lag(e.new_amount,1,0::numeric) OVER(ORDER BY e.event_id) prior',
 'SELECT e.*,lag(e.new_amount,1,0::numeric) OVER(ORDER BY e.event_id) prior,
 lag(e.new_method) OVER(ORDER BY e.event_id) prior_method,
 lag(e.new_reference) OVER(ORDER BY e.event_id) prior_reference,
 lag(e.new_collected_at) OVER(ORDER BY e.event_id) prior_stamp,
 lag(e.new_collected_by) OVER(ORDER BY e.event_id) prior_actor,
 petatoe_p0913.card_label_only(e) label_only');
 d:=replace(d,'WHERE r.event_id IS NULL OR e.change_kind NOT IN',
 'WHERE CASE WHEN e.label_only AND r.event_id IS NULL THEN
 NOT (e.old_amount IS NOT DISTINCT FROM e.prior AND e.old_method IS NOT DISTINCT FROM e.prior_method
 AND e.old_reference IS NOT DISTINCT FROM e.prior_reference AND e.old_collected_at IS NOT DISTINCT FROM e.prior_stamp
 AND e.old_collected_by IS NOT DISTINCT FROM e.prior_actor)
 ELSE r.event_id IS NULL OR e.change_kind NOT IN');
 d:=replace(d,'AND o.result->''amountCollected''=to_jsonb(e.new_amount) AND o.result->>''paymentMethod''=r.payment_method);',
 'AND o.result->''amountCollected''=to_jsonb(e.new_amount) AND o.result->>''paymentMethod''=r.payment_method) END;');
 IF position('e.label_only AND r.event_id IS NULL' in d)=0 OR position('r.payment_method) END;' in d)=0 OR position('petatoe_p0913.card_label_only(e) AND NOT EXISTS' in d)=0 THEN RAISE EXCEPTION 'P09_RECEIPT_PATCH_ANCHOR';END IF;
 EXECUTE d;
 d:=pg_get_functiondef('public.update_installation_completion_workspace(uuid,uuid,jsonb,numeric,jsonb)'::regprocedure);
 IF md5(d)<>'ef213667b4578ee730754cb87769a56c' THEN RAISE EXCEPTION 'P09_WORKSPACE_BASELINE_CHANGED';END IF;
 d:=replace(d,'  v_was_fully_collected:=v_previous_status=',
 '  -- Do not turn an alias-only card label into a new collection audit event.
  IF NOT v_receipt_corrected AND v_amount=v_previous_amount AND v_previous_amount>0
   AND v_payment IN (''بطاقة'',''شبكة'',''بطاقة / شبكة'',''بطاقة/شبكة'')
   AND EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request_id) THEN
   SELECT payment_method INTO v_preserved_method FROM public.installation_request_collection WHERE installation_request_id=p_request_id FOR UPDATE;
   IF v_preserved_method IN (''بطاقة'',''شبكة'',''بطاقة / شبكة'',''بطاقة/شبكة'') THEN v_payment:=v_preserved_method;END IF;
  END IF;
  v_was_fully_collected:=v_previous_status=');
 IF position('Do not turn an alias-only card label' in d)=0 THEN RAISE EXCEPTION 'P09_WORKSPACE_PATCH_ANCHOR';END IF;
 EXECUTE d;
END $patch$;
