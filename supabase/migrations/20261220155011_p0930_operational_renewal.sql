-- Renew evidence through the existing read-only worker. Keep inventory proof separate.
SET LOCAL lock_timeout='3s';
CREATE OR REPLACE FUNCTION petatoe_p0913.evidence_tick(p_probe boolean default false) returns text
language plpgsql set search_path='' as $$
declare j petatoe_p0913.evidence_job%rowtype; m petatoe_p0913.controlled_mode%rowtype;
 n uuid:=gen_random_uuid(); ts text; k text; sig text; rid bigint;
begin
 select * into strict j from petatoe_p0913.evidence_job where singleton for update;
 select * into strict m from petatoe_p0913.controlled_mode where singleton;
 if not j.enabled or not petatoe_p0913.controlled_mode_active(m.settings_revision)
 or exists(select from petatoe_p0913.activation where enabled)
 or exists(select from petatoe_p0913.controlled_live_scope where expires_at>now())
 or j.sent_at>now()-interval '2 minutes' then return 'idle';end if;
 if not p_probe and ((not exists(select from public.installation_execution_visits where status='بانتظار التأكيد')
  and not exists(select from public.daftra_invoice_issue_requests where status='awaiting_issue'))
 or j.verified_at>now()-interval '8 minutes'
 or (j.result in ('CONFIG_HOLD','READ_HOLD','BASELINE_HOLD') and j.sent_at>now()-interval '15 minutes')) then return 'idle';end if;
 select decrypted_secret into strict k from vault.decrypted_secrets where name='DAFTRA_BG_WORKER_TOKEN';
 ts:=floor(extract(epoch from clock_timestamp()))::bigint::text;
 sig:=encode(extensions.hmac(convert_to('evidence:'||ts||':'||n,'UTF8'),convert_to(k,'UTF8'),'sha256'),'hex');
 select net.http_post(url:='https://sesvwcsekhdnqrmdhnbk.supabase.co/functions/v1/daftra-evidence',
 headers:=jsonb_build_object('Content-Type','application/json','x-signature',sig,'x-ts',ts,'x-nonce',n),
 body:='{}'::jsonb,timeout_milliseconds:=110000) into rid;
 update petatoe_p0913.evidence_job set sent_at=clock_timestamp(),nonce=n,request_id=rid,result='queued',
 revision=m.settings_revision,generation=m.generation where singleton;
 return 'queued';
end $$;

