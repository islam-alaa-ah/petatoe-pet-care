-- P09.33D: reuse the ordinary invoice date policy for pre-issue receipt changes.
DO $guard$
DECLARE f record; old_anchor text; new_anchor text; updated text; old_acl aclitem[];
BEGIN
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'RECEIPT_ROLLOVER_ACTIVE_OPERATION_HOLD'; END IF;
 FOR f IN SELECT p.oid,p.proname,p.proacl,pg_get_functiondef(p.oid) AS definition FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('daftra_p0931_correct_confirmation_receipt','daftra_p0931_append_confirmation_receipts') LOOP
  IF f.proname='daftra_p0931_correct_confirmation_receipt' THEN
   IF md5(f.definition)<>'d9de5bea5636ed02b16d096e81e9a45b' THEN RAISE EXCEPTION 'RECEIPT_ROLLOVER_BASELINE_CHANGED: %',f.proname; END IF;
   old_anchor:=$a$date_trunc('month',day::timestamp)<>date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh')$a$;
   new_anchor:=$a$petatoe_p0913.ordinary_invoice_day_allowed(p_request,day,(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) IS NOT TRUE$a$;
  ELSE
   IF md5(f.definition)<>'493793715e13ff77e9146c88f2f8e202' THEN RAISE EXCEPTION 'RECEIPT_ROLLOVER_BASELINE_CHANGED: %',f.proname; END IF;
   old_anchor:=$a$date_trunc('month',v.completed_at AT TIME ZONE 'Asia/Riyadh')<>date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh')$a$;
   new_anchor:=$a$petatoe_p0913.ordinary_invoice_day_allowed(p_request,(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date,(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date) IS NOT TRUE$a$;
  END IF;
  IF (length(f.definition)-length(replace(f.definition,old_anchor,'')))/length(old_anchor)<>1 THEN RAISE EXCEPTION 'RECEIPT_ROLLOVER_ANCHOR_HOLD: %',f.proname; END IF;
  updated:=replace(f.definition,old_anchor,new_anchor);
  old_acl:=f.proacl;
  EXECUTE updated;
  IF (SELECT proacl FROM pg_proc WHERE oid=f.oid) IS DISTINCT FROM old_acl OR (SELECT pg_get_functiondef(f.oid)) IS DISTINCT FROM updated THEN RAISE EXCEPTION 'RECEIPT_ROLLOVER_READBACK_HOLD: %',f.proname; END IF;
 END LOOP;
 IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('daftra_p0931_correct_confirmation_receipt','daftra_p0931_append_confirmation_receipts') AND p.prosrc LIKE '%ordinary_invoice_day_allowed%')<>2 THEN RAISE EXCEPTION 'RECEIPT_ROLLOVER_COVERAGE_HOLD'; END IF;
END $guard$;
