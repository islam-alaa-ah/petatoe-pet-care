-- P09.13: durable one-shot dispatch state, private and disabled by default.
CREATE TABLE petatoe_p0913.dispatch_claim (
 operation_id uuid PRIMARY KEY REFERENCES public.daftra_p0906_operation_ledger(id),
 issue_id uuid NOT NULL UNIQUE REFERENCES public.daftra_invoice_issue_requests(id),
 actor_id uuid NOT NULL,
 fingerprint text NOT NULL CHECK (fingerprint ~ '^[0-9a-f]{64}$'),
 settings_revision bigint NOT NULL CHECK(settings_revision>=0),
 ticket uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 claimed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 consumed_at timestamptz,
 CHECK(consumed_at IS NULL OR consumed_at>=claimed_at)
);
ALTER TABLE petatoe_p0913.dispatch_claim ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.dispatch_claim FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE petatoe_p0913.activation (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 enabled boolean NOT NULL DEFAULT false
);
INSERT INTO petatoe_p0913.activation(singleton,enabled) VALUES(true,false);
ALTER TABLE petatoe_p0913.activation ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.activation FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.claim_reserved(p_issue uuid,p_actor uuid,p_operation uuid,p_fingerprint text,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO ''
AS $body$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE;
s public.daftra_integration_settings%ROWTYPE; r jsonb; a petatoe_p0913.dispatch_claim%ROWTYPE; enabled_now boolean;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_ISOLATION'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF NOT enabled_now OR s.requested_mode<>'live' OR s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 r:=petatoe_p0913.read_issue(p_issue);
 IF (r @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0,"ledgerState":"reserved","ledgerRevision":0}') IS NOT TRUE OR (r->>'lineCount')::int<1 OR r->>'lineCount' IS DISTINCT FROM r->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 IF l.kind<>'invoice' OR l.state<>'reserved' OR l.revision<>0 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR l.plan->>'requestId' IS DISTINCT FROM q.request_id::text OR l.plan->>'anchorVisitId' IS DISTINCT FROM q.anchor_visit_id::text OR (l.plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR (public.daftra_p09_internal_invoice_plan(q.visit_ids)->>'operationId') IS DISTINCT FROM l.id::text THEN RAISE EXCEPTION 'P0913_LEDGER'; END IF;
 IF EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 -- Activation is intentionally impossible until a reviewed authoritative reservation adapter exists.
 RAISE EXCEPTION 'P0913_RESERVATION_ADAPTER_NOT_APPROVED';
END $body$;
REVOKE ALL ON FUNCTION petatoe_p0913.claim_reserved(uuid,uuid,uuid,text,bigint) FROM PUBLIC,anon,authenticated,service_role;
DO $test$
BEGIN
 IF (SELECT enabled FROM petatoe_p0913.activation WHERE singleton) THEN RAISE EXCEPTION 'P0913_UNSAFE_DEFAULT'; END IF;
 IF has_function_privilege('authenticated','petatoe_p0913.claim_reserved(uuid,uuid,uuid,text,bigint)','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.claim_reserved(uuid,uuid,uuid,text,bigint)','EXECUTE') OR has_function_privilege('service_role','petatoe_p0913.claim_reserved(uuid,uuid,uuid,text,bigint)','EXECUTE') THEN RAISE EXCEPTION 'P0913_ACL'; END IF;
 BEGIN
 PERFORM petatoe_p0913.claim_reserved(NULL,NULL,NULL,NULL,NULL);
 RAISE EXCEPTION 'P0913_TEST_UNEXPECTED';
 EXCEPTION WHEN raise_exception THEN
 IF SQLERRM<>'P0913_DISPATCH_DISABLED' THEN RAISE; END IF;
 END;
END $test$;
