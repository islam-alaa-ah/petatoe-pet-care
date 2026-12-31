BEGIN;
DO $test$ DECLARE x record; BEGIN
 FOR x IN SELECT * FROM (VALUES ('2026-12-31'::date,'2027-01-01'::date,true),('2027-01-31','2027-02-01',true),('2028-02-29','2028-03-01',true),('2027-02-28','2027-03-01',true),('2026-12-01','2026-12-31',true),('2026-12-30','2027-01-01',false),('2026-12-31','2027-01-02',false),('2027-01-02','2027-01-01',false),('2026-11-30','2027-01-01',false)) AS v(executed,issued,expected) LOOP
 IF petatoe_p0913.ordinary_invoice_day_allowed('00000000-0000-4000-8000-000000000001',x.executed,x.issued) IS DISTINCT FROM x.expected THEN RAISE EXCEPTION 'ROLLOVER_DATE_MATRIX %',x; END IF;
 END LOOP;
 IF petatoe_p0913.ordinary_invoice_day_allowed(NULL,'2026-12-31','2027-01-01') OR petatoe_p0913.ordinary_invoice_day_allowed('00000000-0000-4000-8000-000000000001',NULL,'2027-01-01') THEN RAISE EXCEPTION 'ROLLOVER_NULL_HOLD';END IF;
 IF has_function_privilege('anon','petatoe_p0913.ordinary_invoice_day_allowed(uuid,date,date)','EXECUTE') OR has_function_privilege('authenticated','petatoe_p0913.ordinary_invoice_day_allowed(uuid,date,date)','EXECUTE') OR has_function_privilege('service_role','petatoe_p0913.ordinary_invoice_day_allowed(uuid,date,date)','EXECUTE') THEN RAISE EXCEPTION 'ROLLOVER_ACL'; END IF;
END $test$;
SELECT 'ROLLOVER_SQL_DATE_MATRIX_PASS' result;
ROLLBACK;
