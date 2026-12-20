-- P09.29D3: compose existing C/D1 ports in one transaction; never POST from SQL.
CREATE FUNCTION public.daftra_p0929_correction_execution_port(p_actor uuid,p_issue uuid,p_revision bigint,p_action text,p_payload jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE s jsonb; r jsonb; c jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'P0929D3_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action='origin' AND p_payload IS NULL THEN
  RETURN public.daftra_p0929_correction_port(p_actor,p_issue,p_revision,'status',null);
 END IF;
 s:=public.daftra_p0929_correction_dispatch_port(p_actor,p_issue,p_revision,'status',null);
 IF p_action='status' AND p_payload IS NULL THEN
  RETURN s||jsonb_build_object('active',petatoe_p0913.expanded_dispatch_active(p_revision) AND petatoe_p0913.controlled_mode_active(p_revision),
   'coverageFresh',petatoe_p0913.controlled_coverage_fresh());
 END IF;
 IF p_action='reserve_claim' THEN
  IF s->>'state' IS DISTINCT FROM 'none' THEN RAISE EXCEPTION 'P0929D3_EXISTING_CYCLE'; END IF;
  r:=public.daftra_p0929_correction_port(p_actor,p_issue,p_revision,'reserve',p_payload);
  IF r->>'reserved' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'P0929D3_RESERVE'; END IF;
  s:=public.daftra_p0929_correction_dispatch_port(p_actor,p_issue,p_revision,'status',null);
  IF s->>'state' IS DISTINCT FROM 'reserved' OR s->>'cycleId' IS DISTINCT FROM r->>'cycleId'
   OR s->>'originSha256' IS DISTINCT FROM p_payload->>'originSha256' OR s->'reversalPlan' IS DISTINCT FROM p_payload->'plan'
  THEN RAISE EXCEPTION 'P0929D3_RESERVE_MISMATCH'; END IF;
  c:=public.daftra_p0929_correction_dispatch_port(p_actor,p_issue,p_revision,'claim',jsonb_build_object('cycleId',s->>'cycleId','originSha256',s->>'originSha256','body',s->'body'));
  IF c->>'claimed' IS DISTINCT FROM 'true' OR c->>'state' IS DISTINCT FROM 'sent_unknown'
   OR c->>'cycleId' IS DISTINCT FROM s->>'cycleId' OR c->'body' IS DISTINCT FROM s->'body'
  THEN RAISE EXCEPTION 'P0929D3_CLAIM'; END IF;
  RETURN c;
 END IF;
 IF p_action NOT IN ('verify_financial','release') OR p_action IS NULL OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
  THEN RAISE EXCEPTION 'P0929D3_ACTION'; END IF;
 IF s->>'claimRecorded' IS DISTINCT FROM 'true' OR s->>'cycleId' IS DISTINCT FROM p_payload->>'cycleId'
  THEN RAISE EXCEPTION 'P0929D3_CLAIM_REQUIRED'; END IF;
 IF p_action='verify_financial' AND s->>'state' NOT IN ('sent_unknown','financial_verified')
  OR p_action='release' AND s->>'state' NOT IN ('financial_verified','released')
  THEN RAISE EXCEPTION 'P0929D3_STATE_HOLD'; END IF;
 RETURN public.daftra_p0929_correction_port(p_actor,p_issue,p_revision,p_action,p_payload);
END $f$;
REVOKE ALL ON FUNCTION public.daftra_p0929_correction_execution_port(uuid,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0929_correction_execution_port(uuid,uuid,bigint,text,jsonb) TO service_role;
