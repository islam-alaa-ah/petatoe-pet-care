-- Same-day authorization recovery from the frozen, unclaimed V4 queue.
-- Existing next-date renewal remains unchanged.
DO $pre$
BEGIN
 IF md5(pg_get_functiondef('public.daftra_p0926_evidence(uuid,text,jsonb)'::regprocedure))<>'2383c269c20fa1b43abffe95712b184e'
 OR md5(pg_get_functiondef('petatoe_p0913.renew_unsent_invoice_day(bigint,timestamptz)'::regprocedure))<>'654c095b63872e4b43d985f79116a1ba'
 OR to_regprocedure('petatoe_p0913.renew_unsent_invoice_scope(bigint,timestamptz)') IS NOT NULL THEN RAISE EXCEPTION 'P09_RENEW_BASELINE_HOLD'; END IF;
END $pre$;
CREATE FUNCTION petatoe_p0913.renew_unsent_invoice_scope(p_revision bigint,p_observed_at timestamptz)
RETURNS uuid LANGUAGE plpgsql SET search_path TO '' AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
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
   execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day IS NULL OR execution_day>today
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',today::timestamp)
     OR q.snapshot->>'issueDate' IS DISTINCT FROM today::text
     OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
     OR q.snapshot->>'planSchemaVersion' IS DISTINCT FROM '2'
     OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
     OR coalesce(q.snapshot->>'scopeSha256','') !~ '^[a-f0-9]{64}$'
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=q.actor_id AND u.is_active AND u.role='super_admin')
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
     IF o.actor_id<>q.actor_id OR o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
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
   IF NOT petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,p_revision) THEN RAISE EXCEPTION 'P09_RENEW_SCOPE_VERIFY_HOLD'; END IF;
   RETURN q.id;
 EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception OR no_data_found OR too_many_rows THEN CONTINUE;
 END;
 END LOOP;
 RETURN NULL;
END
$function$;
REVOKE ALL ON FUNCTION petatoe_p0913.renew_unsent_invoice_scope(bigint,timestamptz) FROM PUBLIC,anon,authenticated,service_role;
DO $patch$
DECLARE f regprocedure:='public.daftra_p0926_evidence(uuid,text,jsonb)'::regprocedure; d text; i integer; j integer; new_fn regprocedure:='petatoe_p0913.renew_unsent_invoice_scope(bigint,timestamptz)'::regprocedure;
BEGIN
 SELECT pg_get_functiondef(f) INTO d;
 i:=strpos(d,' -- Reuse an expired authorization for the same frozen V4 issue');
 j:=strpos(d,' update petatoe_p0913.evidence_job set nonce=null,result=''VERIFIED''');
 IF i<=0 OR j<=i THEN RAISE EXCEPTION 'P09_CALLBACK_PATCH_HOLD'; END IF;
 d:=left(d,i-1)||' -- Prioritize the existing next-day renewal, then reconstruct a same-day unsent scope.'||chr(10)||
 ' IF petatoe_p0913.renew_unsent_invoice_day(j.revision,obs) IS NULL THEN PERFORM petatoe_p0913.renew_unsent_invoice_scope(j.revision,obs); END IF;'||chr(10)||substring(d from j);
 EXECUTE d;
 IF has_function_privilege('anon',new_fn,'EXECUTE') OR has_function_privilege('authenticated',new_fn,'EXECUTE') OR has_function_privilege('service_role',new_fn,'EXECUTE') OR has_function_privilege('anon',f,'EXECUTE') OR has_function_privilege('authenticated',f,'EXECUTE') OR NOT has_function_privilege('service_role',f,'EXECUTE') THEN RAISE EXCEPTION 'P09_RENEW_ACL_HOLD'; END IF;
END $patch$;