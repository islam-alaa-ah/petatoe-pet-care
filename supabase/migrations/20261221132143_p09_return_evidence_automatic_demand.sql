DO $migration$
DECLARE
  fn regprocedure := 'petatoe_p0913.evidence_tick(boolean)'::regprocedure;
  source_def text;
  original text := 'and not exists(select from public.daftra_invoice_issue_requests where status=''awaiting_issue''))';
  replacement text := $predicate$and not exists(select from public.daftra_invoice_issue_requests where status='awaiting_issue')
  and not exists(
    select 1
    from petatoe_p12.finalization_evidence e
    join public.daftra_invoice_issue_requests q on q.id=e.issue and q.status='complete'
    join public.sales_invoices i on i.id=e.local_invoice
    where i.status='صادرة' and not i.is_without_invoice
      and i.invoice_date between date_trunc('month',clock_timestamp() at time zone 'Asia/Riyadh')::date
        and (clock_timestamp() at time zone 'Asia/Riyadh')::date
  ))$predicate$;
BEGIN
  SELECT pg_get_functiondef(fn) INTO STRICT source_def;
  IF (length(source_def)-length(replace(source_def,original,'')))/length(original) <> 1
     OR md5(source_def) <> '2ad45b1e7bf457b18f73eb4788b37c4e' THEN
    RAISE EXCEPTION 'P09_EVIDENCE_TICK_BASELINE_MISMATCH';
  END IF;
  EXECUTE replace(source_def,original,replacement);
  IF (SELECT prosecdef FROM pg_proc WHERE oid=fn)
     OR has_function_privilege('anon',fn,'EXECUTE')
     OR has_function_privilege('authenticated',fn,'EXECUTE')
     OR has_function_privilege('service_role',fn,'EXECUTE') THEN
    RAISE EXCEPTION 'P09_EVIDENCE_TICK_ACL_MISMATCH';
  END IF;
END
$migration$;