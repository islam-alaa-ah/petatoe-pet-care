-- CF09 read-only regression. Run as database owner in a separate session; all temporary state rolled back.
BEGIN;
SET LOCAL statement_timeout='25s';
DO $acl$
DECLARE rec record;n int:=0;
BEGIN
 FOR rec IN SELECT p.oid,p.proname,p.prosecdef FROM pg_proc p JOIN pg_namespace ns ON ns.oid=p.pronamespace
 WHERE ns.nspname='petatoe_cf09_private' AND p.proname IN ('get_installation_execution_group_visit_ids','get_installation_execution_visit_quantity_summary','get_installation_execution_group_invoice_financials','get_installation_service_remaining_quantity','installation_request_has_remaining_quantity')
 LOOP
 IF has_function_privilege('authenticated',rec.oid,'EXECUTE') OR has_function_privilege('anon',rec.oid,'EXECUTE') OR NOT has_function_privilege('service_role',rec.oid,'EXECUTE') THEN RAISE EXCEPTION 'CF09_RAW_ACL_MISMATCH';END IF;n:=n+1;
 END LOOP;
 IF n<>5 OR has_function_privilege('authenticated','public.vehicle_treasury_team_for_invoice(uuid)','EXECUTE') OR has_function_privilege('anon','public.vehicle_treasury_team_for_invoice(uuid)','EXECUTE') THEN RAISE EXCEPTION 'CF09_ACL_MISMATCH';END IF;
END $acl$;
CREATE TEMP TABLE cf09_cases ON COMMIT DROP AS
 WITH choices AS (
 SELECT DISTINCT ON (v.installation_team_id,v.status) v.installation_request_id request_id,v.id visit_id,s.request_service_id service_id,v.installation_team_id team_id,v.scheduled_date scheduled_day,v.completed_at
 FROM public.installation_execution_visits v JOIN public.installation_execution_visit_services s ON s.visit_id=v.id
 WHERE v.status IN ('مؤكدة','بانتظار التأكيد') AND s.executed_quantity>0
 ORDER BY v.installation_team_id,v.status,v.completed_at DESC,v.id,s.request_service_id
 ) SELECT *, (SELECT count(*) FROM public.installation_execution_visits v WHERE v.installation_request_id=c.request_id AND v.installation_team_id IS NOT DISTINCT FROM c.team_id AND v.scheduled_date IS NOT DISTINCT FROM c.scheduled_day) group_size,
 ARRAY[
 md5(coalesce(to_jsonb(petatoe_cf09_private.get_installation_execution_group_visit_ids(request_id,visit_id)),'null'::jsonb)::text),
 md5(coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY to_jsonb(z)::text) FROM petatoe_cf09_private.get_installation_execution_visit_quantity_summary(request_id,visit_id) z),'null'::jsonb)::text),
 md5(coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY to_jsonb(z)::text) FROM petatoe_cf09_private.get_installation_execution_group_invoice_financials(request_id,visit_id) z),'null'::jsonb)::text),
 md5(coalesce(to_jsonb(petatoe_cf09_private.get_installation_service_remaining_quantity(request_id,service_id)),'null'::jsonb)::text),
 md5(coalesce(to_jsonb(petatoe_cf09_private.installation_request_has_remaining_quantity(request_id)),'null'::jsonb)::text)] expected
 FROM choices c ORDER BY completed_at DESC LIMIT 6;
GRANT SELECT ON cf09_cases TO authenticated;
DO $matrix$
DECLARE actor record;c record; allow_request boolean;allow_group boolean;allow_completion boolean; allowed int:=0;denied int:=0;actors int:=0; n int:=0; actual jsonb; ok boolean; k integer;
BEGIN
 FOR actor IN SELECT id,role FROM public.user_profiles WHERE is_active ORDER BY id LOOP
  actors:=actors+1;
  PERFORM set_config('request.jwt.claim.sub',actor.id::text,true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  FOR c IN SELECT * FROM pg_temp.cf09_cases LOOP
   n:=n+1;
   SELECT EXISTS(SELECT 1 FROM public.installation_requests r WHERE r.id=c.request_id) INTO allow_request;
   SELECT allow_request AND (public.has_screen_permission('installationSchedule','view') IS TRUE OR public.has_screen_permission('installationExecution','view') IS TRUE OR public.has_screen_permission('installationCompletion','view') IS TRUE)
   AND EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=c.visit_id AND v.installation_request_id=c.request_id)
   AND c.group_size=(SELECT count(*) FROM public.installation_execution_visits v WHERE v.installation_request_id=c.request_id AND v.installation_team_id IS NOT DISTINCT FROM c.team_id AND v.scheduled_date IS NOT DISTINCT FROM c.scheduled_day)
   INTO allow_group;
   allow_completion:=allow_group AND public.has_screen_permission('installationCompletion','view') IS TRUE;
   FOR k IN 0..4 LOOP
    ok:=CASE WHEN k=0 THEN allow_group WHEN k IN (1,2) THEN allow_completion ELSE allow_request END;
    BEGIN
      CASE k
       WHEN 0 THEN SELECT to_jsonb(public.get_installation_execution_group_visit_ids(c.request_id,c.visit_id)) INTO actual;
       WHEN 1 THEN SELECT jsonb_agg(to_jsonb(z) ORDER BY to_jsonb(z)::text) INTO actual FROM public.get_installation_execution_visit_quantity_summary(c.request_id,c.visit_id) z;
       WHEN 2 THEN SELECT jsonb_agg(to_jsonb(z) ORDER BY to_jsonb(z)::text) INTO actual FROM public.get_installation_execution_group_invoice_financials(c.request_id,c.visit_id) z;
       WHEN 3 THEN SELECT to_jsonb(public.get_installation_service_remaining_quantity(c.request_id,c.service_id)) INTO actual;
       WHEN 4 THEN SELECT to_jsonb(public.installation_request_has_remaining_quantity(c.request_id)) INTO actual;
      END CASE;
      IF NOT ok OR md5(coalesce(actual,'null'::jsonb)::text) IS DISTINCT FROM c.expected[k+1] THEN RAISE EXCEPTION 'CF09_MATRIX_MISMATCH role=% function_index=%',actor.role,k;END IF;
      allowed:=allowed+1;
    EXCEPTION WHEN insufficient_privilege THEN
     IF ok THEN RAISE EXCEPTION 'CF09_MATRIX_FALSE_DENIAL role=% function_index=%',actor.role,k; END IF;
     denied:=denied+1;
    END;
   END LOOP;
  END LOOP;
  EXECUTE 'RESET ROLE';
 END LOOP;
 IF n=0 OR allowed=0 OR denied=0 THEN RAISE EXCEPTION 'CF09_COVERAGE_INSUFFICIENT';END IF;
 PERFORM set_config('cf09.matrix',jsonb_build_object('actors',actors,'samples',n,'allowed',allowed,'denied',denied)::text,true);
END $matrix$;
SELECT current_setting('cf09.matrix') matrix;
ROLLBACK;
