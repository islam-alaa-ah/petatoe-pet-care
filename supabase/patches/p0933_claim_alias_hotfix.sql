DO $guard$ BEGIN IF md5(pg_get_functiondef('petatoe_p0913.claim_reserved(uuid,uuid,uuid,text,bigint)'::regprocedure)) IS DISTINCT FROM '93159bae1ec184ead39eaa898918fbb3' THEN RAISE EXCEPTION 'P0933_CLAIM_BASELINE_CHANGED'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION petatoe_p0913.claim_reserved(p_issue uuid, p_actor uuid, p_operation uuid, p_fingerprint text, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; r jsonb; a petatoe_p0913.dispatch_claim%ROWTYPE; enabled_now boolean; expected_plan jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_ISOLATION'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision OR NOT ((enabled_now AND s.requested_mode='live') OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF petatoe_p0913.invoice_issue_p0932c(p_actor,p_issue) IS NOT TRUE THEN RAISE EXCEPTION 'P0913_ACTOR'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.status<>'awaiting_issue' OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_SCOPE'; END IF;
 r:=petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 IF r->>'operationId' IS DISTINCT FROM p_operation::text OR r->>'fingerprint' IS DISTINCT FROM p_fingerprint OR r->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'P0913_RESERVATION_CONFLICT'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 expected_plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF (expected_plan->>'schemaVersion'='3' OR expected_plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4')) AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0921_DISCOUNT_CONTROLLED_ONLY'; END IF;
 IF l.kind<>'invoice' OR l.state<>'reserved' OR l.revision<>0 OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit audit_row WHERE audit_row.operation_id=l.id AND audit_row.revision=0 AND audit_row.event='reserved' AND audit_row.fingerprint=l.fingerprint AND audit_row.actor_id=l.actor_id) OR l.fingerprint IS DISTINCT FROM p_fingerprint OR l.plan IS DISTINCT FROM expected_plan THEN RAISE EXCEPTION 'P0913_LEDGER'; END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim WHERE operation_id=l.id OR issue_id=q.id) THEN RAISE EXCEPTION 'P0913_NO_REPLAY'; END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,0,l.fingerprint,p_actor,'claim');
 INSERT INTO petatoe_p0913.dispatch_claim(operation_id,issue_id,actor_id,fingerprint,settings_revision) VALUES(l.id,q.id,p_actor,l.fingerprint,p_revision) RETURNING * INTO a;
 RETURN jsonb_build_object('operationId',a.operation_id,'ticket',a.ticket,'fingerprint',a.fingerprint,'state','sent_unknown','dispatchAllowed',false,'consumeRequired',true);
END $function$
;
