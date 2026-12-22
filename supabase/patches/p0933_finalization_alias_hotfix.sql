-- Avoid collisions between audit table aliases and a sales_invoices row variable.
DO $migration$
DECLARE
  fn regprocedure;
  definition text;
  definition_before text;
  definition_after text;
BEGIN
  FOR fn, definition_before, definition_after IN
    SELECT * FROM (VALUES
      ('petatoe_p0913.finalize_verified_collection(uuid,uuid,uuid,bigint,text,bigint,text,bigint,bigint,bigint,jsonb)'::regprocedure, 'b10919c08a26edc59906d14879098a6b', 'c8c18566ed6782c0a20fe7dd0615e2a4'),
      ('petatoe_p0913.finalize_verified_paid_service(uuid,uuid,uuid,bigint,text,bigint,text,bigint,bigint,bigint,jsonb)'::regprocedure, '2821d51c660d6dcb9e2734e714ef762a', 'a872a1721a2784062b630b5c5be017c7')
    ) AS expected(fn, definition_before, definition_after)
  LOOP
    definition := pg_get_functiondef(fn);
    IF md5(definition) IS DISTINCT FROM definition_before THEN
      RAISE EXCEPTION 'P0933_FINALIZE_BASELINE_CHANGED: %', fn;
    END IF;

    definition := replace(definition,
      $old$public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=0 AND a.event='reserved' AND a.fingerprint=l.fingerprint AND a.actor_id=l.actor_id$old$,
      $new$public.daftra_p0906_operation_audit audit_row WHERE audit_row.operation_id=l.id AND audit_row.revision=0 AND audit_row.event='reserved' AND audit_row.fingerprint=l.fingerprint AND audit_row.actor_id=l.actor_id$new$);
    definition := replace(definition,
      $old$public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id AND a.revision=1 AND a.event='sent_unknown' AND a.actor_id=c.actor_id AND a.fingerprint=l.fingerprint$old$,
      $new$public.daftra_p0906_operation_audit audit_row WHERE audit_row.operation_id=l.id AND audit_row.revision=1 AND audit_row.event='sent_unknown' AND audit_row.actor_id=c.actor_id AND audit_row.fingerprint=l.fingerprint$new$);
    IF md5(definition) IS DISTINCT FROM definition_after THEN
      RAISE EXCEPTION 'P0933_FINALIZE_UNEXPECTED_PATCH: %', fn;
    END IF;
    EXECUTE definition;
  END LOOP;
END $migration$;
