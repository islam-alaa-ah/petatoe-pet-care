set local lock_timeout='2s';
do $$begin
 if md5(pg_get_functiondef('public.daftra_p0915_review_handoff(uuid,uuid,uuid[],jsonb)'::regprocedure))<>'9c186e63c16e4a07c5b0f5df6049fb28' then raise exception 'handoff changed';end if;
end $$;
CREATE OR REPLACE FUNCTION public.daftra_p0915_review_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; active boolean; candidate boolean; fresh boolean; eligible boolean; job petatoe_p0913.evidence_job%rowtype; refresh_state text:='idle';
BEGIN
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 active:=petatoe_p0913.controlled_mode_active((b->>'revision')::bigint);
 candidate:=active AND b->'scopeReady'='true'::jsonb AND petatoe_p0913.controlled_candidate(p_request,p_visit,p_lines);
 fresh:=petatoe_p0913.controlled_coverage_fresh();
 IF candidate AND (petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date) OR petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date)) THEN fresh:=fresh AND petatoe_p0913.service_only_stock_expiry((b->>'revision')::bigint) IS NOT NULL; END IF;
 eligible:=candidate AND fresh AND NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp());
 -- The read-only background job never confirms or issues a document.
 IF active AND b->'scopeReady'='true'::jsonb AND NOT eligible AND
   (NOT fresh OR (jsonb_array_length(p_lines)>1 AND petatoe_p0913.service_only_stock_expiry((b->>'revision')::bigint) IS NULL))
   AND NOT EXISTS(SELECT FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue')
   AND NOT EXISTS(SELECT FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN
  BEGIN
   SELECT * INTO STRICT job FROM petatoe_p0913.evidence_job WHERE singleton FOR UPDATE NOWAIT;
   IF job.enabled THEN
    PERFORM petatoe_p0913.evidence_tick();
    SELECT * INTO STRICT job FROM petatoe_p0913.evidence_job WHERE singleton;
    IF job.result IN ('queued','reading') AND job.sent_at>clock_timestamp()-interval '110 seconds' THEN
     refresh_state:='pending';
    ELSE
     refresh_state:='hold';
    END IF;
   ELSE refresh_state:='hold'; END IF;
  EXCEPTION WHEN lock_not_available THEN refresh_state:='pending';
   WHEN OTHERS THEN refresh_state:='hold';
  END;
 END IF;
 RETURN b||jsonb_build_object('evidenceRefresh',refresh_state,'generalEligible',eligible,'controlledEnabled',active,'controlledCandidate',candidate,'coverageFresh',fresh,'expandedPreview',CASE WHEN b->'scopeReady'='true'::jsonb THEN CASE WHEN petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date) THEN petatoe_p0913.preview_multi_service_appointment(p_request,p_visit,p_lines,(b->>'executionDate')::date) ELSE petatoe_p0913.preview_expanded_appointment(p_request,p_visit,p_lines,(b->>'executionDate')::date) END ELSE jsonb_build_object('status','HOLD','reason','P0919_SCOPE_HOLD','dispatchAllowed',false,'financialApproved',false,'writeAttempts',0) END);
END $function$
;