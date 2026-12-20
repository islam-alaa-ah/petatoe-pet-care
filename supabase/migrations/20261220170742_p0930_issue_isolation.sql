-- Continue V4 billing for a different, independently mapped customer when the
-- earlier issue cannot send again. Keep the original issue, claim and visit locks.
SET LOCAL lock_timeout='3s';
CREATE FUNCTION petatoe_p0913.invoice_queue_blocks(p_request uuid,p_revision bigint,p_expanded boolean)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path='' AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 new_customer uuid;
 new_remote bigint;
 prior_remote bigint;
 ledger jsonb;
 today date:=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') THEN RETURN false; END IF;
 IF p_expanded IS NOT TRUE OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) THEN RETURN true; END IF;
 SELECT r.customer_id,c.daftra_id INTO new_customer,new_remote
 FROM public.installation_requests r
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 WHERE r.id=p_request;
 IF NOT FOUND OR new_remote IS NULL THEN RETURN true; END IF;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue' LOOP
  IF q.request_id=p_request OR q.snapshot->>'customerId'=new_customer::text
    OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
    OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
    OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
    OR q.snapshot->>'issueDate' IS NULL
    OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s
      WHERE s.request_id=q.request_id AND s.anchor_visit_id=q.anchor_visit_id
      AND s.expires_at>statement_timestamp()) THEN RETURN true; END IF;
  SELECT c.daftra_id INTO prior_remote FROM public.daftra_customer_links c
  WHERE c.crm_id::text=q.snapshot->>'customerId' AND c.branch_id=1;
  IF NOT FOUND OR prior_remote IS NULL OR prior_remote=new_remote THEN RETURN true; END IF;
  ledger:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
  IF ledger->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND (
    ledger#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text OR
    ledger#>>'{plan,snapshotSha256}' IS DISTINCT FROM q.snapshot_sha256 OR
    ledger#>>'{plan,intent,clientId}' IS DISTINCT FROM prior_remote::text
  ) THEN RETURN true; END IF;

  IF ledger->>'reason'='STORED_PLAN_INTEGRITY_PASS'
    AND ledger->>'ledgerState' IN ('sent_unknown','hold','remote_verified')
    AND EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c
      WHERE c.issue_id=q.id AND c.operation_id::text=ledger->>'operationId'
      AND c.actor_id=q.actor_id AND c.settings_revision=p_revision
      AND c.fingerprint=ledger->>'fingerprint'
      AND (c.consumed_at IS NOT NULL OR c.claimed_at<=statement_timestamp()-interval '20 seconds'))
  THEN CONTINUE; END IF;

  IF q.snapshot->>'issueDate'<today::text
    AND (ledger->>'reason'='NO_EXISTING_OPERATION' OR (
      ledger->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND ledger->>'ledgerState'='reserved'
      AND ledger->>'ledgerRevision'='0'))
    AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
  THEN CONTINUE; END IF;
  RETURN true;
 END LOOP;
 RETURN false;
END
$function$;
REVOKE ALL ON FUNCTION petatoe_p0913.invoice_queue_blocks(uuid,bigint,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION petatoe_p0913.authorize_controlled_live(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; v public.installation_execution_visits%ROWTYPE; b jsonb; prior_sub text; prior_claims text; day date; exp timestamptz; line jsonb; authorized_now timestamptz; plan_version integer:=1; only_service boolean:=false; stock_exp timestamptz;
BEGIN
 -- The settings row is share-locked by the existing write guard; serialize with those writes.
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) OR s.requested_mode<>'manual' OR s.revision IS DISTINCT FROM p_revision OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'CONTROLLED_MODE_HOLD'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'CONTROLLED_ACTOR_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_SCOPE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'CONTROLLED_BUSY'; END IF;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR (day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND NOT ((petatoe_p0913.expanded_dispatch_active(p_revision) AND day IS NOT NULL AND day<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day)) OR petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor))) THEN RAISE EXCEPTION 'CONTROLLED_DATE_OR_STATUS_HOLD'; END IF;
 IF petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_INVOICE_HOLD'; END IF;
 SELECT max(least(t.expires_at,t.observed_at+interval '15 minutes')) INTO exp FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.settings_revision=s.revision AND t.expires_at>clock_timestamp() AND t.observed_at>clock_timestamp()-interval '15 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb;
 IF exp IS NULL OR exp<=clock_timestamp()+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 prior_sub:=current_setting('request.jwt.claim.sub',true);prior_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_visit_ids,p_lines);
 PERFORM set_config('request.jwt.claim.sub',coalesce(prior_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(prior_claims,''),true);
 IF b->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR b->>'scopeSha256' IS NULL OR b->>'revision' IS DISTINCT FROM p_revision::text THEN RAISE EXCEPTION 'CONTROLLED_SCOPE_HOLD'; END IF;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN
  IF NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.id=petatoe_p0913.correction_open_cycle(p_request) AND c.actor=p_actor) THEN RAISE EXCEPTION 'P0929C_CORRECTION_CANDIDATE_HOLD';END IF;
  plan_version:=2;only_service:=false;
 ELSIF petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=3;
 ELSIF petatoe_p0913.expanded_dispatch_active(p_revision) AND day IS NOT NULL AND day<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=2;
 ELSIF petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,day) OR (petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor)) THEN
  stock_exp:=petatoe_p0913.service_only_stock_expiry(p_revision);
  IF stock_exp IS NULL THEN RAISE EXCEPTION 'P0925_SERVICE_STOCK_COVERAGE_HOLD'; END IF;
  exp:=least(exp,stock_exp);
  plan_version:=2;only_service:=true;
 ELSE
 IF (SELECT count(*) FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0)<>1 THEN RAISE EXCEPTION 'CONTROLLED_LINE_SCOPE'; END IF;
 SELECT x INTO STRICT line FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0;
 IF (line->>'executedQuantity')::numeric<>1 OR NOT EXISTS(
 SELECT 1 FROM public.installation_request_services rs JOIN public.daftra_p0906_catalog_candidates d ON d.crm_id=rs.service_type_id AND d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id=247
 JOIN public.installation_requests r ON r.id=rs.installation_request_id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.installation_team_assignment_history h ON h.installation_team_id=v.installation_team_id AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day)
 JOIN public.appointment_cars car ON car.id=h.appointment_car_id
 JOIN public.daftra_p0906_catalog_candidates src ON src.kind='source' AND src.crm_id=car.id AND src.crm_name=car.name AND src.branch_id=1 AND src.daftra_id=2
 WHERE rs.id=(line->>'requestServiceId')::uuid AND rs.installation_request_id=p_request AND rs.unit_price=300 AND r.tax_rate=15 AND r.discount_amount=0
 AND petatoe_p0913.service_contract_eligible(rs.service_type_id,247,1,345,2,3,1)
 ) THEN RAISE EXCEPTION 'CONTROLLED_CONTRACT_HOLD'; END IF;
 END IF;
 IF petatoe_p0913.invoice_queue_blocks(p_request,p_revision,plan_version=2 AND NOT only_service) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_SCOPE_HOLD'; END IF;
 authorized_now:=clock_timestamp();
 exp:=least(exp,authorized_now+interval '15 minutes');
 IF exp<=authorized_now+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
 VALUES(true,p_request,p_visit,p_actor,p_revision,b->>'scopeSha256',day,authorized_now,exp,plan_version,only_service)
 ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,plan_schema_version=excluded.plan_schema_version,service_only=excluded.service_only;
 RETURN jsonb_build_object('scopeAuthorized',true,'mode','manual','requestId',p_request,'visitId',p_visit,'expiresAt',exp,'dispatchAllowed',false);
