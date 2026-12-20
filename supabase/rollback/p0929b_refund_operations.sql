-- P09.29B rollback: only before any return operation exists; preserve finance history.
BEGIN;
DO $b$ BEGIN IF EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations) THEN RAISE EXCEPTION 'P0929_ROLLBACK_HAS_OPERATIONS'; END IF; END $b$;
DROP TRIGGER p0929_receipt_return_fence ON petatoe_p0913.later_collection_receipts;
DROP FUNCTION petatoe_p0913.block_receipt_after_return();
DROP FUNCTION public.daftra_p0929_refund_port(uuid,uuid,bigint,text,jsonb);
DROP TABLE petatoe_p0913.refund_operations;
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
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(d) x WHERE x->>2<>'3') OR (SELECT count(DISTINCT x->>0) FROM jsonb_array_elements(d) x)<>jsonb_array_length(d) THEN RAISE EXCEPTION 'P0918_POSITIVE_CONTROL_HOLD'; END IF;
  FOR row_data IN SELECT x FROM jsonb_array_elements(d) x LOOP
   IF jsonb_typeof(row_data) IS DISTINCT FROM 'array' OR jsonb_array_length(row_data)<>9 OR coalesce(row_data->>0,'') !~ '^[1-9][0-9]{0,14}$' OR coalesce(row_data->>1,'') !~ '^[1-9][0-9]{0,14}$' OR coalesce(row_data->>2,'') !~ '^[1-9][0-9]{0,14}$' OR row_data->>3 IS DISTINCT FROM '1' OR row_data->>4 IS DISTINCT FROM typ OR coalesce(row_data->>5,'') NOT IN ('0','1') OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence e WHERE e.issue=b.issue_id AND (row_data->>7=e.remote_invoice::text OR row_data->>8=e.remote_invoice::text)) THEN RAISE EXCEPTION 'P0918_DOCUMENT_SCOPE_HOLD'; END IF;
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

COMMIT;
