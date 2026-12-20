CREATE OR REPLACE FUNCTION public.daftra_p0915_general_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); b jsonb;
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=uid AND is_active AND role='super_admin') OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('daftraIssueInvoice','add') IS NOT TRUE THEN RAISE EXCEPTION 'P0915_DENIED' USING ERRCODE='42501'; END IF;
 -- Serialize user confirmation with settings transitions. No scope is reserved by merely viewing the form.
 PERFORM 1 FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 b:=public.daftra_p0915_review_handoff(p_request,p_visit,p_expected_visit_ids,p_lines);
 IF b->'generalEligible' IS DISTINCT FROM 'true'::jsonb OR b->>'revision' IS DISTINCT FROM p_expected_revision::text OR b->>'scopeSha256' IS DISTINCT FROM p_expected_scope_sha256 THEN RAISE EXCEPTION 'P0916_CONTROLLED_HANDOFF_HOLD'; END IF;
 PERFORM petatoe_p0913.authorize_controlled_live(uid,p_request,p_visit,p_expected_revision,p_expected_visit_ids,p_lines);
 RETURN petatoe_p0913.prepare_general_issue_request(p_request,p_visit,p_expected_visit_ids,p_expected_revision,p_expected_scope_sha256,p_lines,p_remaining_action,p_schedule,p_notes,p_operation_key);
END $function$
;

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
 update petatoe_p0913.evidence_job set nonce=null,result='VERIFIED',verified_at=obs where singleton;
 return 'VERIFIED';
end $function$
;
DROP FUNCTION petatoe_p0913.renew_unsent_invoice_day(bigint,timestamptz);
-- Keep issue_date_renewals as historical evidence for any dates already changed.

DROP FUNCTION public.daftra_p0930_known_customer_documents(uuid,uuid,bigint);
