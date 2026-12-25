-- Inclusive VAT: derive both tax and net from the approved gross, never from rounded net.
DO $migration$
DECLARE f regprocedure:='petatoe_p0913.p10_collection_plan_original(uuid,uuid,uuid,uuid[],jsonb,text)'::regprocedure; src text; amended text;
 old_pred constant text:='gross-net<>round(net*.15,2)';
 new_pred constant text:='gross-net<>round(gross*15/115,2)';
BEGIN
 src:=pg_get_functiondef(f);
 IF md5(src)<>'7c999b6c8a324440474723350b19e541' OR (length(src)-length(replace(src,old_pred,'')))<>length(old_pred) THEN RAISE EXCEPTION 'P0933D_INCLUSIVE_VAT_SOURCE_DRIFT';END IF;
 amended:=replace(src,old_pred,new_pred);
 EXECUTE amended;
 IF pg_get_functiondef(f) IS DISTINCT FROM amended THEN RAISE EXCEPTION 'P0933D_INCLUSIVE_VAT_SOURCE_MISMATCH';END IF;
END $migration$;
