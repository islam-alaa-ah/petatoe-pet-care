-- P09.13: private, read-only canonical queue/ledger adapter.
-- No reservation, dispatch, or completion privilege is granted.
CREATE SCHEMA IF NOT EXISTS petatoe_p0913;
REVOKE ALL ON SCHEMA petatoe_p0913 FROM PUBLIC, anon, authenticated, service_role;
CREATE FUNCTION petatoe_p0913.read_issue(p_issue uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO ''
AS $body$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE;
s public.daftra_integration_settings%ROWTYPE;
members uuid[]; canonical uuid[]; group_ids uuid[]; plan jsonb; f record;
client_count bigint; client_id bigint; source_count bigint; source_id bigint;
line_count bigint; matched_count bigint; receipts jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','NOT_FOUND','dispatchAllowed',false); END IF;
 IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN
 RETURN jsonb_build_object('status','SNAPSHOT_HOLD','dispatchAllowed',false); END IF;
 SELECT array_agg(v.visit_id ORDER BY v.visit_id) INTO members FROM public.daftra_invoice_issue_request_visits v WHERE v.issue_request_id=q.id;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO canonical FROM unnest(q.visit_ids) v;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO group_ids FROM unnest(public.get_installation_execution_group_visit_ids(q.request_id,q.anchor_visit_id)) v;
 IF cardinality(canonical) IS DISTINCT FROM cardinality(q.visit_ids) OR canonical IS DISTINCT FROM members OR canonical IS DISTINCT FROM group_ids OR NOT(q.anchor_visit_id=ANY(canonical)) THEN RETURN jsonb_build_object('status','MEMBERSHIP_HOLD','dispatchAllowed',false); END IF;
 IF (SELECT count(*) FROM public.installation_execution_visits v WHERE v.id=ANY(canonical) AND v.installation_request_id=q.request_id AND v.status='مؤكدة' AND v.confirmed_at IS NOT NULL AND (v.completed_at AT TIME ZONE 'Asia/Riyadh')::date=(q.snapshot->>'executionDate')::date AND v.installation_team_id=(q.snapshot->>'teamId')::uuid) IS DISTINCT FROM cardinality(canonical)::bigint THEN RETURN jsonb_build_object('status','VISIT_HOLD','dispatchAllowed',false); END IF;
 SELECT * INTO STRICT f FROM public.get_installation_execution_group_invoice_financials(q.request_id,q.anchor_visit_id);
 SELECT count(*),min(d.daftra_id) INTO client_count,client_id FROM public.installation_requests r JOIN public.daftra_customer_links d ON d.crm_id=r.customer_id AND d.branch_id=1 WHERE r.id=q.request_id AND r.customer_id=(q.snapshot->>'customerId')::uuid;
 SELECT count(*),min(d.daftra_id) INTO source_count,source_id FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 WHERE h.installation_team_id=(q.snapshot->>'teamId')::uuid AND h.effective_from<=(q.snapshot->>'executionDate')::date AND (h.effective_to IS NULL OR h.effective_to>=(q.snapshot->>'executionDate')::date);
 SELECT count(*),count(*) FILTER (WHERE (SELECT count(*) FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(l->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active AND d.daftra_id>0)=1) INTO line_count,matched_count FROM jsonb_array_elements(q.snapshot->'lines') l;
 SELECT coalesce(jsonb_agg(jsonb_build_object('eventId',e.event_id,'amount',e.amount,'paymentMethod',e.payment_method,'collectedAt',e.collected_at,'visitIds',e.visit_ids) ORDER BY e.event_id),'[]'::jsonb) INTO receipts FROM public.installation_collection_receipt_evidence e WHERE e.request_id=q.request_id AND cardinality(e.visit_ids)>0 AND e.visit_ids<@canonical;
 plan:=public.daftra_p09_internal_invoice_plan(canonical);
 RETURN jsonb_build_object('status','READ_ONLY','issueId',q.id,'queueState',q.status,'mode',s.requested_mode,'settingsRevision',s.revision,'snapshotIntegrity',true,'membershipExact',true,'clientMappingMatched',client_count=1,'sourceMappingMatched',source_count=1,'lineCount',line_count,'matchedLineCount',matched_count,'financialTotalsMatch',f.invoice_amount IS NOT DISTINCT FROM (q.snapshot->>'net')::numeric AND f.final_amount_including_tax IS NOT DISTINCT FROM (q.snapshot->>'gross')::numeric,'receiptEvidenceMatch',receipts IS NOT DISTINCT FROM q.snapshot->'receipts','ledgerReason',plan->>'reason','ledgerState',plan->>'ledgerState','ledgerRevision',plan->'ledgerRevision','localInvoiceCount',(SELECT count(*) FROM public.sales_invoices i WHERE i.installation_request_id=q.request_id AND (i.installation_execution_visit_id IS NULL OR i.installation_execution_visit_id=ANY(canonical)) AND i.status IS DISTINCT FROM 'ملغاة'),'dispatchAllowed',false,'reservationAllowed',false,'localConfirmationAllowed',false);
END
$body$;
REVOKE ALL ON FUNCTION petatoe_p0913.read_issue(uuid) FROM PUBLIC,anon,authenticated,service_role;
-- Assert the known completed production record remains consistent without embedding its identity.
DO $test$
DECLARE q record; r jsonb;
BEGIN
 FOR q IN SELECT id FROM public.daftra_invoice_issue_requests WHERE status='complete' LOOP
 r:=petatoe_p0913.read_issue(q.id);
 IF r->>'status' IS DISTINCT FROM 'READ_ONLY' OR r->>'ledgerState' IS DISTINCT FROM 'complete' OR r->>'localInvoiceCount' IS DISTINCT FROM '1' OR r->>'dispatchAllowed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'P0913_COMPLETED_BASELINE_HOLD'; END IF;
 END LOOP;
END
$test$;
