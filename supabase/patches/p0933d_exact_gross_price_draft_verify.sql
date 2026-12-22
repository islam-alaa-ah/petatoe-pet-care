-- Run the complete regression in a transaction that is always rolled back.
BEGIN;
DO $check$
DECLARE
  fixture record;
  before_state jsonb;
  saved jsonb;
  readback jsonb;
  prices jsonb;
  fail_reason text;
BEGIN
  SELECT v.id AS visit_id, v.installation_request_id AS request_id, u.id AS actor
    INTO STRICT fixture
  FROM public.installation_execution_visits v
  CROSS JOIN public.user_profiles u
  WHERE v.status IN ('مجدولة','بانتظار التأكيد') AND u.is_active
    AND petatoe_p0913.invoice_visit_p0932c(u.id,v.installation_request_id,v.id)
    AND EXISTS(SELECT 1 FROM public.installation_request_services s WHERE s.installation_request_id=v.installation_request_id)
    AND NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE v.id=ANY(q.visit_ids))
    AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.exact_gross_price_drafts d WHERE d.visit_id=v.id)
  ORDER BY v.status='بانتظار التأكيد' DESC, v.id, u.id
  LIMIT 1;
  UPDATE public.installation_execution_visits SET status='بانتظار التأكيد', collection_at=coalesce(collection_at,clock_timestamp()) WHERE id=fixture.visit_id;
  PERFORM set_config('request.jwt.claim.sub',fixture.actor::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',fixture.actor)::text,true);
  IF has_function_privilege('anon','public.daftra_p0933d_exact_price_draft(uuid,uuid,jsonb,bigint,text)','execute')
     OR has_table_privilege('authenticated','petatoe_p0913.exact_gross_price_drafts','select') THEN
    RAISE EXCEPTION 'DRAFT_GRANTS_FAILED';
  END IF;
  before_state:=public.daftra_p0933d_exact_price_draft(fixture.request_id,fixture.visit_id);
  IF (before_state @> '{"status":"ready","revision":0,"prices":null,"dispatchAllowed":false}') IS NOT TRUE THEN
    RAISE EXCEPTION 'DRAFT_INITIAL_READ_FAILED';
  END IF;
  SELECT jsonb_agg(jsonb_build_object('serviceId',s.id::text,'grossUnit','35.0000') ORDER BY s.id)
    INTO prices FROM public.installation_request_services s WHERE s.installation_request_id=fixture.request_id;
  saved:=public.daftra_p0933d_exact_price_draft(fixture.request_id,fixture.visit_id,prices,0,before_state->>'inputToken');
  readback:=public.daftra_p0933d_exact_price_draft(fixture.request_id,fixture.visit_id);
  IF saved IS DISTINCT FROM readback OR saved->'prices' IS DISTINCT FROM prices OR saved->>'revision'<>'1'
      OR saved->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb THEN
    RAISE EXCEPTION 'DRAFT_EXACT_READBACK_FAILED';
  END IF;
  BEGIN
    PERFORM public.daftra_p0933d_exact_price_draft(fixture.request_id,fixture.visit_id,prices,0,before_state->>'inputToken');
  EXCEPTION WHEN OTHERS THEN fail_reason:=SQLERRM;
  END;
  IF fail_reason IS DISTINCT FROM 'P0933D_PRICE_DRAFT_CONFLICT' THEN
    RAISE EXCEPTION 'DRAFT_STALE_WRITE_FAILED';
  END IF;
  fail_reason:=NULL;
  BEGIN
    PERFORM public.daftra_p0933d_exact_price_draft(fixture.request_id,fixture.visit_id,
      jsonb_set(prices,'{0,grossUnit}','"-35.00"'::jsonb),1,before_state->>'inputToken');
  EXCEPTION WHEN OTHERS THEN fail_reason:=SQLERRM;
  END;
  IF fail_reason IS DISTINCT FROM 'P0933D_PRICE_DRAFT_LINES' THEN
    RAISE EXCEPTION 'DRAFT_INVALID_PRICE_FAILED';
  END IF;
  fail_reason:=NULL;
  PERFORM set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
  BEGIN
    PERFORM public.daftra_p0933d_exact_price_draft(fixture.request_id,fixture.visit_id);
  EXCEPTION WHEN insufficient_privilege THEN fail_reason:=SQLERRM;
  END;
  IF fail_reason IS DISTINCT FROM 'P0933D_PRICE_DRAFT_DENIED' THEN
    RAISE EXCEPTION 'DRAFT_SCOPE_FAILED';
  END IF;
  IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE fixture.visit_id=ANY(q.visit_ids)) THEN
    RAISE EXCEPTION 'DRAFT_CREATED_ISSUE_REQUEST';
  END IF;
END
$check$;
SELECT 'P0933D_EXACT_GROSS_PRICE_DRAFT_PASS' AS result;
ROLLBACK;
