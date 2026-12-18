-- P09.13: generic durable consumption of a previously authorized dispatch ticket.
CREATE FUNCTION petatoe_p0913.consume_ticket(p_issue uuid,p_operation uuid,p_actor uuid,p_ticket uuid,p_fingerprint text,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO ''
AS $body$
DECLARE s public.daftra_integration_settings%ROWTYPE; c petatoe_p0913.dispatch_claim%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; verified jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.requested_mode<>'live' OR s.revision IS DISTINCT FROM p_revision OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled FOR SHARE) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 SELECT * INTO STRICT c FROM petatoe_p0913.dispatch_claim WHERE operation_id=p_operation FOR UPDATE;
 IF c.issue_id IS DISTINCT FROM p_issue OR c.actor_id IS DISTINCT FROM p_actor OR c.ticket IS DISTINCT FROM p_ticket OR c.fingerprint IS DISTINCT FROM p_fingerprint OR c.settings_revision IS DISTINCT FROM p_revision OR c.consumed_at IS NOT NULL OR c.claimed_at<=clock_timestamp()-interval '20 seconds' THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 IF l.kind<>'invoice' OR l.state<>'sent_unknown' OR l.revision<>1 OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint OR q.actor_id IS DISTINCT FROM p_actor OR q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR (l.plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_SCOPE_CHANGED'; END IF;
 verified:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF verified->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR verified->>'operationId' IS DISTINCT FROM l.id::text OR verified->>'fingerprint' IS DISTINCT FROM l.fingerprint THEN RAISE EXCEPTION 'P0913_PLAN_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 UPDATE petatoe_p0913.dispatch_claim SET consumed_at=clock_timestamp() WHERE operation_id=p_operation AND consumed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_TICKET_INVALID_OR_CONSUMED'; END IF;
 RETURN jsonb_build_object('consumed',true,'operationId',l.id,'fingerprint',l.fingerprint,'plan',l.plan);
END $body$;
REVOKE ALL ON FUNCTION petatoe_p0913.consume_ticket(uuid,uuid,uuid,uuid,text,bigint) FROM PUBLIC,anon,authenticated,service_role;
DO $test$
BEGIN
 IF has_function_privilege('anon','petatoe_p0913.consume_ticket(uuid,uuid,uuid,uuid,text,bigint)','EXECUTE') OR has_function_privilege('authenticated','petatoe_p0913.consume_ticket(uuid,uuid,uuid,uuid,text,bigint)','EXECUTE') OR has_function_privilege('service_role','petatoe_p0913.consume_ticket(uuid,uuid,uuid,uuid,text,bigint)','EXECUTE') THEN RAISE EXCEPTION 'P0913_ACL'; END IF;
 BEGIN
 PERFORM petatoe_p0913.consume_ticket(NULL,NULL,NULL,NULL,NULL,NULL);
 RAISE EXCEPTION 'P0913_TEST_UNEXPECTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0913_DISPATCH_DISABLED' THEN RAISE; END IF; END;
END $test$;
