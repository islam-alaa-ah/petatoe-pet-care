CREATE OR REPLACE FUNCTION petatoe_p0913.evidence_tick(p_probe boolean default false) returns text
language plpgsql set search_path='' as $$
declare j petatoe_p0913.evidence_job%rowtype; m petatoe_p0913.controlled_mode%rowtype;
 n uuid:=gen_random_uuid(); ts text; k text; sig text; rid bigint;
begin
 select * into strict j from petatoe_p0913.evidence_job where singleton for update;
 select * into strict m from petatoe_p0913.controlled_mode where singleton;
 if not j.enabled or not petatoe_p0913.controlled_mode_active(m.settings_revision)
 or exists(select from petatoe_p0913.activation where enabled)
 or exists(select from public.daftra_invoice_issue_requests where status='awaiting_issue')
 or exists(select from petatoe_p0913.controlled_live_scope where expires_at>now())
 or j.sent_at>now()-interval '2 minutes' then return 'idle';end if;
 if not p_probe and (not exists(select from public.installation_execution_visits where status='بانتظار التأكيد')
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
 -- Never change evidence while an authorization or issue is active. Recovery is a separate path.
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>now_at) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') THEN RAISE EXCEPTION 'P0918_ACTIVE_OPERATION_HOLD'; END IF;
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
 stores_in jsonb:=p_payload->'stores'; obs timestamptz; res jsonb;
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
 or b.refunds is distinct from (p_payload->'refunds') or b.credits is distinct from (p_payload->'credits')
 or stores_in is null or not exists(select from (select * from petatoe_p0913.expanded_stock_admin_baseline
 order by observed_at desc limit 1) s where s.stores=stores_in and s.username_sha256=b.username_sha256 and s.observed_at<obs)
 then return 'BASELINE_HOLD';end if;
 res:=petatoe_p0913.refresh_admin_evidence(j.revision,j.generation,obs,b.username_sha256,p_payload->'permissions',p_payload->'refunds',p_payload->'credits');
 if res->>'status' is distinct from 'VERIFIED' then raise exception 'verification failed';end if;
 insert into petatoe_p0913.expanded_stock_admin_baseline(settings_revision,observed_at,expires_at,username_sha256,evidence_sha256,stores,source)
 values(j.revision,obs,obs+interval '15 minutes',b.username_sha256,
 encode(sha256(convert_to(jsonb_build_object('revision',j.revision,'identity',b.username_sha256,'stores',stores_in,'observedAt',obs)::text,'UTF8')),'hex'),stores_in,'integration_readback');
 if petatoe_p0913.service_only_stock_expiry(j.revision) is distinct from obs+interval '15 minutes' then raise exception 'stock verification failed';end if;
 update petatoe_p0913.linked_audit_refresh_log set source='integration_readback' where observed_at=obs and issue_id=b.issue_id;
 if not found then raise exception 'missing log';end if;
 update petatoe_p0913.evidence_job set nonce=null,result='VERIFIED',verified_at=obs where singleton;
 return 'VERIFIED';
end $function$
;
DROP FUNCTION IF EXISTS public.daftra_p0930_replacement_history(uuid,uuid,bigint);
