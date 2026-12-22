-- P09.32H: system evidence renewal for an unsent issue, independent of the creator's current account.
-- The eligibility actor is a witness to present scope, NOT the author of the renewal or a substitute session.
CREATE OR REPLACE FUNCTION petatoe_p0913.renewal_eligibility_actor_p0932h(p_request uuid,p_ids uuid[],p_creator uuid)
RETURNS uuid
LANGUAGE sql
STABLE
SET search_path TO ''
AS $function$
 SELECT u.id
 FROM public.user_profiles u
 WHERE u.is_active IS TRUE
   AND petatoe_p0913.invoice_actor_p0932c(u.id) IS TRUE
   AND petatoe_p0913.actor_visit_scope_p0932c(u.id,p_request,p_ids) IS TRUE
 ORDER BY (u.id=p_creator) DESC NULLS LAST,u.id
 LIMIT 1
$function$;
REVOKE ALL ON FUNCTION petatoe_p0913.renewal_eligibility_actor_p0932h(uuid,uuid[],uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE petatoe_p0913.issue_scope_renewal_audit_p0932h (
 issue_id uuid NOT NULL,
 creator_actor_id uuid NOT NULL,
 eligibility_actor_id uuid NOT NULL,
 settings_revision bigint NOT NULL,
 observed_at timestamptz NOT NULL,
 renewal_kind text NOT NULL CHECK (renewal_kind IN ('same_day','new_day')),
 snapshot_sha256 text NOT NULL CHECK (snapshot_sha256 ~ '^[a-f0-9]{64}$'),
 renewed_by text NOT NULL DEFAULT 'system_evidence' CHECK (renewed_by='system_evidence'),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(issue_id,observed_at,renewal_kind)
);
ALTER TABLE petatoe_p0913.issue_scope_renewal_audit_p0932h ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE petatoe_p0913.issue_scope_renewal_audit_p0932h FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE petatoe_p0913.issue_scope_renewal_audit_p0932h IS 'Automated evidence renewal only. eligibility_actor_id is a scope witness, not a user who performed a financial action. Actual execution remains audited by the claim and ledger.';

CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_day(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 eligibility_actor uuid;
 o public.daftra_p0906_operation_ledger%ROWTYPE;
 pending_id uuid;
 reserved_op uuid;
 state jsonb;
 new_snapshot jsonb;
 ready jsonb;
 new_plan jsonb;
 old_day date;
 execution_day date;
 target_day date:=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
 new_sha text;
 deleted integer;
BEGIN
 -- Serialize with authorization, reserve and claim before considering a stale issue.
 PERFORM 1 FROM public.daftra_integration_settings s WHERE s.singleton AND s.revision=p_revision FOR UPDATE;
 IF NOT FOUND OR NOT petatoe_p0913.controlled_mode_active(p_revision)
    OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
    OR NOT petatoe_p0913.controlled_coverage_fresh()
    OR p_observed_at IS NULL OR p_observed_at>clock_timestamp()
    OR p_observed_at<=clock_timestamp()-interval '2 minutes'
    OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline b
       WHERE b.settings_revision=p_revision AND b.observed_at=p_observed_at)
    OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.expires_at>clock_timestamp())
 THEN RETURN NULL; END IF;
 FOR pending_id IN
  SELECT r.id FROM public.daftra_invoice_issue_requests r
  WHERE r.status='awaiting_issue' AND r.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4'
    AND r.snapshot->>'modeRevision'=p_revision::text
    AND left(r.snapshot->>'executionDate',7)=left(target_day::text,7)
    AND r.snapshot->>'issueDate'<target_day::text
    AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
  ORDER BY r.created_at,r.id
 LOOP
  BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests r WHERE r.id=pending_id FOR UPDATE;
   eligibility_actor:=petatoe_p0913.renewal_eligibility_actor_p0932h(q.request_id,q.visit_ids,q.actor_id);
   old_day:=(q.snapshot->>'issueDate')::date; execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day>old_day OR old_day>=target_day
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',target_day::timestamp)
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR eligibility_actor IS NULL
     OR petatoe_p0913.invoice_issue_p0932c(eligibility_actor,q.id) IS NOT TRUE
     OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0))
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
     OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id)
   THEN CONTINUE; END IF;

   state:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
   reserved_op:=NULL;
   IF state->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
    IF (state->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND state->>'ledgerState'='reserved'
     AND state->>'ledgerRevision'='0' AND state#>>'{plan,issueRequestId}'=q.id::text
     AND state#>>'{plan,snapshotSha256}'=q.snapshot_sha256) IS NOT TRUE THEN CONTINUE; END IF;
    reserved_op:=(state->>'operationId')::uuid;
    SELECT * INTO STRICT o FROM public.daftra_p0906_operation_ledger WHERE id=reserved_op FOR UPDATE;
    IF o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
    THEN CONTINUE; END IF;
    UPDATE public.daftra_p0906_operation_ledger SET state='cancelled',revision=1,updated_at=clock_timestamp() WHERE id=o.id;
    INSERT INTO public.daftra_p0906_operation_audit(operation_id,revision,event,actor_id,fingerprint)
    VALUES(o.id,1,'cancelled',o.actor_id,o.fingerprint);
    DELETE FROM public.daftra_p0906_operation_visits WHERE operation_id=o.id AND visit_id=ANY(q.visit_ids);
    GET DIAGNOSTICS deleted=ROW_COUNT;
    IF deleted<>cardinality(q.visit_ids) THEN RAISE EXCEPTION 'P0930_RENEW_MEMBERSHIP'; END IF;
   END IF;

   new_snapshot:=jsonb_set(q.snapshot,'{issueDate}',to_jsonb(target_day));
   new_sha:=encode(sha256(convert_to(new_snapshot::text,'UTF8')),'hex');
   UPDATE public.daftra_invoice_issue_requests SET snapshot=new_snapshot,snapshot_sha256=new_sha WHERE id=q.id;
   ready:=petatoe_p0913.read_issue(q.id);
   IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
      OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount'
   THEN RAISE EXCEPTION 'P0930_RENEW_SOURCE_CHANGED'; END IF;
   new_plan:=petatoe_p0913.build_paid_service_plan(q.id);
   IF new_plan#>>'{intent,issueDate}' IS DISTINCT FROM target_day::text
     OR new_plan#>>'{intent,invoiceDate}' IS DISTINCT FROM target_day::text
     OR new_plan->>'snapshotSha256' IS DISTINCT FROM new_sha
     OR new_plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
   THEN RAISE EXCEPTION 'P0930_RENEW_PLAN'; END IF;
   INSERT INTO petatoe_p0913.issue_date_renewals(issue_id,old_issue_date,new_issue_date,old_snapshot_sha256,new_snapshot_sha256,cancelled_operation)
   VALUES(q.id,old_day,target_day,q.snapshot_sha256,new_sha,reserved_op);

   INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
   VALUES(true,q.request_id,q.anchor_visit_id,q.actor_id,p_revision,new_snapshot->>'scopeSha256',execution_day,p_observed_at,p_observed_at+interval '15 minutes',2,false)
   ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,
     actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,
     execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,
     plan_schema_version=2,service_only=false;
   IF petatoe_p0913.controlled_issue_allowed(eligibility_actor,q.id,p_revision) IS NOT TRUE THEN RAISE EXCEPTION 'P0932H_RENEW_DAY_SCOPE_HOLD'; END IF;
   -- Keep q.actor_id as the immutable creator binding; the evidence job is the renewer.
   INSERT INTO petatoe_p0913.issue_scope_renewal_audit_p0932h(issue_id,creator_actor_id,eligibility_actor_id,settings_revision,observed_at,renewal_kind,snapshot_sha256)
   VALUES(q.id,q.actor_id,eligibility_actor,p_revision,p_observed_at,'new_day',new_sha);
   RETURN q.id;
  EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception THEN
   -- Leave this issue unchanged and let other independently valid issues proceed.
   CONTINUE;
  END;
 END LOOP;
 RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION petatoe_p0913.renew_unsent_invoice_scope(p_revision bigint, p_observed_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
 eligibility_actor uuid;
 o public.daftra_p0906_operation_ledger%ROWTYPE;
 candidate uuid; state jsonb; ready jsonb; plan jsonb; reserved_id uuid;
 today date:=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;
 execution_day date;
BEGIN
 -- Same serialization used by the existing day renewal and dispatch.
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton AND revision=p_revision FOR UPDATE;
 IF NOT FOUND OR NOT petatoe_p0913.controlled_mode_active(p_revision)
 OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled)
 OR NOT petatoe_p0913.controlled_coverage_fresh()
 OR p_observed_at IS NULL OR p_observed_at>clock_timestamp() OR p_observed_at<=clock_timestamp()-interval '2 minutes'
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline b WHERE b.settings_revision=p_revision AND b.observed_at=p_observed_at)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RETURN NULL; END IF;
 FOR candidate IN
   SELECT r.id FROM public.daftra_invoice_issue_requests r
   WHERE r.status='awaiting_issue' AND r.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4'
     AND r.snapshot->>'modeRevision'=p_revision::text AND r.snapshot->>'planSchemaVersion'='2'
     AND r.snapshot->>'issueDate'=today::text AND left(r.snapshot->>'executionDate',7)=left(today::text,7)
     AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=r.id)
   ORDER BY r.created_at,r.id
 LOOP
 BEGIN
   SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=candidate FOR UPDATE;
   eligibility_actor:=petatoe_p0913.renewal_eligibility_actor_p0932h(q.request_id,q.visit_ids,q.actor_id);
   execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day IS NULL OR execution_day>today
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',today::timestamp)
     OR q.snapshot->>'issueDate' IS DISTINCT FROM today::text
     OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2'
     OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
     OR coalesce(q.snapshot->>'scopeSha256','') !~ '^[a-f0-9]{64}$'
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR eligibility_actor IS NULL
     OR petatoe_p0913.invoice_issue_p0932c(eligibility_actor,q.id) IS NOT TRUE
     OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0))
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.issue_id=q.id)
     OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id)
   THEN CONTINUE; END IF;
   state:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
   reserved_id:=NULL;
   IF state->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
     IF (state->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND state->>'ledgerState'='reserved'
       AND state->>'ledgerRevision'='0' AND state#>>'{plan,issueRequestId}'=q.id::text
       AND state#>>'{plan,snapshotSha256}'=q.snapshot_sha256) IS NOT TRUE THEN CONTINUE; END IF;
     reserved_id:=(state->>'operationId')::uuid;
     SELECT * INTO STRICT o FROM public.daftra_p0906_operation_ledger WHERE id=reserved_id FOR UPDATE;
     IF o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
       OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
     THEN CONTINUE; END IF;
   END IF;
   ready:=petatoe_p0913.read_issue(q.id);
   IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
     OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount' THEN CONTINUE; END IF;
   plan:=petatoe_p0913.build_paid_service_plan(q.id);
   IF plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256
     OR plan#>>'{intent,issueDate}' IS DISTINCT FROM today::text OR plan#>>'{intent,invoiceDate}' IS DISTINCT FROM today::text
     OR plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR (reserved_id IS NOT NULL AND plan IS DISTINCT FROM o.plan)
   THEN CONTINUE; END IF;
   INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
   VALUES(true,q.request_id,q.anchor_visit_id,q.actor_id,p_revision,q.snapshot->>'scopeSha256',execution_day,p_observed_at,p_observed_at+interval '15 minutes',2,false)
   ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,plan_schema_version=2,service_only=false;
   IF petatoe_p0913.controlled_issue_allowed(eligibility_actor,q.id,p_revision) IS NOT TRUE THEN RAISE EXCEPTION 'P09_RENEW_SCOPE_VERIFY_HOLD'; END IF;
   -- Keep q.actor_id as the immutable creator binding; the evidence job is the renewer.
   INSERT INTO petatoe_p0913.issue_scope_renewal_audit_p0932h(issue_id,creator_actor_id,eligibility_actor_id,settings_revision,observed_at,renewal_kind,snapshot_sha256)
   VALUES(q.id,q.actor_id,eligibility_actor,p_revision,p_observed_at,'same_day',q.snapshot_sha256);
   RETURN q.id;
 EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception OR no_data_found OR too_many_rows THEN CONTINUE;
 END;
 END LOOP;
 RETURN NULL;
END
$function$;

-- CREATE OR REPLACE preserves the existing owner and ACL; assert the private boundary.
DO $check$
BEGIN
 IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='petatoe_p0913' AND p.proname IN ('renew_unsent_invoice_day','renew_unsent_invoice_scope','renewal_eligibility_actor_p0932h') AND (p.prosecdef OR has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'P0932H_ACL_HOLD'; END IF;
END $check$;
