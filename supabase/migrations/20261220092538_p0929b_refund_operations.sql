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

CREATE TABLE petatoe_p0913.refund_operations(
 issue uuid PRIMARY KEY REFERENCES public.daftra_invoice_issue_requests(id),
 id uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 local_invoice uuid NOT NULL UNIQUE REFERENCES public.sales_invoices(id),
 actor uuid NOT NULL,
 remote_invoice bigint NOT NULL UNIQUE CHECK(remote_invoice>0),
 fingerprint text NOT NULL CHECK(fingerprint ~ '^[a-f0-9]{64}$'),
 issue_date date NOT NULL,
 gross numeric(14,2) NOT NULL CHECK(gross>0),
 retained_amount numeric(14,2) NOT NULL CHECK(retained_amount>=0 AND retained_amount<=gross),
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 3 AND 300),
 plan jsonb NOT NULL CHECK(jsonb_typeof(plan)='object'),
 state text NOT NULL DEFAULT 'sent_unknown' CHECK(state IN ('sent_unknown','verified')),
 remote_refund bigint UNIQUE CHECK(remote_refund>0 AND remote_refund<>remote_invoice),
 refund_journal bigint UNIQUE CHECK(refund_journal>0),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 verified_at timestamptz,
 CHECK((state='sent_unknown' AND remote_refund IS NULL AND refund_journal IS NULL AND verified_at IS NULL) OR (state='verified' AND remote_refund IS NOT NULL AND refund_journal IS NOT NULL AND verified_at IS NOT NULL))
);
ALTER TABLE petatoe_p0913.refund_operations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.refund_operations FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.daftra_p0929_refund_port(p_actor uuid,p_issue uuid,p_revision bigint,p_action text,p_payload jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE s public.daftra_integration_settings%ROWTYPE;q public.daftra_invoice_issue_requests%ROWTYPE;f petatoe_p12.finalization_evidence%ROWTYPE;r petatoe_p0913.refund_operations%ROWTYPE;sc jsonb; i jsonb; gross numeric; paid numeric; active boolean; exists_row boolean; rid bigint; jid bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0929_DENIED' USING ERRCODE='42501';END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0929_REVISION';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0929_BUSY';END IF;
 SELECT * INTO STRICT f FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND approved_actor=p_actor;
 sc:=public.daftra_p0913_execution_port(p_actor,p_issue,'audit',p_revision);
 IF sc->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR sc#>>'{snapshot,ledgerState}' IS DISTINCT FROM 'complete' OR sc#>>'{snapshot,remoteId}' IS DISTINCT FROM f.remote_invoice::text OR sc#>>'{finalization,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text OR NOT EXISTS(SELECT 1 FROM public.sales_invoices v WHERE v.id=f.local_invoice AND v.installation_request_id=q.request_id AND v.status='صادرة' AND NOT v.is_without_invoice) THEN RAISE EXCEPTION 'P0929_SCOPE_HOLD';END IF;
 i:=sc#>'{snapshot,plan,intent}';gross:=(i->>'gross')::numeric;
 SELECT coalesce(sum((x->>'amount')::numeric),0) INTO paid FROM jsonb_array_elements(sc#>'{snapshot,plan,paymentEvents}') x;
 active:=petatoe_p0913.expanded_dispatch_active(p_revision) AND petatoe_p0913.controlled_mode_active(p_revision);
 SELECT * INTO r FROM petatoe_p0913.refund_operations WHERE issue=q.id FOR UPDATE;exists_row:=FOUND;
 IF p_action='status' AND p_payload IS NULL THEN
 IF active AND NOT exists_row AND NOT petatoe_p0913.controlled_coverage_fresh() THEN PERFORM petatoe_p0913.evidence_tick(true);END IF;
 RETURN jsonb_build_object('scope',sc,'active',active,'coverageFresh',petatoe_p0913.controlled_coverage_fresh(),'operation',CASE WHEN exists_row THEN jsonb_build_object('id',r.id,'state',r.state,'reference','PETATOE-RET-'||r.id::text,'date',r.issue_date,'gross',to_char(r.gross,'FM999999999999990.00'),'retained',to_char(r.retained_amount,'FM999999999999990.00'),'reason',r.reason,'plan',r.plan,'remoteRefund',r.remote_refund::text,'refundJournal',r.refund_journal::text) ELSE NULL END);
 END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'P0929_INPUT';END IF;
 IF p_action='claim' THEN
 IF NOT active OR exists_row OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE issue=q.id) OR NOT petatoe_p0913.controlled_coverage_fresh() OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929_CLAIM_HOLD';END IF;
 IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['date','gross','plan','reason','retained'] OR p_payload->>'gross' IS DISTINCT FROM to_char(gross,'FM999999999999990.00') OR p_payload->>'retained' IS DISTINCT FROM to_char(paid,'FM999999999999990.00') OR p_payload->>'date' IS DISTINCT FROM ((clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date)::text OR length(btrim(coalesce(p_payload->>'reason',''))) NOT BETWEEN 3 AND 300 OR jsonb_typeof(p_payload->'plan') IS DISTINCT FROM 'object' OR octet_length((p_payload->'plan')::text)>40000 THEN RAISE EXCEPTION 'P0929_CLAIM_INPUT';END IF;
 IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload->'plan') k) IS DISTINCT FROM ARRAY['client','discount','gross','invoiceDate','journal','lines','net','paid','remoteInvoice','source','store','vat'] OR p_payload#>>'{plan,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text OR p_payload#>>'{plan,client}' IS DISTINCT FROM i->>'clientId' OR p_payload#>>'{plan,gross}' IS DISTINCT FROM p_payload->>'gross' OR p_payload#>>'{plan,store}' IS DISTINCT FROM i->>'storeId' OR p_payload#>>'{plan,source}' IS DISTINCT FROM i->>'sourceId' OR p_payload#>>'{plan,invoiceDate}' IS DISTINCT FROM coalesce(i->>'invoiceDate',i->>'executionDate') OR (p_payload#>>'{plan,net}')::numeric IS DISTINCT FROM (i->>'net')::numeric OR (p_payload#>>'{plan,vat}')::numeric IS DISTINCT FROM (i->>'vat')::numeric OR p_payload#>>'{plan,journal,id}' IS DISTINCT FROM f.invoice_journal::text OR jsonb_typeof(p_payload#>'{plan,lines}') IS DISTINCT FROM 'array' OR jsonb_array_length(p_payload#>'{plan,lines}')<>jsonb_array_length(i->'lines') OR jsonb_typeof(p_payload#>'{plan,paid}') IS DISTINCT FROM 'array' OR jsonb_array_length(p_payload#>'{plan,paid}')<>jsonb_array_length(sc#>'{snapshot,plan,paymentEvents}') THEN RAISE EXCEPTION 'P0929_FROZEN_PLAN_HOLD';END IF;
 IF gross<=0 OR paid<0 OR paid>gross OR EXISTS(SELECT 1 FROM jsonb_array_elements(i->'lines') x WHERE (x->'stock' IS DISTINCT FROM 'false'::jsonb AND NOT (sc#>>'{snapshot,plan,schemaVersion}'='1' AND x->>'productId'='247' AND x->>'quantity'='1' AND NOT (x ? 'stock')))) THEN RAISE EXCEPTION 'P0929_SERVICE_ONLY_HOLD';END IF;
 INSERT INTO petatoe_p0913.refund_operations(issue,local_invoice,actor,remote_invoice,fingerprint,issue_date,gross,retained_amount,reason,plan)
 VALUES(q.id,f.local_invoice,p_actor,f.remote_invoice,sc#>>'{snapshot,fingerprint}',(p_payload->>'date')::date,gross,paid,btrim(p_payload->>'reason'),p_payload->'plan') RETURNING * INTO r;
 RETURN jsonb_build_object('claimed',true,'id',r.id,'state',r.state,'reference','PETATOE-RET-'||r.id::text,'date',r.issue_date,'gross',to_char(gross,'FM999999999999990.00'),'retained',to_char(paid,'FM999999999999990.00'),'reason',r.reason,'plan',r.plan,'remoteRefund',null,'refundJournal',null);
 ELSIF p_action='finalize' THEN
 IF NOT exists_row OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['id','reference','refundJournal','remoteRefund'] OR p_payload->>'id' IS DISTINCT FROM r.id::text OR p_payload->>'reference' IS DISTINCT FROM 'PETATOE-RET-'||r.id::text OR coalesce(p_payload->>'remoteRefund','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_payload->>'refundJournal','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0929_PROOF_HOLD';END IF;
 rid:=(p_payload->>'remoteRefund')::bigint;jid:=(p_payload->>'refundJournal')::bigint;
 IF r.fingerprint IS DISTINCT FROM sc#>>'{snapshot,fingerprint}' OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_invoice=rid OR invoice_journal=jid OR payment_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE payment_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE payment_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=jid) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=jid) THEN RAISE EXCEPTION 'P0929_PROOF_CONFLICT';END IF;
 IF r.state='verified' THEN IF r.remote_refund IS DISTINCT FROM rid OR r.refund_journal IS DISTINCT FROM jid THEN RAISE EXCEPTION 'P0929_PROOF_CONFLICT';END IF;RETURN jsonb_build_object('verified',true,'replay',true);END IF;
 UPDATE petatoe_p0913.refund_operations SET state='verified',remote_refund=rid,refund_journal=jid,verified_at=clock_timestamp() WHERE issue=q.id AND state='sent_unknown';
 RETURN jsonb_build_object('verified',true,'replay',false);
 END IF;
 RAISE EXCEPTION 'P0929_ACTION';
END $f$;
REVOKE ALL ON FUNCTION public.daftra_p0929_refund_port(uuid,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0929_refund_port(uuid,uuid,bigint,text,jsonb) TO service_role;
CREATE FUNCTION petatoe_p0913.block_receipt_after_return() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations WHERE issue=NEW.issue) THEN RAISE EXCEPTION 'P0929_REFUND_RECEIPT_FENCE';END IF;
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.block_receipt_after_return() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER p0929_receipt_return_fence BEFORE INSERT ON petatoe_p0913.later_collection_receipts FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.block_receipt_after_return();
