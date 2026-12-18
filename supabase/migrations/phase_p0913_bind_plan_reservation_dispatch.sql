-- P09.13: connect the reviewed plan builder to the existing canonical ledger.
-- Reservation is internal; live dispatch remains behind the independent activation gate.
CREATE FUNCTION petatoe_p0913.reserve_issue(p_issue uuid,p_actor uuid,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO ''
AS $body$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; readiness jsonb; plan jsonb; reserved jsonb; stored jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR s.requested_mode NOT IN ('manual','simulation','live') THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 readiness:=petatoe_p0913.read_issue(p_issue);
 IF (readiness @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE OR coalesce((readiness->>'lineCount')::int,0)<1 OR readiness->>'lineCount' IS DISTINCT FROM readiness->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF (plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 reserved:=public.daftra_p0906_ledger_reserve('invoice',NULL,p_actor,plan,q.visit_ids);
 stored:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF stored->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR stored->'plan' IS DISTINCT FROM plan OR stored->>'operationId' IS DISTINCT FROM reserved->>'id' OR stored->>'fingerprint' IS DISTINCT FROM reserved->>'fingerprint' THEN RAISE EXCEPTION 'P0913_RESERVATION_INTEGRITY'; END IF;
 RETURN jsonb_build_object('operationId',reserved->'id','fingerprint',reserved->'fingerprint','state',reserved->'state','replay',reserved->'replay','dispatchAllowed',false);
END $body$;
REVOKE ALL ON FUNCTION petatoe_p0913.reserve_issue(uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
-- Replace the placeholder claim with a plan-bound transactional claim.
CREATE OR REPLACE FUNCTION petatoe_p0913.claim_reserved(p_issue uuid,p_actor uuid,p_operation uuid,p_fingerprint text,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO ''
AS $body$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; r jsonb; a petatoe_p0913.dispatch_claim%ROWTYPE; enabled_now boolean; expected_plan jsonb;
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
 r:=petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 IF r->>'operationId' IS DISTINCT FROM p_operation::text OR r->>'fingerprint' IS DISTINCT FROM p_fingerprint OR r->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'P0913_RESERVATION_CONFLICT'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 expected_plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF l.kind<>'invoice' OR l.state<>'reserved' OR l.revision<>0 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR l.plan IS DISTINCT FROM expected_plan THEN RAISE EXCEPTION 'P0913_LEDGER'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim WHERE operation_id=l.id OR issue_id=q.id) THEN RAISE EXCEPTION 'P0913_NO_REPLAY'; END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,0,l.fingerprint,p_actor,'claim');
 INSERT INTO petatoe_p0913.dispatch_claim(operation_id,issue_id,actor_id,fingerprint,settings_revision) VALUES(l.id,q.id,p_actor,l.fingerprint,p_revision) RETURNING * INTO a;
 RETURN jsonb_build_object('operationId',a.operation_id,'ticket',a.ticket,'fingerprint',a.fingerprint,'state','sent_unknown','dispatchAllowed',false,'consumeRequired',true);
END $body$;
REVOKE ALL ON FUNCTION petatoe_p0913.claim_reserved(uuid,uuid,uuid,text,bigint) FROM PUBLIC,anon,authenticated,service_role;
DO $test$
DECLARE q record; s record;
BEGIN
 SELECT requested_mode,revision INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 IF s.requested_mode='live' OR (SELECT enabled FROM petatoe_p0913.activation WHERE singleton) THEN RAISE EXCEPTION 'P0913_UNSAFE_BASELINE'; END IF;
 IF has_function_privilege('authenticated','petatoe_p0913.reserve_issue(uuid,uuid,bigint)','EXECUTE') OR has_function_privilege('anon','petatoe_p0913.reserve_issue(uuid,uuid,bigint)','EXECUTE') OR has_function_privilege('service_role','petatoe_p0913.reserve_issue(uuid,uuid,bigint)','EXECUTE') THEN RAISE EXCEPTION 'P0913_ACL'; END IF;
 SELECT id,actor_id INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE status='complete' ORDER BY created_at DESC LIMIT 1;
 BEGIN
 PERFORM petatoe_p0913.reserve_issue(q.id,q.actor_id,s.revision);
 RAISE EXCEPTION 'P0913_TEST_UNEXPECTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0913_SCOPE' THEN RAISE; END IF; END;
 BEGIN
 PERFORM petatoe_p0913.claim_reserved(q.id,q.actor_id,NULL,NULL,s.revision);
 RAISE EXCEPTION 'P0913_TEST_UNEXPECTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0913_DISPATCH_DISABLED' THEN RAISE; END IF; END;
END $test$;