END $function$
;
CREATE OR REPLACE FUNCTION public.daftra_p0915_review_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; active boolean; candidate boolean; expanded_financial boolean; fresh boolean; eligible boolean; job petatoe_p0913.evidence_job%rowtype; refresh_state text:='idle';
BEGIN
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 active:=petatoe_p0913.controlled_mode_active((b->>'revision')::bigint);
 candidate:=active AND b->'scopeReady'='true'::jsonb AND petatoe_p0913.controlled_candidate(p_request,p_visit,p_lines);
 expanded_financial:=candidate AND petatoe_p0913.expanded_dispatch_active((b->>'revision')::bigint) AND (b->>'executionDate')::date<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',(b->>'executionDate')::date::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date) AND NOT petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date);
 fresh:=petatoe_p0913.controlled_coverage_fresh();
 IF candidate AND NOT coalesce(expanded_financial,false) AND (petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date) OR petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date)) THEN fresh:=fresh AND petatoe_p0913.service_only_stock_expiry((b->>'revision')::bigint) IS NOT NULL; END IF;
 eligible:=candidate AND fresh AND NOT petatoe_p0913.invoice_queue_blocks(p_request,(b->>'revision')::bigint,expanded_financial) AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp());
 -- The read-only background job never confirms or issues a document.
 IF active AND b->'scopeReady'='true'::jsonb AND NOT eligible AND
   (NOT fresh OR (NOT coalesce(expanded_financial,false) AND jsonb_array_length(p_lines)>1 AND petatoe_p0913.service_only_stock_expiry((b->>'revision')::bigint) IS NULL))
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
 RETURN b||jsonb_build_object('evidenceRefresh',refresh_state,'generalEligible',eligible,'controlledEnabled',active,'controlledCandidate',candidate,'coverageFresh',fresh,'expandedPreview',CASE WHEN b->'scopeReady'='true'::jsonb THEN CASE WHEN NOT coalesce(expanded_financial,false) AND petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,(b->>'executionDate')::date) THEN petatoe_p0913.preview_multi_service_appointment(p_request,p_visit,p_lines,(b->>'executionDate')::date) ELSE petatoe_p0913.preview_expanded_appointment(p_request,p_visit,p_lines,(b->>'executionDate')::date) END ELSE jsonb_build_object('status','HOLD','reason','P0919_SCOPE_HOLD','dispatchAllowed',false,'financialApproved',false,'writeAttempts',0) END);
END $function$
;
-- A verified completion retires only its own send authorization.
CREATE FUNCTION petatoe_p0913.retire_completed_issue_scope()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
 DELETE FROM petatoe_p0913.controlled_live_scope s
 WHERE s.request_id=NEW.request_id AND s.anchor_visit_id=NEW.anchor_visit_id
   AND s.actor_id=NEW.actor_id AND s.scope_sha256=NEW.snapshot->>'scopeSha256'
   AND s.settings_revision::text=NEW.snapshot->>'modeRevision'
   AND EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence e
     JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete'
     WHERE e.issue=NEW.id AND l.plan->>'issueRequestId'=NEW.id::text
     AND l.plan->>'snapshotSha256'=NEW.snapshot_sha256 AND l.remote_id=e.remote_invoice);
 RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION petatoe_p0913.retire_completed_issue_scope() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER p0930_retire_completed_issue_scope
 AFTER UPDATE OF status ON public.daftra_invoice_issue_requests
 FOR EACH ROW WHEN (OLD.status='awaiting_issue' AND NEW.status='complete')
 EXECUTE FUNCTION petatoe_p0913.retire_completed_issue_scope();