CREATE OR REPLACE FUNCTION petatoe_p0913.refresh_admin_evidence(p_revision bigint, p_generation bigint, p_observed_at timestamp with time zone, p_username_sha256 text, p_permissions jsonb, p_refunds jsonb, p_credits jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; m petatoe_p0913.controlled_mode%ROWTYPE; b petatoe_p0913.linked_audit_baseline%ROWTYPE; now_at timestamptz; d jsonb; row_data jsonb; typ text; n integer; digest text;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 SELECT * INTO STRICT m FROM petatoe_p0913.controlled_mode WHERE singleton FOR UPDATE;
 now_at:=clock_timestamp();
 IF s.revision IS DISTINCT FROM p_revision OR m.generation IS DISTINCT FROM p_generation OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'P0918_MODE_CONFLICT'; END IF;
 -- Freeze evidence for active send scopes. Expired scopes permit a read-only refresh for recovery.
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>now_at) THEN RAISE EXCEPTION 'P0918_ACTIVE_OPERATION_HOLD'; END IF;
 SELECT t.* INTO STRICT b FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.staff_id=3 AND t.role_id=4 FOR UPDATE OF t;
 IF p_observed_at IS NULL OR p_observed_at<=b.observed_at OR p_observed_at>now_at+interval '30 seconds' OR p_observed_at<now_at-interval '2 minutes' THEN RAISE EXCEPTION 'P0918_OBSERVATION_HOLD'; END IF;
 IF p_username_sha256 IS DISTINCT FROM b.username_sha256 THEN RAISE EXCEPTION 'P0918_IDENTITY_HOLD'; END IF;
 IF jsonb_typeof(p_permissions) IS DISTINCT FROM 'array' OR jsonb_array_length(p_permissions) NOT BETWEEN 6 AND 200 OR NOT (p_permissions @> '[24,2109,2118,4,25,131]'::jsonb) OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_permissions) x WHERE jsonb_typeof(x)<>'number' OR x::text !~ '^[1-9][0-9]{0,9}$') OR (SELECT count(DISTINCT x) FROM jsonb_array_elements(p_permissions) x)<>jsonb_array_length(p_permissions) THEN RAISE EXCEPTION 'P0918_PERMISSION_HOLD'; END IF;
 FOR typ,d IN SELECT '6',p_refunds UNION ALL SELECT '5',p_credits LOOP
  IF jsonb_typeof(d) IS DISTINCT FROM 'array' OR jsonb_array_length(d) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P0918_DOCUMENT_SET_HOLD'; END IF;
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(d) x WHERE x->>2<>'3' AND x->>2 ~ '^[1-9][0-9]{0,14}$') OR (SELECT count(DISTINCT x->>0) FROM jsonb_array_elements(d) x)<>jsonb_array_length(d) THEN RAISE EXCEPTION 'P0918_POSITIVE_CONTROL_HOLD'; END IF;
  FOR row_data IN SELECT x FROM jsonb_array_elements(d) x LOOP
   IF jsonb_typeof(row_data) IS DISTINCT FROM 'array' OR jsonb_array_length(row_data)<>9 OR coalesce(row_data->>0,'') !~ '^[1-9][0-9]{0,14}$' OR coalesce(row_data->>1,'') !~ '^[1-9][0-9]{0,14}$' OR (coalesce(row_data->>2,'') !~ '^[1-9][0-9]{0,14}$' AND row_data->>2 IS DISTINCT FROM '-3') OR row_data->>3 IS DISTINCT FROM '1' OR row_data->>4 IS DISTINCT FROM typ OR coalesce(row_data->>5,'') NOT IN ('0','1') THEN RAISE EXCEPTION 'P0918_DOCUMENT_SCOPE_HOLD'; END IF;
  END LOOP;
 END LOOP;
 digest:=encode(sha256(convert_to(jsonb_build_object('revision',p_revision,'generation',p_generation,'observed',p_observed_at,'identity',p_username_sha256,'permissions',p_permissions,'refunds',p_refunds,'credits',p_credits)::text,'UTF8')),'hex');
 UPDATE petatoe_p0913.linked_audit_baseline SET settings_revision=p_revision,observed_at=p_observed_at,expires_at=p_observed_at+interval '12 hours',permissions=p_permissions,refunds=p_refunds,credits=p_credits
 WHERE issue_id=b.issue_id AND observed_at=b.observed_at AND fingerprint=b.fingerprint;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'P0918_CAS_HOLD'; END IF;
 INSERT INTO petatoe_p0913.linked_audit_refresh_log(issue_id,previous_revision,settings_revision,controlled_generation,previous_observed_at,observed_at,permissions_count,refund_count,credit_count,evidence_sha256)
 VALUES(b.issue_id,b.settings_revision,p_revision,p_generation,b.observed_at,p_observed_at,jsonb_array_length(p_permissions),jsonb_array_length(p_refunds),jsonb_array_length(p_credits),digest);
 IF NOT petatoe_p0913.controlled_coverage_fresh() THEN RAISE EXCEPTION 'P0918_REFRESH_VERIFY_HOLD'; END IF;
 RETURN jsonb_build_object('status','VERIFIED','revision',p_revision,'generation',p_generation,'observedAt',p_observed_at,'preflightUntil',p_observed_at+interval '13 minutes','dispatchUntil',p_observed_at+interval '15 minutes','permissions',jsonb_array_length(p_permissions),'refunds',jsonb_array_length(p_refunds),'credits',jsonb_array_length(p_credits),'dispatchAllowed',false);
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
-- Identify only the explicitly reversed predecessor invoices of this replacement.
CREATE FUNCTION public.daftra_p0930_replacement_history(p_actor uuid,p_issue uuid,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; history jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN
   RAISE EXCEPTION 'P0930_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests
 WHERE id=p_issue AND actor_id=p_actor AND status='awaiting_issue';
 IF NOT EXISTS(SELECT 1 FROM public.daftra_integration_settings WHERE singleton AND revision=p_revision)
   OR q.snapshot->>'modeRevision' IS DISTINCT FROM p_revision::text
   OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN
   RAISE EXCEPTION 'P0930_SCOPE_CHANGED';
 END IF;
 WITH RECURSIVE lineage AS (
   SELECT c.* FROM petatoe_p0913.correction_cycles c WHERE c.replacement_issue=q.id AND c.request_id=q.request_id AND c.state='released'
   UNION ALL
   SELECT c.* FROM petatoe_p0913.correction_cycles c JOIN lineage n ON n.previous_cycle=c.id
   WHERE c.request_id=q.request_id AND c.generation=n.generation-1 AND c.state='released'
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('invoiceId',c.original_remote::text,'refundId',c.remote_refund::text,
    'gross',to_char(c.gross,'FM999999999999990.00'),'payments',coalesce((
      SELECT jsonb_agg(jsonb_build_array(v.invoice_id,v.payment_id) ORDER BY v.payment_id) FROM (
        SELECT c.original_remote::text AS invoice_id,r.original_payment::text AS payment_id FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id
        UNION ALL
        SELECT c.remote_refund::text,r.reverse_payment::text FROM petatoe_p0913.correction_receipts r WHERE r.cycle_id=c.id
      ) v), '[]'::jsonb)) ORDER BY c.generation),'[]'::jsonb)
 INTO history FROM lineage c;
 RETURN history;
END $function$;
REVOKE ALL ON FUNCTION public.daftra_p0930_replacement_history(uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0930_replacement_history(uuid,uuid,bigint) TO service_role;
