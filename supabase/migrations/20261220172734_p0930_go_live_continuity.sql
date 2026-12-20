-- A new issue date is allowed only before a send claim, within the existing tax month.
SET LOCAL lock_timeout='3s';
CREATE TABLE petatoe_p0913.issue_date_renewals (
 issue_id uuid NOT NULL REFERENCES public.daftra_invoice_issue_requests(id),
 old_issue_date date NOT NULL,
 new_issue_date date NOT NULL CHECK(new_issue_date>old_issue_date),
 old_snapshot_sha256 text NOT NULL,
 new_snapshot_sha256 text NOT NULL,
 cancelled_operation uuid REFERENCES public.daftra_p0906_operation_ledger(id),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(issue_id,old_issue_date)
);
ALTER TABLE petatoe_p0913.issue_date_renewals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.issue_date_renewals FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION petatoe_p0913.renew_unsent_invoice_day(p_revision bigint,p_observed_at timestamptz)
RETURNS uuid LANGUAGE plpgsql SET search_path='' AS $function$
DECLARE
 q public.daftra_invoice_issue_requests%ROWTYPE;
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
   old_day:=(q.snapshot->>'issueDate')::date; execution_day:=(q.snapshot->>'executionDate')::date;
   IF q.status<>'awaiting_issue' OR execution_day>old_day OR old_day>=target_day
     OR date_trunc('month',execution_day::timestamp)<>date_trunc('month',target_day::timestamp)
     OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
     OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=q.actor_id AND u.is_active AND u.role='super_admin')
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
    IF o.actor_id<>q.actor_id OR o.state<>'reserved' OR o.revision<>0 OR o.remote_id IS NOT NULL
     OR EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=o.id OR c.issue_id=q.id)
    THEN CONTINUE; END IF;
    UPDATE public.daftra_p0906_operation_ledger SET state='cancelled',revision=1,updated_at=clock_timestamp() WHERE id=o.id;
    INSERT INTO public.daftra_p0906_operation_audit(operation_id,revision,event,actor_id,fingerprint)
    VALUES(o.id,1,'cancelled',q.actor_id,o.fingerprint);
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
   RETURN q.id;
  EXCEPTION WHEN raise_exception OR integrity_constraint_violation OR data_exception THEN
   -- Leave this issue unchanged and let other independently valid issues proceed.
   CONTINUE;
  END;
 END LOOP;
 RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION petatoe_p0913.renew_unsent_invoice_day(bigint,timestamptz) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.daftra_p0926_evidence(p_nonce uuid, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j petatoe_p0913.evidence_job%rowtype; b petatoe_p0913.linked_audit_baseline%rowtype;
 stores_in jsonb:=p_payload->'stores'; obs timestamptz; res jsonb; stock_matches boolean;
begin
 select * into strict j from petatoe_p0913.evidence_job where singleton for update;
 if not j.enabled or p_nonce is null or j.nonce is distinct from p_nonce or j.sent_at<clock_timestamp()-interval '110 seconds' then return 'DENIED';end if;
 if p_action='claim' and j.result='queued' then
  update petatoe_p0913.evidence_job set result='reading' where singleton;return 'claimed';
 end if;
 if j.result<>'reading' then return 'DENIED';end if;
 if p_action in ('CONFIG_HOLD','READ_HOLD','BASELINE_HOLD') then
  update petatoe_p0913.evidence_job set nonce=null,result=p_action where singleton;return p_action;
 end if;
 if p_payload->>'source' is distinct from 'integration_readback' or p_action is distinct from 'save' then return 'DENIED';end if;
 obs:=j.sent_at;
 select * into strict b from petatoe_p0913.linked_audit_baseline where branch_id=1 and staff_id=3 and role_id=4;
 if b.username_sha256 is distinct from (p_payload->>'identity') or b.settings_revision is distinct from j.revision
 or b.permissions is distinct from (p_payload->'permissions') and
 ((b.permissions @> (p_payload->'permissions') and b.permissions <@ (p_payload->'permissions')) is not true)
 or b.credits is distinct from (p_payload->'credits')
 or jsonb_typeof(p_payload->'refunds') IS DISTINCT FROM 'array'
 then return 'BASELINE_HOLD';end if;
 IF EXISTS(SELECT previous.row_data FROM jsonb_array_elements(b.refunds) previous(row_data)
   EXCEPT SELECT incoming.row_data FROM jsonb_array_elements(p_payload->'refunds') incoming(row_data))
 THEN RETURN 'BASELINE_HOLD'; END IF;
 -- An added refund must match a locally verified, released correction and the original customer.
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_payload->'refunds') incoming(row_data)
   WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(b.refunds) previous(row_data) WHERE previous.row_data=incoming.row_data)
   AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c
     JOIN public.daftra_p0906_operation_ledger l ON l.id=c.original_operation AND l.state='complete'
     WHERE c.state='released' AND c.remote_refund::text=incoming.row_data->>0
       AND l.plan#>>'{intent,clientId}'=incoming.row_data->>1
       AND incoming.row_data->>5='0' AND incoming.row_data->>8=c.original_remote::text))
 THEN RETURN 'BASELINE_HOLD'; END IF;
 SELECT EXISTS(SELECT 1 FROM (SELECT * FROM petatoe_p0913.expanded_stock_admin_baseline
   ORDER BY observed_at DESC LIMIT 1) s WHERE s.stores=stores_in AND s.username_sha256=b.username_sha256 AND s.observed_at<obs)
 INTO stock_matches;
 res:=petatoe_p0913.refresh_admin_evidence(j.revision,j.generation,obs,b.username_sha256,p_payload->'permissions',p_payload->'refunds',p_payload->'credits');
 if res->>'status' is distinct from 'VERIFIED' then raise exception 'verification failed';end if;
 IF stock_matches THEN
 insert into petatoe_p0913.expanded_stock_admin_baseline(settings_revision,observed_at,expires_at,username_sha256,evidence_sha256,stores,source)
 values(j.revision,obs,obs+interval '15 minutes',b.username_sha256,
 encode(sha256(convert_to(jsonb_build_object('revision',j.revision,'identity',b.username_sha256,'stores',stores_in,'observedAt',obs)::text,'UTF8')),'hex'),stores_in,'integration_readback');
 if petatoe_p0913.service_only_stock_expiry(j.revision) is distinct from obs+interval '15 minutes' then raise exception 'stock verification failed';end if;
 END IF;
 update petatoe_p0913.linked_audit_refresh_log set source='integration_readback' where observed_at=obs and issue_id=b.issue_id;
 if not found then raise exception 'missing log';end if;
 -- Reuse an expired authorization for the same frozen V4 issue only before any send claim.
 -- A new calendar date needs a fresh financial plan. Recovery never rearms a claimed send.
 UPDATE petatoe_p0913.controlled_live_scope c SET authorized_at=obs,expires_at=obs+interval '15 minutes'
 FROM public.daftra_invoice_issue_requests q
 WHERE c.singleton AND c.expires_at<=clock_timestamp() AND c.plan_schema_version=2 AND NOT c.service_only
   AND c.settings_revision=j.revision AND petatoe_p0913.expanded_dispatch_active(j.revision)
   AND q.status='awaiting_issue' AND q.request_id=c.request_id AND q.anchor_visit_id=c.anchor_visit_id AND q.actor_id=c.actor_id
   AND q.snapshot->>'scopeSha256'=c.scope_sha256 AND q.snapshot->>'modeRevision'=j.revision::text
   AND q.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4'
   AND q.snapshot->>'issueDate'=((clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date)::text
   AND (c.authorized_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date
   AND q.snapshot_sha256=encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
   AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=c.actor_id AND u.is_active AND u.role='super_admin')
   AND EXISTS(SELECT 1 FROM (SELECT public.daftra_p09_internal_invoice_plan(q.visit_ids) AS ledger) d
     WHERE d.ledger->>'reason'='NO_EXISTING_OPERATION'
       OR (d.ledger->>'reason'='STORED_PLAN_INTEGRITY_PASS' AND d.ledger->>'ledgerState'='reserved'
         AND d.ledger->>'ledgerRevision'='0' AND d.ledger#>>'{plan,issueRequestId}'=q.id::text));
 PERFORM petatoe_p0913.renew_unsent_invoice_day(j.revision,obs);
 update petatoe_p0913.evidence_job set nonce=null,result='VERIFIED',verified_at=obs where singleton;
 return 'VERIFIED';
end $function$
;

-- Known existing financial rows allow a different appointment for the same customer.
CREATE FUNCTION public.daftra_p0930_known_customer_documents(p_actor uuid,p_issue uuid,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; client bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN
   RAISE EXCEPTION 'P0930_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests
 WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF NOT petatoe_p0913.controlled_mode_active(p_revision) OR NOT petatoe_p0913.expanded_dispatch_active(p_revision)
    OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
    OR q.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4'
    OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 THEN RAISE EXCEPTION 'P0930_SCOPE_CHANGED'; END IF;
 SELECT d.daftra_id INTO STRICT client
 FROM public.daftra_customer_links d WHERE d.crm_id=(q.snapshot->>'customerId')::uuid AND d.branch_id=1;

 RETURN (WITH prior AS (
   SELECT a.id,f.remote_invoice,f.remote_payment,l.plan
   FROM public.daftra_invoice_issue_requests a
   JOIN petatoe_p12.finalization_evidence f ON f.issue=a.id
   JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation AND l.state='complete' AND l.remote_id=f.remote_invoice
   JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.status='صادرة' AND NOT i.is_without_invoice
   WHERE a.id<>q.id AND a.request_id<>q.request_id AND a.status='complete'
     AND a.snapshot->>'customerId'=q.snapshot->>'customerId' AND f.electronic_status='Valid'
     AND l.plan#>>'{intent,clientId}'=client::text AND l.plan->>'issueRequestId'=a.id::text
     AND l.plan->>'snapshotSha256'=a.snapshot_sha256
 ), receipt AS (
   SELECT p.remote_invoice,p.remote_payment AS id,p.plan#>'{paymentEvents,0}' AS proof
   FROM prior p WHERE p.remote_payment IS NOT NULL
   UNION ALL
   SELECT p.remote_invoice,e.remote_payment,e.proof FROM prior p
   JOIN petatoe_p0913.collection_payment_evidence e ON e.issue=p.id
   UNION ALL
   SELECT p.remote_invoice,e.remote_payment,
     jsonb_build_object('reference','PETATOE-PAY-'||e.id::text,'method',e.method,'treasuryId',e.treasury_id::text,'amount',e.amount,'date',e.paid_date::text)
   FROM prior p JOIN petatoe_p0913.later_collection_receipts e ON e.issue=p.id WHERE e.state='complete'
 )
 SELECT jsonb_build_object(
  'invoices',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.remote_invoice::text,'reference',p.plan#>>'{intent,reference}',
    'day',coalesce(p.plan#>>'{intent,invoiceDate}',p.plan#>>'{intent,executionDate}'),'gross',p.plan#>>'{intent,gross}')) FROM prior p),'[]'::jsonb),
  'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('invoiceId',r.remote_invoice::text,'id',r.id::text,'reference',r.proof->>'reference',
    'method',r.proof->>'method','treasuryId',r.proof->>'treasuryId','amount',r.proof->>'amount','day',r.proof->>'date')) FROM receipt r),'[]'::jsonb)
 ));
END;
$function$;
REVOKE ALL ON FUNCTION public.daftra_p0930_known_customer_documents(uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0930_known_customer_documents(uuid,uuid,bigint) TO service_role;

CREATE OR REPLACE FUNCTION public.daftra_p0915_general_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); b jsonb; previous public.daftra_invoice_issue_requests%ROWTYPE; ordered_visits uuid[]; claim_intent jsonb;
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=uid AND is_active AND role='super_admin') OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 -- Serialize user confirmation with settings transitions. No scope is reserved by merely viewing the form.
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 -- A lost response can be recovered by the same authorized user and exact intent.
 IF p_operation_key='p0913:'||p_expected_scope_sha256 THEN
  SELECT * INTO previous FROM public.daftra_invoice_issue_requests WHERE actor_id=uid AND operation_key=p_operation_key;
  IF FOUND THEN
   SELECT array_agg(v ORDER BY v) INTO ordered_visits FROM unnest(p_expected_visit_ids) v;
   claim_intent:=jsonb_build_object('requestId',p_request,'visitId',p_visit,'visitIds',ordered_visits,'revision',p_expected_revision,
    'scopeSha256',p_expected_scope_sha256,'lines',p_lines,'remainingAction',p_remaining_action,'schedule',p_schedule,'notes',p_notes);
   IF previous.intent IS DISTINCT FROM claim_intent
      OR previous.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(previous.snapshot::text,'UTF8')),'hex')
   THEN RAISE EXCEPTION 'P090607B_REPLAY_CONFLICT'; END IF;
   RETURN jsonb_build_object('id',previous.id,'replay',true,'dispatchAllowed',false);
  END IF;
 END IF;
 b:=public.daftra_p0915_review_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 IF b->'generalEligible' IS DISTINCT FROM 'true'::jsonb OR b->>'revision' IS DISTINCT FROM p_expected_revision::text OR b->>'scopeSha256' IS DISTINCT FROM p_expected_scope_sha256 THEN RAISE EXCEPTION 'P0916_CONTROLLED_HANDOFF_HOLD'; END IF;
 PERFORM petatoe_p0913.authorize_controlled_live(uid,p_request,p_visit,p_expected_revision,p_expected_visit_ids,p_lines);
 RETURN petatoe_p0913.prepare_general_issue_request(p_request,p_visit,p_expected_visit_ids,p_expected_revision,p_expected_scope_sha256,p_lines,p_remaining_action,p_schedule,p_notes,p_operation_key);
END $function$
;

