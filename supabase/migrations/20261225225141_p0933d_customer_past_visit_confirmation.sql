-- P09.33D: allow customer preparation for a completed, unconfirmed past visit.
-- Do not alter permission, identity, coverage, duplicate, financial-state or recovery gates.
DO $migration$
DECLARE r record; f regprocedure; src text; amended text;
 old_pred constant text := '(completed_at AT TIME ZONE ''Asia/Riyadh'')::date=(clock_timestamp() AT TIME ZONE ''Asia/Riyadh'')::date';
 new_pred constant text := 'completed_at<=clock_timestamp()';
BEGIN
 FOR r IN SELECT * FROM (VALUES
 ('public.daftra_p0925_customer_match_commit(uuid,text,uuid,uuid,uuid,text,integer,jsonb)','7bbe843db1ca9d214179afe943823291'),
 ('public.daftra_p0925_customer_create_step(uuid,text,uuid,uuid,uuid,text,integer,text,jsonb)','a30fb0d5438051b9ae71c64855155391'),
 ('petatoe_p0913.customer_operation_step_direct(uuid,text,text,bigint,jsonb)','f089ffb74e32ae375e5915b889b9ab46')
 ) AS v(signature,expected_hash)
 LOOP
  f:=to_regprocedure(r.signature);
  IF f IS NULL THEN RAISE EXCEPTION 'P0933D_CUSTOMER_FUNCTION_MISSING'; END IF;
  src:=pg_get_functiondef(f);
  IF md5(src)<>r.expected_hash OR (length(src)-length(replace(src,old_pred,'')))<>length(old_pred) THEN RAISE EXCEPTION 'P0933D_CUSTOMER_SOURCE_DRIFT: %',r.signature; END IF;
  amended:=replace(src,old_pred,new_pred);
  EXECUTE amended;
  IF pg_get_functiondef(f) IS DISTINCT FROM amended THEN RAISE EXCEPTION 'P0933D_CUSTOMER_SOURCE_MISMATCH'; END IF;
 END LOOP;
END $migration$;
