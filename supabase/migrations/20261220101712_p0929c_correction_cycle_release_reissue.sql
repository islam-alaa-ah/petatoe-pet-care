-- P09.29C: durable correction lineage and exact receipt reversal evidence.
-- No source appointment is unlocked, changed or reissued by this migration.
CREATE TABLE petatoe_p0913.correction_cycles (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 original_issue uuid NOT NULL UNIQUE REFERENCES public.daftra_invoice_issue_requests(id),
 request_id uuid NOT NULL REFERENCES public.installation_requests(id),
 original_operation uuid NOT NULL UNIQUE REFERENCES public.daftra_p0906_operation_ledger(id),
 original_invoice uuid NOT NULL UNIQUE REFERENCES public.sales_invoices(id),
 original_remote bigint NOT NULL UNIQUE CHECK(original_remote>0),
 original_journal bigint NOT NULL UNIQUE CHECK(original_journal>0),
 original_fingerprint text NOT NULL CHECK(original_fingerprint ~ '^[a-f0-9]{64}$'),
 previous_cycle uuid UNIQUE REFERENCES petatoe_p0913.correction_cycles(id),
 generation integer NOT NULL CHECK(generation>0),
 visit_ids uuid[] NOT NULL CHECK(cardinality(visit_ids) BETWEEN 1 AND 100 AND array_position(visit_ids,NULL::uuid) IS NULL),
 origin jsonb NOT NULL CHECK(jsonb_typeof(origin)='object'),
 origin_sha256 text NOT NULL CHECK(origin_sha256=encode(sha256(convert_to(origin::text,'UTF8')),'hex')),
 gross numeric(14,2) NOT NULL CHECK(gross>0),
 collected numeric(14,2) NOT NULL CHECK(collected>=0 AND collected<=gross),
 receipt_count integer NOT NULL CHECK(receipt_count BETWEEN 0 AND 40),
 reversal_plan jsonb NOT NULL CHECK(jsonb_typeof(reversal_plan)='object' AND octet_length(reversal_plan::text)<=65536),
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 3 AND 300),
 actor uuid NOT NULL,
 issue_date date NOT NULL,
 state text NOT NULL DEFAULT 'reserved' CHECK(state IN ('reserved','financial_verified','released')),
 remote_refund bigint UNIQUE CHECK(remote_refund>0 AND remote_refund<>original_remote),
 refund_journal bigint UNIQUE CHECK(refund_journal>0 AND refund_journal<>original_journal),
 financial_verified_at timestamptz,
 release_at timestamptz,
 receipt_boundary bigint CHECK(receipt_boundary>=0),
 replacement_issue uuid UNIQUE REFERENCES public.daftra_invoice_issue_requests(id),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(request_id,generation),
 CHECK((state='reserved' AND remote_refund IS NULL AND refund_journal IS NULL AND financial_verified_at IS NULL AND release_at IS NULL AND receipt_boundary IS NULL AND replacement_issue IS NULL)
 OR (state='financial_verified' AND remote_refund IS NOT NULL AND refund_journal IS NOT NULL AND financial_verified_at IS NOT NULL AND release_at IS NULL AND receipt_boundary IS NULL AND replacement_issue IS NULL)
 OR (state='released' AND remote_refund IS NOT NULL AND refund_journal IS NOT NULL AND financial_verified_at IS NOT NULL AND release_at IS NOT NULL AND receipt_boundary IS NOT NULL)),
 CHECK(replacement_issue IS DISTINCT FROM original_issue)
);
CREATE UNIQUE INDEX p0929c_one_unreplaced_cycle ON petatoe_p0913.correction_cycles(request_id) WHERE replacement_issue IS NULL;
ALTER TABLE petatoe_p0913.correction_cycles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.correction_cycles FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE petatoe_p0913.correction_receipts (
 cycle_id uuid NOT NULL REFERENCES petatoe_p0913.correction_cycles(id),
 original_payment bigint PRIMARY KEY CHECK(original_payment>0),
 original_journal bigint NOT NULL UNIQUE CHECK(original_journal>0),
 amount numeric(14,2) NOT NULL CHECK(amount>0),
 method text NOT NULL CHECK(method IN ('cash','bank','manual_payment_20')),
 treasury_id bigint NOT NULL CHECK((method='cash' AND treasury_id=1) OR (method IN ('bank','manual_payment_20') AND treasury_id=2)),
 original_date date NOT NULL,
 original_reference text NOT NULL CHECK(length(original_reference) BETWEEN 1 AND 200),
 reverse_payment bigint UNIQUE CHECK(reverse_payment>0 AND reverse_payment<>original_payment),
 reverse_journal bigint UNIQUE CHECK(reverse_journal>0 AND reverse_journal<>original_journal),
 reverse_reference text UNIQUE,
 reversed_at timestamptz,
 CHECK((reverse_payment IS NULL AND reverse_journal IS NULL AND reverse_reference IS NULL AND reversed_at IS NULL)
 OR (reverse_payment IS NOT NULL AND reverse_journal IS NOT NULL AND reverse_reference IS NOT NULL AND reversed_at IS NOT NULL))
);
ALTER TABLE petatoe_p0913.correction_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.correction_receipts FROM PUBLIC,anon,authenticated,service_role;

-- Stable original receipt manifest from the locally proven issue, never from
-- a browser-supplied amount. Includes completed later collections.
CREATE FUNCTION petatoe_p0913.correction_receipt_manifest(p_issue uuid,p_scope jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path='' AS $f$
DECLARE f petatoe_p12.finalization_evidence%ROWTYPE; x jsonb; events jsonb; out_rows jsonb:='[]'; orig jsonb; l record; total numeric;
BEGIN
 SELECT * INTO STRICT f FROM petatoe_p12.finalization_evidence WHERE issue=p_issue;
 events:=p_scope#>'{snapshot,plan,paymentEvents}';
 IF p_scope->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR p_scope#>>'{snapshot,plan,issueRequestId}' IS DISTINCT FROM p_issue::text OR jsonb_typeof(events) IS DISTINCT FROM 'array' OR jsonb_array_length(events)>20 THEN RAISE EXCEPTION 'P0929C_ORIGINAL_SCOPE';END IF;
 IF p_scope#>>'{snapshot,plan,intent,roundingContract}'='EXPANDED_COLLECTION_V4' THEN
  IF f.remote_payment IS NOT NULL OR f.payment_journal IS NOT NULL THEN RAISE EXCEPTION 'P0929C_RECEIPT_SCOPE';END IF;
  SELECT coalesce(jsonb_agg(e.proof ORDER BY e.event_id),'[]'::jsonb) INTO orig FROM petatoe_p0913.collection_payment_evidence e WHERE e.issue=p_issue;
  IF jsonb_array_length(orig)<>jsonb_array_length(events) OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.collection_finalization c WHERE c.issue=p_issue AND c.payment_count=jsonb_array_length(orig) AND c.gross=(p_scope#>>'{snapshot,plan,intent,gross}')::numeric AND c.collected=coalesce((SELECT sum((z->>'amount')::numeric) FROM jsonb_array_elements(events) z),0)) THEN RAISE EXCEPTION 'P0929C_RECEIPT_SCOPE';END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(events) e WHERE (SELECT count(*) FROM jsonb_array_elements(orig) z WHERE z->>'reference'=e->>'reference' AND (z->>'amount')::numeric=(e->>'amount')::numeric AND z->>'method'=e->>'method' AND z->>'treasuryId'=e->>'treasuryId' AND z->>'date'=e->>'date')<>1) THEN RAISE EXCEPTION 'P0929C_RECEIPT_MISMATCH';END IF;
 ELSE
  IF jsonb_array_length(events)<>1 OR f.remote_payment IS NULL OR f.payment_journal IS NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE issue=p_issue) THEN RAISE EXCEPTION 'P0929C_RECEIPT_SCOPE';END IF;
  orig:=jsonb_build_array(events->0||jsonb_build_object('remotePayment',f.remote_payment::text,'paymentJournal',f.payment_journal::text));
 END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE issue=p_issue AND state IS DISTINCT FROM 'complete') OR (SELECT count(*) FROM petatoe_p0913.later_collection_receipts WHERE issue=p_issue)>20 THEN RAISE EXCEPTION 'P0929C_LATER_PENDING';END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(orig) LOOP
  out_rows:=out_rows||jsonb_build_array(jsonb_build_object('remotePayment',x->>'remotePayment','paymentJournal',x->>'paymentJournal','amount',to_char((x->>'amount')::numeric,'FM999999999999990.00'),'method',x->>'method','treasuryId',x->>'treasuryId','date',x->>'date','reference',x->>'reference'));
 END LOOP;
 FOR l IN SELECT * FROM petatoe_p0913.later_collection_receipts WHERE issue=p_issue ORDER BY created_at,id LOOP
  out_rows:=out_rows||jsonb_build_array(jsonb_build_object('remotePayment',l.remote_payment::text,'paymentJournal',l.payment_journal::text,'amount',to_char(l.amount,'FM999999999999990.00'),'method',l.method,'treasuryId',l.treasury_id::text,'date',l.paid_date::text,'reference','PETATOE-PAY-'||l.id::text));
 END LOOP;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(out_rows) z WHERE coalesce(z->>'remotePayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(z->>'paymentJournal','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(z->>'reference','')='' OR coalesce(z->>'amount','') !~ '^[0-9]{1,12}[.][0-9]{2}$' OR (z->>'amount')::numeric<=0 OR z->>'method' NOT IN ('cash','bank','manual_payment_20') OR z->>'treasuryId' IS DISTINCT FROM CASE WHEN z->>'method'='cash' THEN '1' ELSE '2' END OR z->>'paymentJournal'=f.invoice_journal::text OR coalesce(z->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') OR (SELECT count(DISTINCT z->>'remotePayment') FROM jsonb_array_elements(out_rows) z)<>jsonb_array_length(out_rows) OR (SELECT count(DISTINCT z->>'paymentJournal') FROM jsonb_array_elements(out_rows) z)<>jsonb_array_length(out_rows) OR (SELECT count(DISTINCT z->>'reference') FROM jsonb_array_elements(out_rows) z)<>jsonb_array_length(out_rows) THEN RAISE EXCEPTION 'P0929C_RECEIPT_MISMATCH';END IF;
 SELECT coalesce(sum((z->>'amount')::numeric),0) INTO total FROM jsonb_array_elements(out_rows) z;
 IF total>(p_scope#>>'{snapshot,plan,intent,gross}')::numeric THEN RAISE EXCEPTION 'P0929C_RECEIPT_TOTAL';END IF;
 RETURN out_rows;
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.correction_receipt_manifest(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Read the immutable issue, all relevant source rows, and original membership
-- before any financial reversal. Source values remain untouched.
CREATE FUNCTION petatoe_p0913.correction_origin(p_actor uuid,p_issue uuid,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $f$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; s jsonb; ids uuid[]; m jsonb; src jsonb; prev petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0929C_BUSY';END IF;
 SELECT * INTO STRICT f FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND approved_actor=p_actor AND electronic_status='Valid';
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=f.operation AND kind='invoice' AND state='complete' AND remote_id=f.remote_invoice AND plan->>'issueRequestId'=q.id::text;
 s:=public.daftra_p0913_execution_port(p_actor,p_issue,'audit',p_revision);
 IF s->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR s#>>'{snapshot,fingerprint}' IS DISTINCT FROM l.fingerprint OR s#>>'{snapshot,operationId}' IS DISTINCT FROM l.id::text OR s#>>'{finalization,remoteInvoice}' IS DISTINCT FROM f.remote_invoice::text OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0929C_ORIGIN_INTEGRITY';END IF;
 SELECT array_agg(x ORDER BY x) INTO ids FROM unnest(q.visit_ids) x;
 IF ids IS DISTINCT FROM (SELECT array_agg(visit_id ORDER BY visit_id) FROM public.daftra_invoice_issue_request_visits WHERE issue_request_id=q.id) OR ids IS DISTINCT FROM (SELECT array_agg(visit_id ORDER BY visit_id) FROM public.daftra_p0906_operation_visits WHERE operation_id=l.id) OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=q.request_id AND id=ANY(ids) AND status='مؤكدة')<>cardinality(ids) OR NOT EXISTS(SELECT 1 FROM public.sales_invoices WHERE id=f.local_invoice AND installation_request_id=q.request_id AND status='صادرة' AND NOT is_without_invoice) THEN RAISE EXCEPTION 'P0929C_ORIGIN_MEMBERSHIP';END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations WHERE issue=q.id) THEN RAISE EXCEPTION 'P0929C_LEGACY_REFUND_HOLD';END IF;
 SELECT * INTO prev FROM petatoe_p0913.correction_cycles WHERE replacement_issue=q.id AND state='released';
 IF EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.request_id=q.request_id AND c.id IS DISTINCT FROM prev.id AND c.replacement_issue IS NULL AND c.original_issue<>q.id) THEN RAISE EXCEPTION 'P0929C_OTHER_CYCLE';END IF;
 m:=petatoe_p0913.correction_receipt_manifest(q.id,s);
 src:=jsonb_build_object('request',(SELECT to_jsonb(r) FROM public.installation_requests r WHERE id=q.request_id),
 'issue',to_jsonb(q),'ledger',to_jsonb(l),'finalization',to_jsonb(f),'activeVisitIds',to_jsonb(ids),
 'ledgerAudit',(SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.revision),'[]'::jsonb) FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id),
 'issueMembership',(SELECT jsonb_agg(to_jsonb(a) ORDER BY a.visit_id) FROM public.daftra_invoice_issue_request_visits a WHERE a.issue_request_id=q.id),
 'operationMembership',(SELECT jsonb_agg(to_jsonb(a) ORDER BY a.visit_id) FROM public.daftra_p0906_operation_visits a WHERE a.operation_id=l.id),
 'visits',(SELECT coalesce(jsonb_agg(to_jsonb(v) ORDER BY v.id),'[]'::jsonb) FROM public.installation_execution_visits v WHERE v.installation_request_id=q.request_id),
 'services',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]'::jsonb) FROM public.installation_request_services x WHERE x.installation_request_id=q.request_id),
 'visitServices',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]'::jsonb) FROM public.installation_execution_visit_services x JOIN public.installation_execution_visits v ON v.id=x.visit_id WHERE v.installation_request_id=q.request_id),
 'collection',(SELECT to_jsonb(c) FROM public.installation_request_collection c WHERE c.installation_request_id=q.request_id),
 'invoice',(SELECT to_jsonb(i) FROM public.sales_invoices i WHERE i.id=f.local_invoice),
 'completionReports',(SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.id),'[]'::jsonb) FROM public.installation_completion_reports c WHERE c.installation_request_id=q.request_id),
 'collectionEvents',(SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.event_id),'[]'::jsonb) FROM public.installation_collection_events e WHERE e.request_id=q.request_id),
 'receiptEvidence',(SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.event_id),'[]'::jsonb) FROM public.installation_collection_receipt_evidence e WHERE e.request_id=q.request_id),
 'paymentManifest',m,
 'stockPending',(SELECT to_jsonb(i) FROM petatoe_p0913.inventory_dispatch_pending i WHERE i.issue=q.id),
 'stockEvidence',(SELECT to_jsonb(i) FROM petatoe_p0913.inventory_finalization_evidence i WHERE i.issue=q.id),
 'warehouseActions',(SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY i.id),'[]'::jsonb) FROM petatoe_p0913.warehouse_actions i WHERE i.issue=q.id),
 'laterReceipts',(SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY i.id),'[]'::jsonb) FROM petatoe_p0913.later_collection_receipts i WHERE i.issue=q.id));
 RETURN jsonb_build_object('origin',src,'originSha256',encode(sha256(convert_to(src::text,'UTF8')),'hex'),'previousCycle',prev.id,'generation',coalesce(prev.generation,0)+1,'receipts',m,'gross',to_char((l.plan#>>'{intent,gross}')::numeric,'FM999999999999990.00'),'collected',to_char(coalesce((SELECT sum((x->>'amount')::numeric) FROM jsonb_array_elements(m) x),0),'FM999999999999990.00'));
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.correction_origin(uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;

-- Release is intentionally NOT implemented here. This service-only port
-- persists a single claim and exact verified financial proofs, but never
-- opens a visit or authorizes a refund POST from the browser.
CREATE FUNCTION public.daftra_p0929_correction_port(p_actor uuid,p_issue uuid,p_revision bigint,p_action text,p_payload jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; o jsonb; x jsonb; m jsonb; plan jsonb; rr bigint; rj bigint; pay bigint; pj bigint; rc petatoe_p0913.correction_receipts%ROWTYPE;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0929C_DENIED' USING ERRCODE='42501';END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'P0929C_REVISION';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status='complete';
 IF current_setting('transaction_isolation')<>'read committed' OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0929C_BUSY';END IF;
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE original_issue=q.id FOR UPDATE;
 IF p_action='status' AND p_payload IS NULL THEN
  IF c.id IS NULL THEN RETURN jsonb_build_object('state','none','origin',petatoe_p0913.correction_origin(p_actor,q.id,p_revision),'dispatchAllowed',false,'unlockAllowed',false);END IF;
  IF c.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(c.origin::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0929C_ARCHIVE_INTEGRITY';END IF;
  RETURN jsonb_build_object('state',c.state,'cycleId',c.id,'generation',c.generation,'reference','PETATOE-RET-'||c.id::text,'originSha256',c.origin_sha256,'gross',to_char(c.gross,'FM999999999999990.00'),'collected',to_char(c.collected,'FM999999999999990.00'),'receiptCount',c.receipt_count,'refund',c.remote_refund::text,'refundJournal',c.refund_journal::text,'replacementIssue',c.replacement_issue,'dispatchAllowed',false,'unlockAllowed',false);
 END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'P0929C_INPUT';END IF;
 IF p_action='reserve' THEN
  IF c.id IS NOT NULL OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.controlled_mode_active(p_revision) OR NOT petatoe_p0913.controlled_coverage_fresh() OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929C_RESERVE_HOLD';END IF;
  IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['date','originSha256','plan','reason'] OR p_payload->>'date' IS DISTINCT FROM ((clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date)::text OR length(btrim(coalesce(p_payload->>'reason',''))) NOT BETWEEN 3 AND 300 THEN RAISE EXCEPTION 'P0929C_INPUT';END IF;
  o:=petatoe_p0913.correction_origin(p_actor,q.id,p_revision);m:=o->'receipts';plan:=p_payload->'plan';
  IF date_trunc('month',(q.snapshot->>'executionDate')::date::timestamp) IS DISTINCT FROM date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh') OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.installation_request_id=q.request_id AND NOT(v.id=ANY(q.visit_ids))) THEN RAISE EXCEPTION 'P0929C_CORRECTION_SCOPE_NOT_READY';END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(o#>'{origin,ledger,plan,intent,lines}') line_row WHERE line_row->'stock' IS DISTINCT FROM 'false'::jsonb AND NOT (o#>>'{origin,ledger,plan,schemaVersion}'='1' AND line_row->>'productId'='247' AND line_row->>'quantity'='1' AND NOT(line_row ? 'stock'))) OR o#>'{origin,stockPending}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,stockEvidence}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,warehouseActions}' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'P0929C_STOCK_REVERSAL_NOT_READY';END IF;
  IF p_payload->>'originSha256' IS DISTINCT FROM o->>'originSha256' OR plan->>'contract' IS DISTINCT FROM 'FULL_RECEIPT_REVERSAL_V1' OR plan->>'remoteInvoice' IS DISTINCT FROM o#>>'{origin,finalization,remote_invoice}' OR plan->>'originalInvoiceJournal' IS DISTINCT FROM o#>>'{origin,finalization,invoice_journal}' OR plan->>'clientId' IS DISTINCT FROM o#>>'{origin,ledger,plan,intent,clientId}' OR plan->>'gross' IS DISTINCT FROM o->>'gross' OR plan->>'reversedTotal' IS DISTINCT FROM o->>'collected' OR (plan->>'uncollected')::numeric IS DISTINCT FROM (o->>'gross')::numeric-(o->>'collected')::numeric OR jsonb_typeof(plan->'payments') IS DISTINCT FROM 'array' OR jsonb_array_length(plan->'payments')<>jsonb_array_length(m) OR EXISTS(SELECT 1 FROM jsonb_array_elements(m) z WHERE (SELECT count(*) FROM jsonb_array_elements(plan->'payments') y WHERE (y-ARRAY['clientAccount','treasuryAccount'])=z AND coalesce(y->>'clientAccount','') ~ '^[1-9][0-9]{0,14}$' AND coalesce(y->>'treasuryAccount','') ~ '^[1-9][0-9]{0,14}$' AND y->>'clientAccount'<>y->>'treasuryAccount')<>1) THEN RAISE EXCEPTION 'P0929C_PLAN_MISMATCH';END IF;
  INSERT INTO petatoe_p0913.correction_cycles(original_issue,request_id,original_operation,original_invoice,original_remote,original_journal,original_fingerprint,previous_cycle,generation,visit_ids,origin,origin_sha256,gross,collected,receipt_count,reversal_plan,reason,actor,issue_date)
  VALUES(q.id,q.request_id,(o#>>'{origin,ledger,id}')::uuid,(o#>>'{origin,finalization,local_invoice}')::uuid,(o#>>'{origin,finalization,remote_invoice}')::bigint,(o#>>'{origin,finalization,invoice_journal}')::bigint,o#>>'{origin,ledger,fingerprint}',(o->>'previousCycle')::uuid,(o->>'generation')::int,q.visit_ids,o->'origin',o->>'originSha256',(o->>'gross')::numeric,(o->>'collected')::numeric,jsonb_array_length(m),plan,btrim(p_payload->>'reason'),p_actor,(p_payload->>'date')::date) RETURNING * INTO c;
  INSERT INTO petatoe_p0913.correction_receipts(cycle_id,original_payment,original_journal,amount,method,treasury_id,original_date,original_reference)
  SELECT c.id,(z->>'remotePayment')::bigint,(z->>'paymentJournal')::bigint,(z->>'amount')::numeric,z->>'method',(z->>'treasuryId')::bigint,(z->>'date')::date,z->>'reference' FROM jsonb_array_elements(m) z;
  RETURN jsonb_build_object('reserved',true,'cycleId',c.id,'reference','PETATOE-RET-'||c.id::text,'originSha256',c.origin_sha256,'dispatchAllowed',false,'unlockAllowed',false);
 ELSIF p_action='verify_financial' THEN
  IF c.id IS NULL OR c.state NOT IN ('reserved','financial_verified') OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['cycleId','payments','reference','refund','refundJournal','reversedTotal'] OR p_payload->>'cycleId' IS DISTINCT FROM c.id::text OR p_payload->>'reference' IS DISTINCT FROM 'PETATOE-RET-'||c.id::text OR p_payload->>'reversedTotal' IS DISTINCT FROM to_char(c.collected,'FM999999999999990.00') OR coalesce(p_payload->>'refund','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(p_payload->>'refundJournal','') !~ '^[1-9][0-9]{0,14}$' OR jsonb_typeof(p_payload->'payments') IS DISTINCT FROM 'array' OR jsonb_array_length(p_payload->'payments')<>c.receipt_count THEN RAISE EXCEPTION 'P0929C_PROOF_HOLD';END IF;
  rr:=(p_payload->>'refund')::bigint;rj:=(p_payload->>'refundJournal')::bigint;
  IF c.state='reserved' THEN
   o:=petatoe_p0913.correction_origin(p_actor,q.id,p_revision);
   IF o->>'originSha256' IS DISTINCT FROM c.origin_sha256 THEN RAISE EXCEPTION 'P0929C_ORIGIN_CHANGED';END IF;
  ELSIF c.remote_refund IS DISTINCT FROM rr OR c.refund_journal IS DISTINCT FROM rj THEN RAISE EXCEPTION 'P0929C_PROOF_CONFLICT';END IF;
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_invoice=rr OR invoice_journal=rj OR payment_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE payment_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE payment_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations WHERE remote_refund=rr OR refund_journal=rj) OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_receipts WHERE original_journal=rj OR reverse_journal=rj) THEN RAISE EXCEPTION 'P0929C_PROOF_CONFLICT';END IF;
  FOR x IN SELECT value FROM jsonb_array_elements(p_payload->'payments') LOOP
   IF (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(x) k) IS DISTINCT FROM ARRAY['amount','date','method','originalJournal','originalPayment','reference','reverseJournal','reversePayment','treasuryId'] OR coalesce(x->>'originalPayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(x->>'reversePayment','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(x->>'reverseJournal','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0929C_PAYMENT_PROOF';END IF;
   SELECT * INTO STRICT rc FROM petatoe_p0913.correction_receipts WHERE cycle_id=c.id AND original_payment=(x->>'originalPayment')::bigint FOR UPDATE;
   pay:=(x->>'reversePayment')::bigint;pj:=(x->>'reverseJournal')::bigint;
   IF x->>'originalJournal' IS DISTINCT FROM rc.original_journal::text OR x->>'amount' IS DISTINCT FROM to_char(rc.amount,'FM999999999999990.00') OR x->>'method' IS DISTINCT FROM rc.method OR x->>'treasuryId' IS DISTINCT FROM rc.treasury_id::text OR x->>'date' IS DISTINCT FROM c.issue_date::text OR x->>'reference' IS DISTINCT FROM 'PETATOE-REV-'||c.id::text||'-'||rc.original_payment::text OR pj=rj OR EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE remote_payment=pay OR invoice_journal=pj OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.collection_payment_evidence WHERE remote_payment=pay OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts WHERE remote_payment=pay OR payment_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE stock_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE stock_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.refund_operations WHERE refund_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE original_journal=pj OR refund_journal=pj) OR EXISTS(SELECT 1 FROM petatoe_p0913.correction_receipts WHERE original_payment=pay OR original_journal=pj) THEN RAISE EXCEPTION 'P0929C_PAYMENT_PROOF';END IF;
   IF rc.reverse_payment IS NOT NULL THEN
    IF rc.reverse_payment IS DISTINCT FROM pay OR rc.reverse_journal IS DISTINCT FROM pj OR rc.reverse_reference IS DISTINCT FROM x->>'reference' THEN RAISE EXCEPTION 'P0929C_PAYMENT_CONFLICT';END IF;
   ELSE
    UPDATE petatoe_p0913.correction_receipts SET reverse_payment=pay,reverse_journal=pj,reverse_reference=x->>'reference',reversed_at=clock_timestamp() WHERE original_payment=rc.original_payment;
   END IF;
  END LOOP;
  IF (SELECT count(DISTINCT z->>'originalPayment') FROM jsonb_array_elements(p_payload->'payments') z)<>c.receipt_count OR (SELECT count(*) FROM petatoe_p0913.correction_receipts WHERE cycle_id=c.id AND reverse_payment IS NOT NULL)<>c.receipt_count THEN RAISE EXCEPTION 'P0929C_PAYMENT_INCOMPLETE';END IF;
  UPDATE petatoe_p0913.correction_cycles SET state='financial_verified',remote_refund=rr,refund_journal=rj,financial_verified_at=coalesce(financial_verified_at,clock_timestamp()) WHERE id=c.id;
  RETURN jsonb_build_object('financialVerified',true,'replay',c.state='financial_verified','cycleId',c.id,'dispatchAllowed',false,'unlockAllowed',false);
 ELSIF p_action='release' THEN
  IF c.id IS NULL OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(p_payload) k) IS DISTINCT FROM ARRAY['cycleId'] OR p_payload->>'cycleId' IS DISTINCT FROM c.id::text THEN RAISE EXCEPTION 'P0929C_RELEASE_INPUT';END IF;
  RETURN petatoe_p0913.release_correction(p_actor,q.id,p_revision,c.id);
 END IF;
 RAISE EXCEPTION 'P0929C_ACTION';
END $f$;
REVOKE ALL ON FUNCTION public.daftra_p0929_correction_port(uuid,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0929_correction_port(uuid,uuid,bigint,text,jsonb) TO service_role;

-- Preserve the current receipt/return lock. A new reversal reservation also
-- fences future receipts, with the existing request-level lock in the port.
CREATE FUNCTION petatoe_p0913.block_later_receipt_during_correction() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE original_issue=NEW.issue) THEN RAISE EXCEPTION 'P0929C_RECEIPT_FENCE';END IF;
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.block_later_receipt_during_correction() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER p0929c_receipt_fence BEFORE INSERT ON petatoe_p0913.later_collection_receipts FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.block_later_receipt_during_correction();
CREATE FUNCTION petatoe_p0913.block_legacy_refund_during_correction() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE original_issue=NEW.issue) THEN RAISE EXCEPTION 'P0929C_LEGACY_REFUND_FENCE';END IF;
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.block_legacy_refund_during_correction() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER p0929c_legacy_refund_fence BEFORE INSERT ON petatoe_p0913.refund_operations FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.block_legacy_refund_during_correction();

-- A replacement uses a generation-specific ledger scope. The first issue
-- retains the exact historical hash. No membership is removed by installation.
CREATE FUNCTION petatoe_p0913.correction_invoice_scope(p_ids uuid[],p_issue text)
RETURNS text LANGUAGE plpgsql STABLE SET search_path='' AS $f$
DECLARE b text; c petatoe_p0913.correction_cycles%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE;
BEGIN
 b:='visits:'||encode(sha256(convert_to(array_to_string(p_ids,','),'UTF8')),'hex');
 IF p_issue IS NULL THEN RETURN b;END IF;
 IF p_issue !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'P0929C_ISSUE_ID';END IF;
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE replacement_issue=p_issue::uuid;
 IF NOT FOUND THEN RETURN b;END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue::uuid;
 IF c.state<>'released' OR q.request_id<>c.request_id OR (SELECT array_agg(x ORDER BY x) FROM unnest(q.visit_ids) x) IS DISTINCT FROM p_ids OR (SELECT array_agg(x ORDER BY x) FROM unnest(c.visit_ids) x) IS DISTINCT FROM p_ids THEN RAISE EXCEPTION 'P0929C_GENERATION_SCOPE';END IF;
 RETURN 'visits:'||encode(sha256(convert_to(array_to_string(p_ids,',')||':cycle:'||c.id::text,'UTF8')),'hex');
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.correction_invoice_scope(uuid[],text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.daftra_p0906_ledger_reserve(p_kind text, p_scope text, p_actor uuid, p_plan jsonb, p_visits uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE r public.daftra_p0906_operation_ledger%ROWTYPE; fp text; v uuid; canonical uuid[]; s text; initial_state text;
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('invoice','customer','transfer','issue','payment','refund') OR p_actor IS NULL OR jsonb_typeof(p_plan) IS DISTINCT FROM 'object' OR octet_length(p_plan::text)>65536 THEN RAISE EXCEPTION 'P0906_BAD_PLAN'; END IF;
 IF p_kind='invoice' THEN
   IF coalesce(cardinality(p_visits),0) NOT BETWEEN 1 AND 100 OR array_position(p_visits,NULL) IS NOT NULL THEN RAISE EXCEPTION 'P0906_BAD_VISITS'; END IF;
   SELECT array_agg(DISTINCT x ORDER BY x) INTO canonical FROM unnest(p_visits) x;
   IF cardinality(canonical)<>cardinality(p_visits) THEN RAISE EXCEPTION 'P0906_BAD_VISITS'; END IF;
   s:=petatoe_p0913.correction_invoice_scope(canonical,p_plan->>'issueRequestId');
 ELSIF p_kind IN ('payment','refund') THEN
   IF p_visits IS NOT NULL OR p_scope IS NOT NULL OR coalesce(p_plan->>'invoiceId','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'P0906_BAD_FINANCIAL_SCOPE'; END IF;
   IF p_kind='payment' THEN
     IF coalesce(p_plan->>'paymentIntentId','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'P0906_BAD_PAYMENT_INTENT'; END IF;
     s:='invoice:'||(p_plan->>'invoiceId')||':payment:'||(p_plan->>'paymentIntentId');
   ELSE
     s:='invoice:'||(p_plan->>'invoiceId')||':full-refund';
   END IF;
 ELSE
   IF p_visits IS NOT NULL OR p_scope IS NULL OR p_scope !~ '^[A-Za-z0-9:_-]{1,200}$' THEN RAISE EXCEPTION 'P0906_BAD_SCOPE'; END IF;
   s:=p_scope;
 END IF;
 fp:=encode(sha256(convert_to(jsonb_build_object('kind',p_kind,'scope',s,'plan',p_plan)::text,'UTF8')),'hex');
 -- Serializes same scope and visits across actors; transaction-scoped, no network inside locks.
 PERFORM pg_advisory_xact_lock(hashtextextended('p0906:'||p_kind||':'||s,0));
 IF p_kind='invoice' THEN
   FOREACH v IN ARRAY canonical LOOP
     PERFORM pg_advisory_xact_lock(hashtextextended('p0906:visit:'||v::text,0));
   END LOOP;
 END IF;
 SELECT * INTO r FROM public.daftra_p0906_operation_ledger WHERE kind=p_kind AND scope_key=s AND state NOT IN ('rejected','cancelled') AND (kind<>'transfer' OR state<>'complete') FOR UPDATE;
 IF FOUND THEN
   IF r.fingerprint IS DISTINCT FROM fp THEN RAISE EXCEPTION 'P0906_SCOPE_CONFLICT' USING ERRCODE='40001'; END IF;
   RETURN jsonb_build_object('id',r.id,'state',r.state,'revision',r.revision,'fingerprint',r.fingerprint,'replay',true,'dispatch_allowed',false);
 END IF;
 IF p_kind='invoice' AND EXISTS(SELECT 1 FROM public.daftra_p0906_operation_visits WHERE visit_id=ANY(canonical)) THEN RAISE EXCEPTION 'P0906_VISIT_ALREADY_RESERVED'; END IF;
 -- No remote adapter is included; this is an internal reservation contract only.
 initial_state:=CASE WHEN p_kind='transfer' THEN 'awaiting_approval' ELSE 'reserved' END;
 INSERT INTO public.daftra_p0906_operation_ledger(kind,scope_key,actor_id,plan,fingerprint,state) VALUES(p_kind,s,p_actor,p_plan,fp,initial_state) RETURNING * INTO r;
 IF p_kind='invoice' THEN INSERT INTO public.daftra_p0906_operation_visits(visit_id,operation_id) SELECT x,r.id FROM unnest(canonical) x; END IF;
 INSERT INTO public.daftra_p0906_operation_audit(operation_id,revision,event,actor_id,fingerprint) VALUES(r.id,0,r.state,p_actor,fp);
 RETURN jsonb_build_object('id',r.id,'state',r.state,'revision',0,'fingerprint',fp,'replay',false,'dispatch_allowed',false);
END $function$
;
CREATE OR REPLACE FUNCTION public.daftra_p09_internal_invoice_plan(p_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE ids uuid[]; owned uuid[]; n bigint; r public.daftra_p0906_operation_ledger%ROWTYPE; expected_scope text; expected_fp text;
BEGIN
 IF coalesce(cardinality(p_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_ids,NULL) IS NOT NULL THEN RETURN jsonb_build_object('reason','INVALID_VISITS'); END IF;
 SELECT array_agg(DISTINCT x ORDER BY x) INTO ids FROM unnest(p_ids) x;
 IF cardinality(ids)<>cardinality(p_ids) THEN RETURN jsonb_build_object('reason','INVALID_VISITS'); END IF;
 SELECT count(DISTINCT operation_id) INTO n FROM public.daftra_p0906_operation_visits WHERE visit_id=ANY(ids);
 IF n=0 THEN RETURN jsonb_build_object('reason','NO_EXISTING_OPERATION'); END IF;
 IF n<>1 THEN RETURN jsonb_build_object('reason','LEDGER_SCOPE_CONFLICT'); END IF;
 SELECT * INTO STRICT r FROM public.daftra_p0906_operation_ledger WHERE id=(SELECT DISTINCT operation_id FROM public.daftra_p0906_operation_visits WHERE visit_id=ANY(ids));
 SELECT array_agg(visit_id ORDER BY visit_id) INTO owned FROM public.daftra_p0906_operation_visits WHERE operation_id=r.id;
 expected_scope:=petatoe_p0913.correction_invoice_scope(ids,r.plan->>'issueRequestId');
 IF r.kind IS DISTINCT FROM 'invoice' OR owned IS DISTINCT FROM ids OR r.scope_key IS DISTINCT FROM expected_scope THEN RETURN jsonb_build_object('reason','LEDGER_SCOPE_CONFLICT'); END IF;
 IF r.state NOT IN ('reserved','sent_unknown','hold','remote_verified','complete') OR ((r.state IN ('remote_verified','complete')) IS DISTINCT FROM (r.remote_id IS NOT NULL)) THEN RETURN jsonb_build_object('reason','LEDGER_STATE_INVALID'); END IF;
 expected_fp:=encode(sha256(convert_to(jsonb_build_object('kind',r.kind,'scope',r.scope_key,'plan',r.plan)::text,'UTF8')),'hex');
 IF expected_fp IS DISTINCT FROM r.fingerprint THEN RETURN jsonb_build_object('reason','FINGERPRINT_MISMATCH'); END IF;
 IF NOT EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=r.id AND a.revision=0 AND a.event='reserved' AND a.fingerprint=r.fingerprint AND a.actor_id=r.actor_id)
 OR NOT EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=r.id AND a.revision=r.revision AND a.event=r.state AND a.fingerprint=r.fingerprint)
 OR (SELECT count(*) FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=r.id)<>r.revision+1
 OR EXISTS(SELECT 1 FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=r.id AND (a.revision<0 OR a.revision>r.revision OR a.fingerprint IS DISTINCT FROM r.fingerprint)) THEN RETURN jsonb_build_object('reason','AUDIT_MISMATCH'); END IF;
 RETURN jsonb_build_object('reason','STORED_PLAN_INTEGRITY_PASS','operationId',r.id,'scopeKey',r.scope_key,'fingerprint',r.fingerprint,'plan',r.plan,'ledgerRevision',r.revision,'ledgerState',r.state,'remoteId',r.remote_id);
END $function$
;

-- The old issue's immutable plan is addressable by issue ID, not by the
-- active visit slot which a later correction can reuse.
CREATE FUNCTION petatoe_p0913.correction_historical_plan(p_issue uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path='' AS $f$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE; q public.daftra_invoice_issue_requests%ROWTYPE; fp text;
BEGIN
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE original_issue=p_issue AND state='released';
 IF NOT FOUND THEN RETURN jsonb_build_object('reason','NO_ARCHIVED_CYCLE');END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=c.original_operation;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=c.original_issue;
 fp:=encode(sha256(convert_to(jsonb_build_object('kind',l.kind,'scope',l.scope_key,'plan',l.plan)::text,'UTF8')),'hex');
 IF c.origin_sha256 IS DISTINCT FROM encode(sha256(convert_to(c.origin::text,'UTF8')),'hex') OR c.origin->'issue' IS DISTINCT FROM to_jsonb(q) OR c.origin->'ledger' IS DISTINCT FROM to_jsonb(l) OR c.origin->'finalization' IS DISTINCT FROM (SELECT to_jsonb(f) FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id) OR c.origin->'ledgerAudit' IS DISTINCT FROM (SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.revision),'[]'::jsonb) FROM public.daftra_p0906_operation_audit a WHERE a.operation_id=l.id) OR fp IS DISTINCT FROM c.original_fingerprint OR fp IS DISTINCT FROM l.fingerprint OR l.state<>'complete' OR l.remote_id<>c.original_remote OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text THEN RETURN jsonb_build_object('reason','ARCHIVED_CYCLE_INTEGRITY_HOLD');END IF;
 RETURN jsonb_build_object('reason','STORED_PLAN_INTEGRITY_PASS','historical',true,'cycleId',c.id,'operationId',l.id,'scopeKey',l.scope_key,'fingerprint',l.fingerprint,'plan',l.plan,'ledgerRevision',l.revision,'ledgerState',l.state,'remoteId',l.remote_id,'refund',c.remote_refund,'refundJournal',c.refund_journal,'dispatchAllowed',false);
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.correction_historical_plan(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION petatoe_p0913.build_collection_plan(p_issue uuid, p_request uuid, p_visit uuid, p_visits uuid[], s jsonb, p_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE x jsonb; c record; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; src bigint; dst bigint; route_name text; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid; unit_basis jsonb; stock boolean; issue_day date; amounts jsonb; discount numeric; gross numeric; net numeric; paid numeric:=0; pay_date date; payments jsonb:='[]'; receipt_ids jsonb; seen bigint[]:='{}';
BEGIN
 IF p_hash IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR s->>'planSchemaVersion' IS DISTINCT FROM '2' OR s->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 20 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')>20 THEN RAISE EXCEPTION 'P0928_COLLECTION_PLAN_HOLD';END IF;
 day:=(s->>'executionDate')::date;issue_day:=(s->>'issueDate')::date;
 IF day IS NULL OR issue_day IS NULL OR issue_day<day OR date_trunc('month',issue_day::timestamp)<>date_trunc('month',day::timestamp) THEN RAISE EXCEPTION 'P0928_COLLECTION_DATE_HOLD';END IF;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ids FROM unnest(p_visits) v;
 IF coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR cardinality(ids) IS DISTINCT FROM cardinality(p_visits) OR NOT p_visit=ANY(ids) THEN RAISE EXCEPTION 'P0919F_VISITS'; END IF;
 SELECT d.daftra_id INTO STRICT customer FROM public.daftra_customer_links d WHERE d.crm_id=(s->>'customerId')::uuid AND d.branch_id=1;
 SELECT d.daftra_id,a.name INTO STRICT src,route_name FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 AND d.crm_active WHERE h.installation_team_id=(s->>'teamId')::uuid AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day);
 dst:=petatoe_p0913.expanded_route_store(src,route_name);
 IF dst IS NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src AND r.store_id<>dst) THEN RAISE EXCEPTION 'P0919F_ROUTE'; END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(s->'lines') LOOP
 SELECT d.daftra_id,d.observation->'production_review' review INTO STRICT c FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(x->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active;
 IF NOT coalesce(c.review @> '{"tax1":1,"vat_rate":15,"tax_included":true,"price_authority":"crm_executed_appointment","catalog_verified":true,"tracking_type":"quantity_only"}'::jsonb,false) OR jsonb_typeof(c.review->'track_stock') IS DISTINCT FROM 'boolean' OR coalesce(c.review->>'type','') NOT IN ('1','2') THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 stock:=(c.review->>'track_stock')::boolean;
 IF stock AND c.review->>'type'<>'1' THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 unit_basis:=petatoe_p0913.approved_base_unit(c.daftra_id);
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.unit_catalog_observation u WHERE u.product_id=c.daftra_id AND (u.observation='no_factor_returned' OR (u.crm_unit_approved AND unit_basis IS NOT NULL))) THEN RAISE EXCEPTION 'P0919F_UNIT'; END IF;
 qty:=(x->>'quantity')::numeric; net_unit:=(x->>'unitPrice')::numeric;
 IF qty IS NULL OR qty NOT BETWEEN 1 AND 999999 OR qty<>trunc(qty) OR net_unit IS NULL OR net_unit NOT BETWEEN .01 AND 10000000 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0919F_LINE_AMOUNT'; END IF;
 gross_unit:=round(net_unit*1.15,2);
 
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00'),'netUnit',to_char(net_unit,'FM999999999999990.00'),'stock',stock,'expectedType',c.review->>'type','approvedUnitBasis',unit_basis));
 END LOOP;
 amounts:=petatoe_p0913.expanded_paid_amounts(lines);lines:=amounts->'lines';gross_total:=(amounts->>'gross')::numeric;
 IF net_total IS DISTINCT FROM (amounts->>'net')::numeric THEN RAISE EXCEPTION 'P0928_COLLECTION_BASE_HOLD';END IF;
 discount:=(s->>'requestDiscount')::numeric;gross:=gross_total-discount;net:=round(gross/1.15,2);
 IF discount IS NULL OR discount<0 OR discount<>round(discount,2) OR gross<=0 OR net<=0 OR gross-net<=0 OR gross-net<>round(net*.15,2) OR gross IS DISTINCT FROM (s->>'gross')::numeric OR net IS DISTINCT FROM (s->>'net')::numeric THEN RAISE EXCEPTION 'P0928_COLLECTION_TOTAL_HOLD';END IF;
 FOR receipt IN SELECT value FROM jsonb_array_elements(s->'receipts') ORDER BY (value->>'eventId')::bigint LOOP
  IF coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]{0,14}$' OR (receipt->>'eventId')::bigint=ANY(seen) OR jsonb_typeof(receipt->'visitIds') IS DISTINCT FROM 'array' OR jsonb_array_length(receipt->'visitIds')=0 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(receipt->'visitIds') AS a(vid) WHERE NOT(a.vid::uuid=ANY(ids))) THEN RAISE EXCEPTION 'P0928_COLLECTION_EVENT_HOLD';END IF;
  seen:=array_append(seen,(receipt->>'eventId')::bigint);qty:=(receipt->>'amount')::numeric;pay_date:=((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date;
  IF qty IS NULL OR qty<=0 OR qty<>round(qty,2) OR pay_date IS NULL OR pay_date<day OR pay_date>issue_day THEN RAISE EXCEPTION 'P0928_COLLECTION_EVENT_AMOUNT_DATE_HOLD';END IF;
  IF receipt->>'paymentMethod'='تحويل بنكي' THEN
   IF EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='تحويل بنكي' AND (r.remote_method IS DISTINCT FROM 'bank' OR r.treasury_id IS DISTINCT FROM 2::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_CONFLICT';END IF;
   pr.remote_method:='bank';pr.treasury_id:=2;
  ELSIF receipt->>'paymentMethod'='نقدي' THEN
   IF EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='نقدي' AND (r.remote_method IS DISTINCT FROM 'cash' OR r.treasury_id IS DISTINCT FROM 1::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_CONFLICT';END IF;
   pr.remote_method:='cash';pr.treasury_id:=1;
  ELSE
   IF receipt->>'paymentMethod'='بطاقة / شبكة' AND EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='بطاقة / شبكة' AND (r.remote_method IS DISTINCT FROM 'manual_payment_20' OR r.treasury_id IS DISTINCT FROM 2::bigint)) THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_CONFLICT';END IF;
   SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=CASE WHEN receipt->>'paymentMethod'='بطاقة / شبكة' THEN 'بطاقة' ELSE receipt->>'paymentMethod' END;
   IF pr.remote_method IS DISTINCT FROM 'manual_payment_20' OR pr.treasury_id IS DISTINCT FROM 2::bigint THEN RAISE EXCEPTION 'P0928_COLLECTION_ROUTE_HOLD';END IF;
  END IF;
  paid:=paid+qty;pay:=md5('p090607e:payment:'||p_issue::text||':'||(receipt->>'eventId'))::uuid;
  payments:=payments||jsonb_build_array(jsonb_build_object('eventId',receipt->>'eventId','paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',pay_date::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(qty,'FM999999999999990.00')));
 END LOOP;
 SELECT coalesce(jsonb_agg((a.value->>'eventId')::bigint ORDER BY (a.value->>'eventId')::bigint),'[]'::jsonb) INTO receipt_ids FROM jsonb_array_elements(s->'receipts') AS a(value);
 IF receipt_ids IS DISTINCT FROM s->'receiptEventIds' OR paid>gross OR paid IS DISTINCT FROM (s->>'cumulativeCollectionInformational')::numeric THEN RAISE EXCEPTION 'P0928_COLLECTION_EVIDENCE_TOTAL_HOLD';END IF;
 ref:=substr(petatoe_p0913.correction_invoice_scope(ids,p_issue::text),8);
 RETURN jsonb_build_object('schemaVersion',2,'environment','production','requestId',p_request,'anchorVisitId',p_visit,'issueRequestId',p_issue,'snapshotSha256',p_hash,'intent',jsonb_build_object('roundingContract','EXPANDED_COLLECTION_V4','reference','PETATOE-'||ref,'executionDate',day::text,'issueDate',issue_day::text,'invoiceDate',issue_day::text,'branchId','1','clientId',customer::text,'storeId',dst::text,'sourceId',src::text,'routeName',btrim(route_name),'gross',to_char(gross,'FM999999999999990.00'),'net',to_char(net,'FM999999999999990.00'),'vat',to_char(gross-net,'FM999999999999990.00'),'grossBeforeDiscount',to_char(gross_total,'FM999999999999990.00'),'netBeforeDiscount',to_char(net_total,'FM999999999999990.00'),'vatBeforeDiscount',to_char(gross_total-net_total,'FM999999999999990.00'),'discountKind','fixed_gross_amount','headerDiscount',to_char(discount,'FM999999999999990.00'),'collected',to_char(paid,'FM999999999999990.00'),'outstanding',to_char(gross-paid,'FM999999999999990.00'),'lines',lines),'paymentEvents',payments);
END $function$
;

CREATE OR REPLACE FUNCTION petatoe_p0913.build_expanded_plan(p_issue uuid, p_request uuid, p_visit uuid, p_visits uuid[], s jsonb, p_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE x jsonb; c record; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; src bigint; dst bigint; route_name text; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid; unit_basis jsonb; stock boolean; multi boolean; general_paid boolean; issue_day date; amounts jsonb;
BEGIN
 IF s->>'roundingContract'='EXPANDED_COLLECTION_V4' THEN RETURN petatoe_p0913.build_collection_plan(p_issue,p_request,p_visit,p_visits,s,p_hash);END IF;
 IF p_hash IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR s->>'planSchemaVersion' IS DISTINCT FROM '2' OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR (s->>'requestDiscount')::numeric IS DISTINCT FROM 0::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 20 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')<>1 THEN RAISE EXCEPTION 'P0919F_PLAN_HOLD'; END IF;
 day:=(s->>'executionDate')::date;
 general_paid:=s->>'roundingContract' IS NOT DISTINCT FROM 'EXPANDED_PAID_EXACT_4DP';
 multi:=s->>'roundingContract' IS NOT DISTINCT FROM 'MULTI_SERVICE_EXACT_4DP' OR general_paid;
 IF s ? 'roundingContract' OR s ? 'issueDate' THEN issue_day:=(s->>'issueDate')::date;IF NOT multi OR issue_day IS NULL OR day IS NULL OR issue_day<day OR date_trunc('month',issue_day::timestamp)<>date_trunc('month',day::timestamp) OR (NOT general_paid AND (jsonb_array_length(s->'lines') NOT BETWEEN 2 AND 20 OR cardinality(p_visits)<>1)) THEN RAISE EXCEPTION 'P0925F_PLAN_DATES_HOLD';END IF;END IF;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ids FROM unnest(p_visits) v;
 IF coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR cardinality(ids) IS DISTINCT FROM cardinality(p_visits) OR NOT p_visit=ANY(ids) THEN RAISE EXCEPTION 'P0919F_VISITS'; END IF;
 SELECT d.daftra_id INTO STRICT customer FROM public.daftra_customer_links d WHERE d.crm_id=(s->>'customerId')::uuid AND d.branch_id=1;
 SELECT d.daftra_id,a.name INTO STRICT src,route_name FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 AND d.crm_active WHERE h.installation_team_id=(s->>'teamId')::uuid AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day);
 dst:=petatoe_p0913.expanded_route_store(src,route_name);
 IF dst IS NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src AND r.store_id<>dst) THEN RAISE EXCEPTION 'P0919F_ROUTE'; END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(s->'lines') LOOP
 SELECT d.daftra_id,d.observation->'production_review' review INTO STRICT c FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(x->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active;
 IF NOT coalesce(c.review @> '{"tax1":1,"vat_rate":15,"tax_included":true,"price_authority":"crm_executed_appointment","catalog_verified":true,"tracking_type":"quantity_only"}'::jsonb,false) OR jsonb_typeof(c.review->'track_stock') IS DISTINCT FROM 'boolean' OR coalesce(c.review->>'type','') NOT IN ('1','2') THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 stock:=(c.review->>'track_stock')::boolean;
 IF stock AND c.review->>'type'<>'1' THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 unit_basis:=petatoe_p0913.approved_base_unit(c.daftra_id);
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.unit_catalog_observation u WHERE u.product_id=c.daftra_id AND (u.observation='no_factor_returned' OR (u.crm_unit_approved AND unit_basis IS NOT NULL))) THEN RAISE EXCEPTION 'P0919F_UNIT'; END IF;
 qty:=(x->>'quantity')::numeric; net_unit:=(x->>'unitPrice')::numeric;
 IF qty IS NULL OR qty NOT BETWEEN 1 AND 999999 OR qty<>trunc(qty) OR net_unit IS NULL OR net_unit NOT BETWEEN .01 AND 10000000 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0919F_LINE_AMOUNT'; END IF;
 gross_unit:=round(net_unit*1.15,2);
 IF NOT multi AND round(gross_unit*qty/1.15,2)<>net_unit*qty THEN RAISE EXCEPTION 'P0919F_ROUNDING'; END IF;
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00'),'netUnit',to_char(net_unit,'FM999999999999990.00'),'stock',stock,'expectedType',c.review->>'type','approvedUnitBasis',unit_basis));
 END LOOP;
 IF multi THEN amounts:=CASE WHEN general_paid THEN petatoe_p0913.expanded_paid_amounts(lines) ELSE petatoe_p0913.multi_service_amounts(lines) END;lines:=amounts->'lines';gross_total:=(amounts->>'gross')::numeric;IF net_total IS DISTINCT FROM (amounts->>'net')::numeric THEN RAISE EXCEPTION 'P0925F_PLAN_TOTAL';END IF;END IF;
 receipt:=s->'receipts'->0;
 IF multi AND NOT general_paid AND receipt->>'paymentMethod' IS DISTINCT FROM 'تحويل بنكي' THEN RAISE EXCEPTION 'P0925F_PAYMENT_HOLD';END IF;
 -- P09.25: explicit bank route only for non-stock service plans. The route was
 -- independently verified from active gateway 3 / treasury 2 / posted bank receipts.
 -- This is a contract change, not authorization to open the expanded dispatch gate.
 IF receipt->>'paymentMethod'='تحويل بنكي' THEN
  IF NOT general_paid AND EXISTS(SELECT 1 FROM jsonb_array_elements(lines) j WHERE j->'stock' IS DISTINCT FROM 'false'::jsonb OR j->>'expectedType' IS DISTINCT FROM '2') THEN RAISE EXCEPTION 'P0925_BANK_SERVICE_ONLY_HOLD'; END IF;
  IF EXISTS(SELECT 1 FROM petatoe_p0913.payment_route_review r WHERE r.local_method='تحويل بنكي' AND (r.remote_method IS DISTINCT FROM 'bank' OR r.treasury_id IS DISTINCT FROM 2::bigint)) THEN RAISE EXCEPTION 'P0925_BANK_ROUTE_CONFLICT'; END IF;
  pr.remote_method:='bank'; pr.treasury_id:=2;
 ELSE
  SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=receipt->>'paymentMethod';
  IF pr.remote_method IS DISTINCT FROM 'manual_payment_20' THEN RAISE EXCEPTION 'P0919F_PAYMENT_ROUTE'; END IF;
 END IF;
 IF pr.treasury_id IS DISTINCT FROM 2::bigint OR net_total IS DISTINCT FROM (s->>'net')::numeric OR gross_total IS DISTINCT FROM (s->>'gross')::numeric OR gross_total IS DISTINCT FROM (receipt->>'amount')::numeric OR gross_total-net_total<>round(net_total*.15,2) OR ((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day OR coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]*$' THEN RAISE EXCEPTION 'P0919F_FINANCIAL_TOTAL'; END IF;
 ref:=substr(petatoe_p0913.correction_invoice_scope(ids,p_issue::text),8);pay:=md5('p090607e:payment:'||p_issue::text||':'||(receipt->>'eventId'))::uuid;
 RETURN jsonb_build_object('schemaVersion',2,'environment','production','requestId',p_request,'anchorVisitId',p_visit,'issueRequestId',p_issue,'snapshotSha256',p_hash,'intent',jsonb_build_object('reference','PETATOE-'||ref,'executionDate',day::text,'branchId','1','clientId',customer::text,'storeId',dst::text,'sourceId',src::text,'routeName',btrim(route_name),'gross',to_char(gross_total,'FM999999999999990.00'),'net',to_char(net_total,'FM999999999999990.00'),'vat',to_char(gross_total-net_total,'FM999999999999990.00'),'lines',lines)||CASE WHEN multi THEN jsonb_build_object('roundingContract',s->>'roundingContract','issueDate',issue_day::text,'invoiceDate',issue_day::text) ELSE '{}'::jsonb END,'paymentEvents',jsonb_build_array(jsonb_build_object('paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',day::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(gross_total,'FM999999999999990.00'))));
END $function$
;

CREATE OR REPLACE FUNCTION petatoe_p0913.build_fixed_discount_plan(p_issue uuid, p_request uuid, p_visit uuid, p_visits uuid[], s jsonb, p_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE x jsonb; c record; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; src bigint; dst bigint; route_name text; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid; unit_basis jsonb; stock boolean; req public.installation_requests%ROWTYPE; discount numeric; discounted_gross numeric; discounted_net numeric;
BEGIN
 IF p_hash IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR s->>'planSchemaVersion' IS DISTINCT FROM '3' OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR s->>'discountType' IS DISTINCT FROM 'amount' OR coalesce((s->>'requestDiscount')::numeric,0)<=0 OR (s->>'discountValue')::numeric IS DISTINCT FROM (s->>'requestDiscount')::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines')<>1 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')<>1 THEN RAISE EXCEPTION 'P0919F_PLAN_HOLD'; END IF;
 SELECT * INTO STRICT req FROM public.installation_requests WHERE id=p_request;
 discount:=(s->>'requestDiscount')::numeric;
 IF req.discount_type IS DISTINCT FROM 'amount' OR req.discount_amount IS DISTINCT FROM discount OR req.discount_value IS DISTINCT FROM discount OR req.tax_rate IS DISTINCT FROM 15::numeric OR req.customer_id::text IS DISTINCT FROM s->>'customerId' OR discount<>round(discount,2) THEN RAISE EXCEPTION 'P0921_DISCOUNT_SOURCE_HOLD'; END IF;
 day:=(s->>'executionDate')::date;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ids FROM unnest(p_visits) v;
 IF coalesce(cardinality(ids),0)<>1 OR cardinality(ids) IS DISTINCT FROM cardinality(p_visits) OR NOT p_visit=ANY(ids) THEN RAISE EXCEPTION 'P0919F_VISITS'; END IF;
 SELECT d.daftra_id INTO STRICT customer FROM public.daftra_customer_links d WHERE d.crm_id=(s->>'customerId')::uuid AND d.branch_id=1;
 SELECT d.daftra_id,a.name INTO STRICT src,route_name FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 AND d.crm_active WHERE h.installation_team_id=(s->>'teamId')::uuid AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day);
 dst:=petatoe_p0913.expanded_route_store(src,route_name);
 IF dst IS NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.route_review r WHERE r.source_id=src AND r.store_id<>dst) THEN RAISE EXCEPTION 'P0919F_ROUTE'; END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(s->'lines') LOOP
 SELECT d.daftra_id,d.observation->'production_review' review INTO STRICT c FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(x->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active;
 IF NOT coalesce(c.review @> '{"tax1":1,"vat_rate":15,"tax_included":true,"price_authority":"crm_executed_appointment","catalog_verified":true,"tracking_type":"quantity_only"}'::jsonb,false) OR jsonb_typeof(c.review->'track_stock') IS DISTINCT FROM 'boolean' OR coalesce(c.review->>'type','') NOT IN ('1','2') THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 stock:=(c.review->>'track_stock')::boolean;
 IF stock OR c.review->>'type'<>'2' THEN RAISE EXCEPTION 'P0919F_MAPPING'; END IF;
 unit_basis:=petatoe_p0913.approved_base_unit(c.daftra_id);
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.unit_catalog_observation u WHERE u.product_id=c.daftra_id AND (u.observation='no_factor_returned' OR (u.crm_unit_approved AND unit_basis IS NOT NULL))) THEN RAISE EXCEPTION 'P0919F_UNIT'; END IF;
 qty:=(x->>'quantity')::numeric; net_unit:=(x->>'unitPrice')::numeric;
 IF unit_basis IS NOT NULL OR (SELECT count(*) FROM public.installation_request_services WHERE installation_request_id=p_request)<>1 OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=p_request)<>1 OR NOT EXISTS(SELECT 1 FROM public.installation_request_services rs WHERE rs.installation_request_id=p_request AND rs.id=(x->>'serviceId')::uuid AND rs.service_type_id=(x->>'typeId')::uuid AND rs.quantity=qty AND rs.unit_price=net_unit AND rs.line_total=qty*net_unit) THEN RAISE EXCEPTION 'P0921_DISCOUNT_LINE_SCOPE'; END IF;
 IF qty IS NULL OR qty NOT BETWEEN 1 AND 999999 OR qty<>trunc(qty) OR net_unit IS NULL OR net_unit NOT BETWEEN .01 AND 10000000 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0919F_LINE_AMOUNT'; END IF;
 gross_unit:=round(net_unit*1.15,2);
 IF round(gross_unit*qty/1.15,2)<>net_unit*qty THEN RAISE EXCEPTION 'P0919F_ROUNDING'; END IF;
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00'),'netUnit',to_char(net_unit,'FM999999999999990.00'),'stock',stock,'expectedType',c.review->>'type','approvedUnitBasis',unit_basis));
 END LOOP;
 discounted_gross:=gross_total-discount;
 discounted_net:=round(discounted_gross/1.15,2);
 IF gross_total<=discount OR net_total IS DISTINCT FROM req.total_services_amount OR gross_total-net_total IS DISTINCT FROM req.tax_amount OR req.tax_amount IS DISTINCT FROM round(net_total*.15,2) OR discounted_gross IS DISTINCT FROM req.final_amount OR discounted_gross-discounted_net<>round(discounted_net*.15,2) THEN RAISE EXCEPTION 'P0921_DISCOUNT_TOTAL_HOLD'; END IF;
 receipt:=s->'receipts'->0;
 SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=receipt->>'paymentMethod';
 IF pr.remote_method IS DISTINCT FROM 'manual_payment_20' OR pr.treasury_id IS DISTINCT FROM 2::bigint OR discounted_net IS DISTINCT FROM (s->>'net')::numeric OR discounted_gross IS DISTINCT FROM (s->>'gross')::numeric OR discounted_gross IS DISTINCT FROM (receipt->>'amount')::numeric OR gross_total-net_total<>round(net_total*.15,2) OR ((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day OR coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]*$' THEN RAISE EXCEPTION 'P0919F_FINANCIAL_TOTAL'; END IF;
 ref:=substr(petatoe_p0913.correction_invoice_scope(ids,p_issue::text),8);pay:=md5('p090607e:payment:'||p_issue::text||':'||(receipt->>'eventId'))::uuid;
 RETURN jsonb_build_object('schemaVersion',3,'environment','production','requestId',p_request,'anchorVisitId',p_visit,'issueRequestId',p_issue,'snapshotSha256',p_hash,'intent',jsonb_build_object('reference','PETATOE-'||ref,'executionDate',day::text,'branchId','1','clientId',customer::text,'storeId',dst::text,'sourceId',src::text,'routeName',btrim(route_name),'pricePrecision','UNIT_2DP','discountKind','fixed_gross_amount','grossBeforeDiscount',to_char(gross_total,'FM999999999999990.00'),'headerDiscount',to_char(discount,'FM999999999999990.00'),'gross',to_char(discounted_gross,'FM999999999999990.00'),'net',to_char(discounted_net,'FM999999999999990.00'),'vat',to_char(discounted_gross-discounted_net,'FM999999999999990.00'),'lines',lines),'paymentEvents',jsonb_build_array(jsonb_build_object('paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',day::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(discounted_gross,'FM999999999999990.00'))));
END $function$
;

CREATE OR REPLACE FUNCTION petatoe_p0913.build_paid_service_plan(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s jsonb; x jsonb; c record; rr petatoe_p0913.route_review%ROWTYPE; pr petatoe_p0913.payment_route_review%ROWTYPE; customer bigint; source bigint; lines jsonb:='[]'; receipt jsonb; qty numeric; net_unit numeric; gross_unit numeric; net_total numeric:=0; gross_total numeric:=0; day date; ids uuid[]; ref text; pay uuid;
BEGIN
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 s:=q.snapshot;
 IF s->>'planSchemaVersion'='3' THEN RETURN petatoe_p0913.build_fixed_discount_plan(q.id,q.request_id,q.anchor_visit_id,q.visit_ids,s,q.snapshot_sha256); END IF;
 IF s->>'planSchemaVersion'='2' THEN RETURN petatoe_p0913.build_expanded_plan(q.id,q.request_id,q.anchor_visit_id,q.visit_ids,s,q.snapshot_sha256); END IF;
 IF s ? 'planSchemaVersion' THEN RAISE EXCEPTION 'P0919F_PLAN_VERSION_HOLD'; END IF;
 IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(s::text,'UTF8')),'hex') OR (s->>'taxRate')::numeric IS DISTINCT FROM 15::numeric OR (s->>'requestDiscount')::numeric IS DISTINCT FROM 0::numeric OR jsonb_typeof(s->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'lines') NOT BETWEEN 1 AND 100 OR jsonb_typeof(s->'receipts') IS DISTINCT FROM 'array' OR jsonb_array_length(s->'receipts')<>1 THEN RAISE EXCEPTION 'P0913_UNSUPPORTED_PLAN'; END IF;
 day:=(s->>'executionDate')::date;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ids FROM unnest(q.visit_ids) v;
 IF coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR cardinality(ids) IS DISTINCT FROM cardinality(q.visit_ids) THEN RAISE EXCEPTION 'P0913_VISITS'; END IF;
 SELECT d.daftra_id INTO STRICT customer FROM public.daftra_customer_links d WHERE d.crm_id=(s->>'customerId')::uuid AND d.branch_id=1;
 SELECT d.daftra_id INTO STRICT source FROM public.installation_team_assignment_history h JOIN public.appointment_cars a ON a.id=h.appointment_car_id JOIN public.daftra_p0906_catalog_candidates d ON d.kind='source' AND d.crm_id=a.id AND d.crm_name=a.name AND d.branch_id=1 WHERE h.installation_team_id=(s->>'teamId')::uuid AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day);
 SELECT * INTO STRICT rr FROM petatoe_p0913.route_review WHERE source_id=source;
 FOR x IN SELECT value FROM jsonb_array_elements(s->'lines') LOOP
 SELECT d.daftra_id,d.observation INTO STRICT c FROM public.daftra_p0906_catalog_candidates d WHERE d.kind='item' AND d.crm_id=(x->>'typeId')::uuid AND d.branch_id=1 AND d.crm_active;
 -- Scoped approval checked after quantity and price normalization.
 qty:=(x->>'quantity')::numeric; net_unit:=(x->>'unitPrice')::numeric;
 IF qty IS NULL OR qty<=0 OR qty<>trunc(qty) OR net_unit IS NULL OR net_unit<=0 OR net_unit<>round(net_unit,2) THEN RAISE EXCEPTION 'P0913_LINE_AMOUNT'; END IF;
 gross_unit:=round(net_unit*1.15,2);
 IF NOT petatoe_p0913.service_contract_eligible((x->>'typeId')::uuid,c.daftra_id,qty,gross_unit,source,rr.store_id,jsonb_array_length(s->'lines')) THEN RAISE EXCEPTION 'P0913_ITEM_REVIEW_REQUIRED'; END IF;
 IF round(gross_unit*qty/1.15,2)<>net_unit*qty THEN RAISE EXCEPTION 'P0913_LINE_ROUNDING'; END IF;
 net_total:=net_total+net_unit*qty; gross_total:=gross_total+gross_unit*qty;
 lines:=lines||jsonb_build_array(jsonb_build_object('productId',c.daftra_id::text,'taxId','1','quantity',trunc(qty)::text,'grossUnit',to_char(gross_unit,'FM999999999999990.00')));
 END LOOP;
 receipt:=s->'receipts'->0;
 SELECT * INTO STRICT pr FROM petatoe_p0913.payment_route_review WHERE local_method=receipt->>'paymentMethod';
 IF net_total IS DISTINCT FROM (s->>'net')::numeric OR gross_total IS DISTINCT FROM (s->>'gross')::numeric OR gross_total IS DISTINCT FROM (receipt->>'amount')::numeric OR ((receipt->>'collectedAt')::timestamptz AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day OR coalesce(receipt->>'eventId','') !~ '^[1-9][0-9]*$' THEN RAISE EXCEPTION 'P0913_FINANCIAL_TOTAL'; END IF;
 ref:=substr(petatoe_p0913.correction_invoice_scope(ids,q.id::text),8);
 pay:=md5('p090607e:payment:'||q.id::text||':'||(receipt->>'eventId'))::uuid;
 RETURN jsonb_build_object('schemaVersion',1,'environment','production','requestId',q.request_id,'anchorVisitId',q.anchor_visit_id,'issueRequestId',q.id,'snapshotSha256',q.snapshot_sha256,'intent',jsonb_build_object('reference','PETATOE-'||ref,'executionDate',day::text,'branchId','1','clientId',customer::text,'storeId',rr.store_id::text,'sourceId',source::text,'gross',to_char(gross_total,'FM999999999999990.00'),'net',to_char(net_total,'FM999999999999990.00'),'vat',to_char(gross_total-net_total,'FM999999999999990.00'),'lines',lines),'paymentEvents',jsonb_build_array(jsonb_build_object('paymentIntentId',pay,'reference','PETATOE-PAY-'||pay::text,'date',day::text,'treasuryId',pr.treasury_id::text,'method',pr.remote_method,'amount',to_char(gross_total,'FM999999999999990.00'))));
END $function$
;

CREATE OR REPLACE FUNCTION petatoe_p0913.preview_paid_service(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE;
 r jsonb; l jsonb; plan jsonb; ids uuid[]; sk text; fp text; enabled_now boolean; b jsonb;
BEGIN
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT enabled_now FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR SHARE;
 IF q.actor_id IS DISTINCT FROM p_actor OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 b:=jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',enabled_now,'queueState',q.status,'dispatchAllowed',false,'reservationAllowed',false);
 l:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF q.status='complete' THEN
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text
    OR NOT EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence e WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint)
  THEN RETURN b||jsonb_build_object('reason','COMPLETED_EVIDENCE_HOLD'); END IF;
  RETURN b||jsonb_build_object('reason','ALREADY_COMPLETE','snapshot',l);
 END IF;
 IF q.status<>'awaiting_issue' OR l->>'reason' IS DISTINCT FROM 'NO_EXISTING_OPERATION' THEN
  RETURN b||jsonb_build_object('reason','EXISTING_OPERATION_REVIEW');
 END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RETURN b||jsonb_build_object('reason','REQUEST_BUSY'); END IF;
 r:=petatoe_p0913.read_issue(q.id);
 IF (r @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR coalesce((r->>'lineCount')::int,0)<1 OR r->>'lineCount' IS DISTINCT FROM r->>'matchedLineCount' THEN RETURN b||jsonb_build_object('reason','LOCAL_READINESS_HOLD'); END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices WHERE installation_request_id=q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RETURN b||jsonb_build_object('reason','LOCAL_REFERENCE_HOLD'); END IF;
 IF coalesce(q.snapshot->>'issueDate',q.snapshot->>'executionDate')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RETURN b||jsonb_build_object('reason','EXECUTION_DATE_HOLD'); END IF;
 BEGIN
  plan:=petatoe_p0913.build_paid_service_plan(q.id);
 EXCEPTION WHEN OTHERS THEN
  RETURN b||jsonb_build_object('reason',CASE WHEN SQLERRM IN ('P0913_ITEM_REVIEW_REQUIRED','P0913_UNSUPPORTED_PLAN','P0913_LINE_AMOUNT','P0913_LINE_ROUNDING','P0913_FINANCIAL_TOTAL') THEN SQLERRM WHEN SQLSTATE IN ('P0002','P0003') THEN 'MAPPING_MISSING_OR_AMBIGUOUS' ELSE 'PLAN_BUILD_HOLD' END);
 END;
 SELECT array_agg(DISTINCT x ORDER BY x) INTO ids FROM unnest(q.visit_ids) x;
 sk:=petatoe_p0913.correction_invoice_scope(ids,p_issue::text);
 fp:=encode(sha256(convert_to(jsonb_build_object('kind','invoice','scope',sk,'plan',plan)::text,'UTF8')),'hex');
 RETURN b||jsonb_build_object('reason','LOCAL_PLAN_PREVIEW','snapshot',jsonb_build_object('reason','UNRESERVED_PLAN_PREVIEW','scopeKey',sk,'fingerprint',fp,'plan',plan),'remoteEvidenceVerified',false);
END $function$
;


CREATE TABLE petatoe_p0913.correction_tx_permit (
 tx xid8 NOT NULL, cycle_id uuid NOT NULL REFERENCES petatoe_p0913.correction_cycles(id),
 actor uuid NOT NULL, action text NOT NULL CHECK(action IN ('release','handoff')),
 PRIMARY KEY(tx,cycle_id,action)
);
ALTER TABLE petatoe_p0913.correction_tx_permit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.correction_tx_permit FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION petatoe_p0913.correction_open_cycle(p_request uuid) RETURNS uuid
LANGUAGE sql STABLE SET search_path='' AS $f$
 SELECT c.id FROM petatoe_p0913.correction_cycles c WHERE c.request_id=p_request AND c.state='released' AND c.replacement_issue IS NULL
$f$;
CREATE FUNCTION petatoe_p0913.correction_receipt_floor(p_request uuid) RETURNS bigint
LANGUAGE sql STABLE SET search_path='' AS $f$
 SELECT coalesce((SELECT c.receipt_boundary FROM petatoe_p0913.correction_cycles c WHERE c.request_id=p_request AND c.state='released' ORDER BY generation DESC LIMIT 1),0::bigint)
$f$;
CREATE FUNCTION petatoe_p0913.correction_active_invoice(p_request uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path='' AS $f$
 SELECT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.installation_request_id=p_request AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_invoice=i.id AND c.state='released' AND i.status='ملغاة'))
$f$;
CREATE FUNCTION petatoe_p0913.correction_active_finance(p_request uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path='' AS $f$
 SELECT petatoe_p0913.correction_active_invoice(p_request) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=p_request AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released'))
$f$;
REVOKE ALL ON FUNCTION petatoe_p0913.correction_open_cycle(uuid),petatoe_p0913.correction_receipt_floor(uuid),petatoe_p0913.correction_active_invoice(uuid),petatoe_p0913.correction_active_finance(uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Release only the fully verified non-stock correction. Preserve original
-- operational and receipt memberships in the hashed archive, then release
-- the two active mapping slots atomically. The appointment ID is unchanged.
CREATE FUNCTION petatoe_p0913.release_correction(p_actor uuid,p_issue uuid,p_revision bigint,p_cycle uuid)
RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $f$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE;q public.daftra_invoice_issue_requests%ROWTYPE;o jsonb;old_sub text;old_claims text;n integer;floor bigint;
BEGIN
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE id=p_cycle AND original_issue=p_issue AND actor=p_actor FOR UPDATE;
 IF c.state='released' THEN RETURN jsonb_build_object('released',true,'replay',true,'cycleId',c.id,'requestId',c.request_id,'unlockAllowed',true,'dispatchAllowed',false);END IF;
 IF c.state<>'financial_verified' OR c.remote_refund IS NULL OR c.refund_journal IS NULL OR (SELECT count(*) FROM petatoe_p0913.correction_receipts WHERE cycle_id=c.id AND reverse_payment IS NOT NULL AND reverse_journal IS NOT NULL)<>c.receipt_count OR NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.controlled_mode_active(p_revision) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929C_RELEASE_HOLD';END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND request_id=c.request_id AND status='complete';
 IF date_trunc('month',(q.snapshot->>'executionDate')::date::timestamp) IS DISTINCT FROM date_trunc('month',clock_timestamp() AT TIME ZONE 'Asia/Riyadh') THEN RAISE EXCEPTION 'P0929C_RELEASE_DATE_HOLD';END IF;
 o:=petatoe_p0913.correction_origin(p_actor,p_issue,p_revision);
 IF o->>'originSha256' IS DISTINCT FROM c.origin_sha256 OR o#>'{origin,stockPending}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,stockEvidence}' IS DISTINCT FROM 'null'::jsonb OR o#>'{origin,warehouseActions}' IS DISTINCT FROM '[]'::jsonb OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.installation_request_id=c.request_id AND NOT(v.id=ANY(c.visit_ids))) OR (SELECT count(*) FROM public.installation_request_collection WHERE installation_request_id=c.request_id)<>1 THEN RAISE EXCEPTION 'P0929C_RELEASE_SCOPE';END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,p_actor,'release');
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 UPDATE public.sales_invoices SET status='ملغاة' WHERE id=c.original_invoice AND status='صادرة';GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'P0929C_ORIGINAL_INVOICE_HOLD';END IF;
 PERFORM public.cancel_installation_execution_visit_confirmation_group(c.request_id,c.visit_ids,'PETATOE-RET-'||c.id::text||' | '||c.reason);
 IF (SELECT count(*) FROM public.installation_execution_visits v WHERE v.installation_request_id=c.request_id AND v.id=ANY(c.visit_ids) AND v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.confirmed_at IS NULL)<>cardinality(c.visit_ids) THEN RAISE EXCEPTION 'P0929C_VISIT_REOPEN_HOLD';END IF;
 UPDATE public.installation_request_collection SET amount_collected=0,collection_status='غير محصل',payment_method=NULL,collection_reference=NULL,collection_notes=NULL,collected_at=NULL,collected_by=NULL,invoice_number=NULL,appointment_status='بانتظار التأكيد',updated_at=clock_timestamp() WHERE installation_request_id=c.request_id;
 GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'P0929C_COLLECTION_RESET_HOLD';END IF;
 SELECT coalesce(max(event_id),0) INTO floor FROM public.installation_collection_events WHERE request_id=c.request_id;
 DELETE FROM public.daftra_invoice_issue_request_visits WHERE issue_request_id=c.original_issue AND visit_id=ANY(c.visit_ids);GET DIAGNOSTICS n=ROW_COUNT;IF n<>cardinality(c.visit_ids) THEN RAISE EXCEPTION 'P0929C_QUEUE_MEMBERSHIP_HOLD';END IF;
 DELETE FROM public.daftra_p0906_operation_visits WHERE operation_id=c.original_operation AND visit_id=ANY(c.visit_ids);GET DIAGNOSTICS n=ROW_COUNT;IF n<>cardinality(c.visit_ids) THEN RAISE EXCEPTION 'P0929C_LEDGER_MEMBERSHIP_HOLD';END IF;
 UPDATE petatoe_p0913.correction_cycles SET state='released',release_at=clock_timestamp(),receipt_boundary=floor WHERE id=c.id;
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='release';
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 RETURN jsonb_build_object('released',true,'replay',false,'cycleId',c.id,'requestId',c.request_id,'unlockAllowed',true,'dispatchAllowed',false);
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.release_correction(uuid,uuid,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;

-- At the explicit final issue handoff, freeze the final edited collection as
-- a new local receipt. Draft edits remain audit events, not receipt evidence.
-- No external bank operation is performed by this local record.
CREATE FUNCTION petatoe_p0913.correction_record_new_collection(p_request uuid,p_visit uuid,p_ids uuid[],p_actor uuid)
RETURNS void LANGUAGE plpgsql SET search_path='' AS $f$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE;co public.installation_request_collection%ROWTYPE;r public.installation_requests%ROWTYPE;amount numeric;method text;dt timestamptz;ref text;op text;ph text;floor bigint;ev bigint;n integer;
BEGIN
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released' AND replacement_issue IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN;END IF;
 IF c.actor<>p_actor OR auth.uid() IS DISTINCT FROM p_actor OR NOT(p_visit=ANY(p_ids)) OR (SELECT array_agg(x ORDER BY x) FROM unnest(c.visit_ids) x) IS DISTINCT FROM p_ids OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.request_id=p_request AND s.actor_id=p_actor AND s.plan_schema_version=2 AND NOT s.service_only AND s.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0929C_HANDOFF_SCOPE';END IF;
 SELECT * INTO STRICT co FROM public.installation_request_collection WHERE installation_request_id=p_request FOR UPDATE;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request;
 amount:=co.amount_collected;method:=co.payment_method;
 IF amount<0 OR amount<>round(amount,2) OR amount>r.final_amount OR (amount>0 AND method NOT IN ('نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة')) OR (amount>0 AND method IS NULL) OR co.invoice_number IS NOT NULL OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence WHERE request_id=p_request AND event_id>c.receipt_boundary) THEN RAISE EXCEPTION 'P0929C_NEW_COLLECTION_HOLD';END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,p_actor,'handoff');
 -- Separate the draft changes from the single receipt created at final confirmation.
 UPDATE public.installation_request_collection SET amount_collected=0,collection_status='غير محصل',payment_method=NULL,collection_reference=NULL,collected_at=NULL,collected_by=NULL,updated_at=clock_timestamp() WHERE installation_request_id=p_request;
 SELECT coalesce(max(event_id),0) INTO floor FROM public.installation_collection_events WHERE request_id=p_request;
 UPDATE petatoe_p0913.correction_cycles SET receipt_boundary=floor WHERE id=c.id;
 IF amount=0 THEN RETURN;END IF;
 dt:=clock_timestamp();ref:='PETATOE-CORR-'||c.id::text;op:='p0929c:collection:'||c.id::text;
 ph:=md5(jsonb_build_object('requestId',p_request,'visitId',p_visit,'amount',amount,'paymentMethod',method,'reference',ref,'notes','correction reissue')::text);
 UPDATE public.installation_request_collection SET amount_collected=amount,collection_status=CASE WHEN amount=r.final_amount THEN 'محصل بالكامل' ELSE 'محصل جزئيًا' END,payment_method=method,collection_reference=ref,collected_at=dt,collected_by=p_actor,updated_at=dt WHERE installation_request_id=p_request;
 SELECT count(*),min(event_id) INTO n,ev FROM public.installation_collection_events WHERE request_id=p_request AND event_id>floor AND transaction_id=pg_current_xact_id() AND old_amount=0 AND new_amount=amount AND new_method=method AND new_collected_at=dt AND new_collected_by=p_actor AND actor_id=p_actor AND new_reference=ref;
 IF n<>1 THEN RAISE EXCEPTION 'P0929C_NEW_RECEIPT_EVENT';END IF;
 INSERT INTO public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)
 VALUES(p_actor,op,'collection',p_request,p_visit,ph,jsonb_build_object('ok',true,'amountCollected',amount,'collectionAt',dt,'paymentMethod',method,'visitIds',to_jsonb(p_ids),'correctionCycle',c.id));
 INSERT INTO public.installation_collection_receipt_evidence(event_id,actor_id,operation_key,payload_hash,request_id,anchor_visit_id,visit_ids,amount,payment_method,collected_at)
 VALUES(ev,p_actor,op,ph,p_request,p_visit,p_ids,amount,method,dt);
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.correction_record_new_collection(uuid,uuid,uuid[],uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION petatoe_p0913.correction_bind_replacement() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE;
BEGIN
 SELECT * INTO c FROM petatoe_p0913.correction_cycles WHERE request_id=NEW.request_id AND state='released' AND replacement_issue IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN NEW;END IF;
 IF NEW.status<>'awaiting_issue' OR NEW.actor_id<>c.actor OR NEW.snapshot->>'roundingContract' IS DISTINCT FROM 'EXPANDED_COLLECTION_V4' OR (SELECT array_agg(x ORDER BY x) FROM unnest(NEW.visit_ids) x) IS DISTINCT FROM (SELECT array_agg(x ORDER BY x) FROM unnest(c.visit_ids) x) OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_tx_permit p WHERE p.tx=pg_current_xact_id() AND p.cycle_id=c.id AND p.actor=c.actor AND p.action='handoff') THEN RAISE EXCEPTION 'P0929C_REPLACEMENT_BIND_HOLD';END IF;
 UPDATE petatoe_p0913.correction_cycles SET replacement_issue=NEW.id WHERE id=c.id;
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='handoff';
 RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.correction_bind_replacement() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER p0929c_bind_replacement AFTER INSERT ON public.daftra_invoice_issue_requests FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.correction_bind_replacement();

CREATE OR REPLACE FUNCTION petatoe_p0913.controlled_candidate(p_request uuid, p_visit uuid, p_lines jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE v public.installation_execution_visits%ROWTYPE; day date; line jsonb;
BEGIN
 SELECT * INTO v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request;
 IF NOT FOUND OR v.status IS DISTINCT FROM 'بانتظار التأكيد' THEN RETURN false; END IF;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF petatoe_p0913.correction_active_finance(p_request) THEN RETURN false; END IF;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN RETURN petatoe_p0913.expanded_dispatch_active((SELECT revision FROM public.daftra_integration_settings WHERE singleton)) AND day IS NOT NULL AND day<=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',statement_timestamp() AT TIME ZONE 'Asia/Riyadh') AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day);END IF;
 IF petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF petatoe_p0913.expanded_dispatch_active((SELECT revision FROM public.daftra_integration_settings WHERE singleton)) AND day IS NOT NULL AND day<=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF day IS DISTINCT FROM (statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RETURN false; END IF;
 IF petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF petatoe_p0913.expanded_dispatch_active((SELECT revision FROM public.daftra_integration_settings WHERE singleton)) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN RETURN true; END IF;
 IF (SELECT count(*) FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0)<>1 THEN RAISE EXCEPTION 'CONTROLLED_LINE_SCOPE'; END IF;
 SELECT x INTO STRICT line FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0;
 IF (line->>'executedQuantity')::numeric<>1 OR NOT EXISTS(
 SELECT 1 FROM public.installation_request_services rs JOIN public.daftra_p0906_catalog_candidates d ON d.crm_id=rs.service_type_id AND d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id=247
 JOIN public.installation_requests r ON r.id=rs.installation_request_id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.installation_team_assignment_history h ON h.installation_team_id=v.installation_team_id AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day)
 JOIN public.appointment_cars car ON car.id=h.appointment_car_id
 JOIN public.daftra_p0906_catalog_candidates src ON src.kind='source' AND src.crm_id=car.id AND src.crm_name=car.name AND src.branch_id=1 AND src.daftra_id=2
 WHERE rs.id=(line->>'requestServiceId')::uuid AND rs.installation_request_id=p_request AND rs.unit_price=300 AND r.tax_rate=15 AND r.discount_amount=0
 AND petatoe_p0913.service_contract_eligible(rs.service_type_id,247,1,345,2,3,1)
 ) THEN RAISE EXCEPTION 'CONTROLLED_CONTRACT_HOLD'; END IF;

 RETURN true;
EXCEPTION WHEN OTHERS THEN RETURN false;
END $function$
;

CREATE OR REPLACE FUNCTION petatoe_p0913.authorize_controlled_live(p_actor uuid, p_request uuid, p_visit uuid, p_revision bigint, p_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; v public.installation_execution_visits%ROWTYPE; b jsonb; prior_sub text; prior_claims text; day date; exp timestamptz; line jsonb; authorized_now timestamptz; plan_version integer:=1; only_service boolean:=false; stock_exp timestamptz;
BEGIN
 -- The settings row is share-locked by the existing write guard; serialize with those writes.
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_mode m WHERE m.singleton AND m.enabled AND m.settings_revision=s.revision) OR s.requested_mode<>'manual' OR s.revision IS DISTINCT FROM p_revision OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'CONTROLLED_MODE_HOLD'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'CONTROLLED_ACTOR_HOLD'; END IF;
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_SCOPE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'CONTROLLED_BUSY'; END IF;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR (day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND NOT ((petatoe_p0913.expanded_dispatch_active(p_revision) AND day IS NOT NULL AND day<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day)) OR petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor))) THEN RAISE EXCEPTION 'CONTROLLED_DATE_OR_STATUS_HOLD'; END IF;
 IF petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'CONTROLLED_EXISTING_INVOICE_HOLD'; END IF;
 SELECT max(least(t.expires_at,t.observed_at+interval '15 minutes')) INTO exp FROM petatoe_p0913.linked_audit_baseline t
 JOIN public.daftra_invoice_issue_requests q ON q.id=t.issue_id AND q.status='complete'
 JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id
 JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.fingerprint=t.fingerprint
 WHERE t.branch_id=1 AND t.settings_revision=s.revision AND t.expires_at>clock_timestamp() AND t.observed_at>clock_timestamp()-interval '15 minutes' AND t.permissions @> '[24,2109,2118,4,25,131]'::jsonb;
 IF exp IS NULL OR exp<=clock_timestamp()+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 prior_sub:=current_setting('request.jwt.claim.sub',true);prior_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 b:=public.daftra_p09_review_issue_handoff(p_request,p_visit,p_visit_ids,p_lines);
 PERFORM set_config('request.jwt.claim.sub',coalesce(prior_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(prior_claims,''),true);
 IF b->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR b->>'scopeSha256' IS NULL OR b->>'revision' IS DISTINCT FROM p_revision::text THEN RAISE EXCEPTION 'CONTROLLED_SCOPE_HOLD'; END IF;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN
  IF NOT petatoe_p0913.expanded_dispatch_active(p_revision) OR NOT petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.id=petatoe_p0913.correction_open_cycle(p_request) AND c.actor=p_actor) THEN RAISE EXCEPTION 'P0929C_CORRECTION_CANDIDATE_HOLD';END IF;
  plan_version:=2;only_service:=false;
 ELSIF petatoe_p0913.fixed_discount_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=3;
 ELSIF petatoe_p0913.expanded_dispatch_active(p_revision) AND day IS NOT NULL AND day<=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')) AND petatoe_p0913.expanded_candidate(p_request,p_visit,p_lines,day) THEN
  plan_version:=2;
 ELSIF petatoe_p0913.service_only_candidate(p_request,p_visit,p_lines,day) OR (petatoe_p0913.multi_service_candidate(p_request,p_visit,p_lines,day) AND EXISTS(SELECT 1 FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=p_actor)) THEN
  stock_exp:=petatoe_p0913.service_only_stock_expiry(p_revision);
  IF stock_exp IS NULL THEN RAISE EXCEPTION 'P0925_SERVICE_STOCK_COVERAGE_HOLD'; END IF;
  exp:=least(exp,stock_exp);
  plan_version:=2;only_service:=true;
 ELSE
 IF (SELECT count(*) FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0)<>1 THEN RAISE EXCEPTION 'CONTROLLED_LINE_SCOPE'; END IF;
 SELECT x INTO STRICT line FROM jsonb_array_elements(p_lines) x WHERE (x->>'executedQuantity')::numeric>0;
 IF (line->>'executedQuantity')::numeric<>1 OR NOT EXISTS(
 SELECT 1 FROM public.installation_request_services rs JOIN public.daftra_p0906_catalog_candidates d ON d.crm_id=rs.service_type_id AND d.kind='item' AND d.branch_id=1 AND d.crm_active AND d.daftra_id=247
 JOIN public.installation_requests r ON r.id=rs.installation_request_id
 JOIN public.daftra_customer_links c ON c.crm_id=r.customer_id AND c.branch_id=1
 JOIN public.installation_team_assignment_history h ON h.installation_team_id=v.installation_team_id AND h.effective_from<=day AND (h.effective_to IS NULL OR h.effective_to>=day)
 JOIN public.appointment_cars car ON car.id=h.appointment_car_id
 JOIN public.daftra_p0906_catalog_candidates src ON src.kind='source' AND src.crm_id=car.id AND src.crm_name=car.name AND src.branch_id=1 AND src.daftra_id=2
 WHERE rs.id=(line->>'requestServiceId')::uuid AND rs.installation_request_id=p_request AND rs.unit_price=300 AND r.tax_rate=15 AND r.discount_amount=0
 AND petatoe_p0913.service_contract_eligible(rs.service_type_id,247,1,345,2,3,1)
 ) THEN RAISE EXCEPTION 'CONTROLLED_CONTRACT_HOLD'; END IF;
 END IF;
 authorized_now:=clock_timestamp();
 exp:=least(exp,authorized_now+interval '15 minutes');
 IF exp<=authorized_now+interval '2 minutes' THEN RAISE EXCEPTION 'CONTROLLED_FRESH_COVERAGE_HOLD'; END IF;
 INSERT INTO petatoe_p0913.controlled_live_scope(singleton,request_id,anchor_visit_id,actor_id,settings_revision,scope_sha256,execution_date,authorized_at,expires_at,plan_schema_version,service_only)
 VALUES(true,p_request,p_visit,p_actor,p_revision,b->>'scopeSha256',day,authorized_now,exp,plan_version,only_service)
 ON CONFLICT(singleton) DO UPDATE SET request_id=excluded.request_id,anchor_visit_id=excluded.anchor_visit_id,actor_id=excluded.actor_id,settings_revision=excluded.settings_revision,scope_sha256=excluded.scope_sha256,execution_date=excluded.execution_date,authorized_at=excluded.authorized_at,expires_at=excluded.expires_at,plan_schema_version=excluded.plan_schema_version,service_only=excluded.service_only;
 RETURN jsonb_build_object('scopeAuthorized',true,'mode','manual','requestId',p_request,'visitId',p_visit,'expiresAt',exp,'dispatchAllowed',false);
END $function$
;

CREATE OR REPLACE FUNCTION petatoe_p0913.prepare_general_issue_request(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_expected_revision bigint, p_expected_scope_sha256 text, p_lines jsonb, p_remaining_action text, p_schedule jsonb, p_notes text, p_operation_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); ready jsonb; plan jsonb; s public.daftra_integration_settings%ROWTYPE; r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE; prior public.daftra_invoice_issue_requests%ROWTYPE;
 ids uuid[]; after_ids uuid[]; review jsonb; intent_data jsonb; frozen jsonb; line_data jsonb; receipts jsonb; f record; req_id uuid; day date; cname text; collected numeric; multi_issue_date date; expanded_issue_date date; op_key text:=nullif(btrim(p_operation_key),'');
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=uid AND p.is_active AND p.role='super_admin') OR NOT coalesce(public.has_screen_permission('installationCompletion','edit'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','view'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','add'),false) THEN RAISE EXCEPTION 'P090607B_DENIED' USING ERRCODE='42501'; END IF;
 IF p_request IS NULL OR p_visit IS NULL OR op_key IS NULL OR length(op_key)>200 OR p_remaining_action IS DISTINCT FROM 'completed' OR p_expected_scope_sha256 IS NULL OR p_expected_scope_sha256 !~ '^[0-9a-f]{64}$' OR current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P090607B_INVALID_HANDOFF' USING ERRCODE='22023'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.revision IS DISTINCT FROM p_expected_revision OR NOT ((s.requested_mode='live' AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE singleton AND enabled FOR SHARE)) OR petatoe_p0913.controlled_scope_allowed(uid,p_request,p_visit,p_expected_revision,p_expected_scope_sha256)) THEN RAISE EXCEPTION 'P090607B_HANDOFF_NOT_ACTIVATED' USING ERRCODE='55000'; END IF;
 IF op_key IS DISTINCT FROM ('p0913:'||p_expected_scope_sha256) OR p_schedule IS NOT NULL OR length(coalesce(p_notes,''))>4000 THEN RAISE EXCEPTION 'P090607C_UNSUPPORTED_INPUT' USING ERRCODE='22023'; END IF;

 IF coalesce(cardinality(p_expected_visit_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_expected_visit_ids,NULL::uuid) IS NOT NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'P090607B_INVALID_INPUT' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P090607B_INVALID_LINES' USING ERRCODE='22023'; END IF;
 SELECT array_agg(x ORDER BY x) INTO ids FROM unnest(p_expected_visit_ids) x;
 intent_data:=jsonb_build_object('requestId',p_request,'visitId',p_visit,'visitIds',ids,'revision',p_expected_revision,'scopeSha256',p_expected_scope_sha256,'lines',p_lines,'remainingAction',p_remaining_action,'schedule',p_schedule,'notes',p_notes);
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P090607B_REQUEST_BUSY' USING ERRCODE='55P03'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended(uid::text||':'||op_key,0)) THEN RAISE EXCEPTION 'P090607B_OPERATION_BUSY' USING ERRCODE='55P03'; END IF;
 SELECT * INTO prior FROM public.daftra_invoice_issue_requests WHERE actor_id=uid AND operation_key=op_key;
 IF FOUND THEN
  IF prior.intent IS DISTINCT FROM intent_data OR prior.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(prior.snapshot::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P090607B_REPLAY_CONFLICT'; END IF;
  RETURN jsonb_build_object('id',prior.id,'replay',true,'dispatchAllowed',false);
 END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request FOR UPDATE;
 PERFORM 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) ORDER BY x.id FOR UPDATE;
 review:=public.daftra_p09_review_issue_handoff(p_request,p_visit,ids,p_lines);
 IF review->'scopeReady' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'P090607B_SCOPE_HOLD: %',review->'blockers'; END IF;

 IF review->>'scopeSha256' IS DISTINCT FROM p_expected_scope_sha256 THEN RAISE EXCEPTION 'P090607B_SOURCE_CHANGED' USING ERRCODE='40001'; END IF;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 SELECT a.issue_date INTO multi_issue_date FROM petatoe_p0913.multi_service_context(p_request,p_visit) a WHERE a.request_id=p_request AND a.visit_id=p_visit AND a.actor_id=uid AND a.settings_revision=s.revision AND a.execution_date=day AND a.issue_date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND petatoe_p0913.multi_service_scope_safe(p_request,p_visit);
 SELECT (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date INTO expanded_issue_date FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2 AND NOT c.service_only AND petatoe_p0913.expanded_dispatch_active(s.revision) AND day<= (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND date_trunc('month',day::timestamp)=date_trunc('month',(clock_timestamp() AT TIME ZONE 'Asia/Riyadh'));
 IF day IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date AND multi_issue_date IS NULL AND expanded_issue_date IS NULL THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 IF petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'P0913_EXISTING_FINANCIAL_SCOPE'; END IF;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN
  IF expanded_issue_date IS NULL THEN RAISE EXCEPTION 'P0929C_V4_REQUIRED';END IF;
  PERFORM petatoe_p0913.correction_record_new_collection(p_request,p_visit,ids,uid);
 END IF;
 PERFORM public.reconcile_installation_collection_stage_for_completion(p_request,p_visit);
 PERFORM public.confirm_installation_actual_quantities_safe_v1(p_request,p_visit,cardinality(ids)>1,p_lines,p_remaining_action,p_schedule,p_notes,op_key);
 SELECT array_agg(x ORDER BY x) INTO after_ids FROM unnest(public.get_installation_execution_group_visit_ids(p_request,p_visit)) x;
 IF EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.installation_request_id=p_request AND NOT(x.id=ANY(ids)) AND x.status NOT IN ('مؤكدة','ملغاة')) THEN RAISE EXCEPTION 'P090607B_UNEXPECTED_REMAINING_VISIT'; END IF;
 IF after_ids IS DISTINCT FROM ids OR EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) AND (x.status IS DISTINCT FROM 'مؤكدة' OR x.confirmed_at IS NULL)) THEN RAISE EXCEPTION 'P090607B_CONFIRMATION_SCOPE_CHANGED'; END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices q WHERE q.installation_request_id=p_request AND (q.installation_execution_visit_id IS NULL OR q.installation_execution_visit_id=ANY(ids)) AND q.status IS DISTINCT FROM 'ملغاة') THEN RAISE EXCEPTION 'P090607B_UNEXPECTED_LOCAL_INVOICE'; END IF;
 -- Verify that the existing confirmation routine stored exactly the submitted quantities,
 -- including zero lines, before a request is queued. No client price is accepted.
 IF EXISTS(WITH submitted AS (SELECT (x->>'requestServiceId')::uuid sid,(x->>'executedQuantity')::numeric qty FROM jsonb_array_elements(p_lines) x), actual AS (SELECT request_service_id sid,coalesce(sum(executed_quantity),0) qty FROM public.installation_execution_visit_services WHERE visit_id=ANY(ids) GROUP BY request_service_id) SELECT 1 FROM submitted a FULL JOIN actual b USING(sid) WHERE coalesce(a.qty,0) IS DISTINCT FROM coalesce(b.qty,0)) THEN RAISE EXCEPTION 'P090607B_CONFIRMED_QUANTITY_MISMATCH'; END IF;
 IF EXISTS(SELECT 1 FROM public.installation_execution_visit_services x WHERE x.visit_id=ANY(ids) AND x.executed_quantity IS NULL) THEN RAISE EXCEPTION 'P090607B_QUANTITY_NOT_FINAL'; END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request;
 SELECT coalesce(jsonb_agg(jsonb_build_object('serviceId',q.request_service_id,'typeId',rs.service_type_id,'name',coalesce(st.name,''),'quantity',q.qty,'unitPrice',rs.unit_price) ORDER BY q.request_service_id),'[]'::jsonb) INTO line_data FROM (SELECT vs.request_service_id,sum(vs.executed_quantity) qty FROM public.installation_execution_visit_services vs WHERE vs.visit_id=ANY(ids) GROUP BY vs.request_service_id HAVING sum(vs.executed_quantity)>0) q JOIN public.installation_request_services rs ON rs.id=q.request_service_id AND rs.installation_request_id=p_request LEFT JOIN public.installation_service_types st ON st.id=rs.service_type_id;
 IF jsonb_array_length(line_data) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P090607B_EMPTY_CONFIRMED_LINES'; END IF;
 SELECT * INTO STRICT f FROM public.get_installation_execution_group_invoice_financials(p_request,p_visit);
 IF f.invoice_amount IS NULL OR f.final_amount_including_tax IS NULL OR f.invoice_amount<0 OR f.final_amount_including_tax<f.invoice_amount THEN RAISE EXCEPTION 'P090607B_FINANCIAL_TOTAL_INVALID'; END IF;
 SELECT coalesce(c.customer_name,'') INTO cname FROM public.customers c WHERE c.id=r.customer_id;
 SELECT c.amount_collected INTO collected FROM public.installation_request_collection c WHERE c.installation_request_id=p_request;
 SELECT coalesce(jsonb_agg(jsonb_build_object('eventId',e.event_id,'amount',e.amount,'paymentMethod',e.payment_method,'collectedAt',e.collected_at,'visitIds',e.visit_ids) ORDER BY e.event_id),'[]'::jsonb) INTO receipts FROM public.installation_collection_receipt_evidence e WHERE e.request_id=p_request AND e.event_id>petatoe_p0913.correction_receipt_floor(p_request) AND cardinality(e.visit_ids)>0 AND e.visit_ids<@ids;
 IF multi_issue_date IS NOT NULL AND expanded_issue_date IS NULL THEN
  IF petatoe_p0913.reviewed_multi_receipt(p_request,p_visit) IS NULL THEN RAISE EXCEPTION 'P0925H_RECEIPT_HOLD'; END IF;
  receipts:=jsonb_build_array(petatoe_p0913.reviewed_multi_receipt(p_request,p_visit));
 END IF;
 frozen:=jsonb_build_object('requestNumber',r.request_number,'customerId',r.customer_id,'customerName',coalesce(cname,''),'executionDate',day,'teamId',v.installation_team_id,'visitCount',cardinality(ids),'lines',line_data,'net',f.invoice_amount,'gross',f.final_amount_including_tax,'taxRate',r.tax_rate,'requestDiscount',r.discount_amount,'priceBasis','stored_petatoe_unit_price_requires_remote_mapping','cumulativeCollectionInformational',collected,'receiptEventIds',(SELECT coalesce(jsonb_agg(x->'eventId' ORDER BY (x->>'eventId')::bigint),'[]'::jsonb) FROM jsonb_array_elements(receipts) x),'receipts',receipts,'financialApproved',false,'scopeSha256',p_expected_scope_sha256,'modeRevision',s.revision);
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=2) THEN
  IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.service_only AND (petatoe_p0913.service_only_scope_safe(p_request,p_visit) OR (multi_issue_date IS NOT NULL AND petatoe_p0913.multi_service_scope_safe(p_request,p_visit)))) AND NOT petatoe_p0913.expanded_dispatch_active(s.revision) THEN RAISE EXCEPTION 'P0919F_EXPANDED_DISABLED'; END IF;
  frozen:=frozen||jsonb_build_object('planSchemaVersion',2);
  IF expanded_issue_date IS NOT NULL THEN frozen:=frozen||jsonb_build_object('roundingContract','EXPANDED_COLLECTION_V4','issueDate',expanded_issue_date); END IF;
  IF multi_issue_date IS NOT NULL AND expanded_issue_date IS NULL THEN IF NOT petatoe_p0913.multi_service_scope_safe(p_request,p_visit) THEN RAISE EXCEPTION 'P0925F_MULTI_SCOPE_HOLD';END IF; frozen:=frozen||jsonb_build_object('roundingContract','MULTI_SERVICE_EXACT_4DP','issueDate',multi_issue_date); END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.anchor_visit_id=p_visit AND c.actor_id=uid AND c.settings_revision=s.revision AND c.scope_sha256=p_expected_scope_sha256 AND c.plan_schema_version=3) THEN
  frozen:=frozen||jsonb_build_object('planSchemaVersion',3,'discountType',r.discount_type,'discountValue',r.discount_value);
 END IF;
 INSERT INTO public.daftra_invoice_issue_requests(request_id,anchor_visit_id,visit_ids,actor_id,operation_key,intent,snapshot,snapshot_sha256) VALUES(p_request,p_visit,ids,uid,op_key,intent_data,frozen,encode(sha256(convert_to(frozen::text,'UTF8')),'hex')) RETURNING id INTO req_id;
 INSERT INTO public.daftra_invoice_issue_request_visits(visit_id,issue_request_id) SELECT x,req_id FROM unnest(ids) x;
 ready:=petatoe_p0913.read_issue(req_id);
 IF (ready @> '{"status":"READ_ONLY","membershipExact":true,"snapshotIntegrity":true,"clientMappingMatched":true,"sourceMappingMatched":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR coalesce((ready->>'lineCount')::int,0)<1 OR ready->>'lineCount' IS DISTINCT FROM ready->>'matchedLineCount' THEN RAISE EXCEPTION 'P0913_READINESS'; END IF;
 -- Any failed financial contract rolls back confirmation, receipt reconciliation and queue insertion together.
 plan:=petatoe_p0913.build_paid_service_plan(req_id);
 IF EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.singleton AND c.request_id=p_request AND c.actor_id=uid AND c.scope_sha256=p_expected_scope_sha256 AND c.service_only) AND (plan->>'schemaVersion' IS DISTINCT FROM '2' OR (multi_issue_date IS NULL AND jsonb_array_length(plan->'intent'->'lines')<>1) OR (multi_issue_date IS NOT NULL AND (plan#>>'{intent,roundingContract}' IS DISTINCT FROM 'MULTI_SERVICE_EXACT_4DP' OR plan#>>'{intent,issueDate}' IS DISTINCT FROM multi_issue_date::text)) OR EXISTS(SELECT 1 FROM jsonb_array_elements(plan->'intent'->'lines') x WHERE x->'stock' IS DISTINCT FROM 'false'::jsonb OR x->>'expectedType' IS DISTINCT FROM '2')) THEN RAISE EXCEPTION 'P0925_SERVICE_PLAN_HOLD'; END IF;
 IF plan->>'issueRequestId' IS DISTINCT FROM req_id::text OR plan->>'requestId' IS DISTINCT FROM p_request::text OR plan->>'snapshotSha256' IS DISTINCT FROM encode(sha256(convert_to(frozen::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'P0913_PLAN_INTEGRITY'; END IF;
 RETURN jsonb_build_object('id',req_id,'replay',false,'dispatchAllowed',false,'planPrepared',true);
END $function$
;

CREATE OR REPLACE FUNCTION petatoe_p0913.reserve_issue(p_issue uuid, p_actor uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
 IF petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL) THEN RAISE EXCEPTION 'P0913_LOCAL_REFERENCE'; END IF;
 plan:=petatoe_p0913.build_paid_service_plan(p_issue);
 IF coalesce(plan#>>'{intent,issueDate}',plan#>>'{intent,executionDate}')::date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date THEN RAISE EXCEPTION 'P0913_EXECUTION_DATE_HOLD'; END IF;
 IF plan#>>'{intent,roundingContract}' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP','EXPANDED_COLLECTION_V4') AND NOT petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision) THEN RAISE EXCEPTION 'P0925F_CONTROLLED_ONLY';END IF;
 reserved:=public.daftra_p0906_ledger_reserve('invoice',NULL,p_actor,plan,q.visit_ids);
 stored:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF stored->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR stored->'plan' IS DISTINCT FROM plan OR stored->>'operationId' IS DISTINCT FROM reserved->>'id' OR stored->>'fingerprint' IS DISTINCT FROM reserved->>'fingerprint' THEN RAISE EXCEPTION 'P0913_RESERVATION_INTEGRITY'; END IF;
 RETURN jsonb_build_object('operationId',reserved->'id','fingerprint',reserved->'fingerprint','state',reserved->'state','replay',reserved->'replay','dispatchAllowed',false);
END $function$
;

CREATE OR REPLACE FUNCTION petatoe_p0913.read_issue(p_issue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('eventId',e.event_id,'amount',e.amount,'paymentMethod',e.payment_method,'collectedAt',e.collected_at,'visitIds',e.visit_ids) ORDER BY e.event_id),'[]'::jsonb) INTO receipts FROM public.installation_collection_receipt_evidence e WHERE e.request_id=q.request_id AND e.event_id>petatoe_p0913.correction_receipt_floor(q.request_id) AND cardinality(e.visit_ids)>0 AND e.visit_ids<@canonical;
 IF q.snapshot->>'roundingContract'='MULTI_SERVICE_EXACT_4DP' THEN
  IF petatoe_p0913.reviewed_multi_receipt(q.request_id,q.anchor_visit_id) IS NULL THEN RETURN jsonb_build_object('status','RECEIPT_HOLD','dispatchAllowed',false); END IF;
  receipts:=jsonb_build_array(petatoe_p0913.reviewed_multi_receipt(q.request_id,q.anchor_visit_id));
 END IF;
 IF q.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4' AND (NOT EXISTS(SELECT 1 FROM public.installation_request_collection c WHERE c.installation_request_id=q.request_id AND c.amount_collected IS NOT DISTINCT FROM (q.snapshot->>'cumulativeCollectionInformational')::numeric) OR EXISTS(SELECT 1 FROM public.installation_collection_receipt_evidence e WHERE e.request_id=q.request_id AND e.event_id>petatoe_p0913.correction_receipt_floor(q.request_id) AND (cardinality(e.visit_ids)=0 OR NOT e.visit_ids<@canonical))) THEN RETURN jsonb_build_object('status','RECEIPT_HOLD','dispatchAllowed',false);END IF;
 plan:=public.daftra_p09_internal_invoice_plan(canonical);
 RETURN jsonb_build_object('status','READ_ONLY','issueId',q.id,'queueState',q.status,'mode',s.requested_mode,'settingsRevision',s.revision,'snapshotIntegrity',true,'membershipExact',true,'clientMappingMatched',client_count=1,'sourceMappingMatched',source_count=1,'lineCount',line_count,'matchedLineCount',matched_count,'financialTotalsMatch',f.invoice_amount IS NOT DISTINCT FROM (q.snapshot->>'net')::numeric AND f.final_amount_including_tax IS NOT DISTINCT FROM (q.snapshot->>'gross')::numeric,'receiptEvidenceMatch',receipts IS NOT DISTINCT FROM q.snapshot->'receipts','ledgerReason',plan->>'reason','ledgerState',plan->>'ledgerState','ledgerRevision',plan->'ledgerRevision','localInvoiceCount',(SELECT count(*) FROM public.sales_invoices i WHERE i.installation_request_id=q.request_id AND (i.installation_execution_visit_id IS NULL OR i.installation_execution_visit_id=ANY(canonical)) AND i.status IS DISTINCT FROM 'ملغاة'),'dispatchAllowed',false,'reservationAllowed',false,'localConfirmationAllowed',false);
END
$function$
;

CREATE OR REPLACE FUNCTION petatoe_p0913.finalize_verified_collection(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE;
 e petatoe_p12.finalization_evidence%ROWTYPE; snap jsonb; ready jsonb; intent jsonb; pay jsonb;
 canon uuid; customer uuid; created jsonb; local_id uuid; old_sub text; old_claims text;
 settings_mode text; a public.sales_invoices%ROWTYPE;
BEGIN
 IF p_issue IS NULL OR p_actor IS NULL OR p_operation IS NULL OR current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_FINALIZE_INPUT'; END IF;
 SELECT requested_mode INTO STRICT settings_mode FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 snap:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF l.kind<>'invoice' OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint
 OR snap->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR snap->>'operationId' IS DISTINCT FROM l.id::text
 OR snap->>'fingerprint' IS DISTINCT FROM l.fingerprint OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text
 OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 OR l.plan->>'requestId' IS DISTINCT FROM q.request_id::text OR l.plan->>'anchorVisitId' IS DISTINCT FROM q.anchor_visit_id::text
 THEN RAISE EXCEPTION 'P0913_FINALIZE_SCOPE'; END IF;
 IF q.status='complete' THEN RAISE EXCEPTION 'P0928_COLLECTION_REPLAY_USE_STATUS';END IF;
 IF q.status<>'awaiting_issue' OR l.state<>'remote_verified' OR l.revision IS DISTINCT FROM p_revision OR l.remote_id IS DISTINCT FROM p_remote_invoice
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LEDGER_HOLD'; END IF;
 -- The only caller is an owner-only future trusted adapter. This proof contract is NOT remote proof by itself.
 IF p_remote_invoice IS NULL OR p_remote_invoice<=0 OR p_remote_payment IS NOT NULL OR p_payment_journal IS NOT NULL OR p_invoice_journal IS NULL OR p_invoice_journal<=0 OR p_invoice_number IS NULL OR p_invoice_number !~ '^[A-Za-z0-9/_-]{1,64}$' OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,'remoteInvoice',p_remote_invoice,'invoiceNumber',p_invoice_number,'invoiceJournal',p_invoice_journal,'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true,'accountMappingVerified',true,'taxDetailMatch',true,'issueDateVerified',true)) IS NOT TRUE THEN RAISE EXCEPTION 'P0928_COLLECTION_PROOF_HOLD';END IF;
 intent:=l.plan->'intent';
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) OR NOT petatoe_p0913.collection_proof_matches(l.plan,p_proof) OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan THEN RAISE EXCEPTION 'P0928_COLLECTION_CONTRACT_HOLD';END IF;

 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR (petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE invoice_number=p_invoice_number))
 OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL)
 OR (SELECT count(*) FROM public.installation_request_collection WHERE installation_request_id=q.request_id)<>1
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LOCAL_HOLD'; END IF;
 SELECT v.id INTO STRICT canon FROM public.installation_execution_visits v WHERE v.id=ANY(q.visit_ids) ORDER BY v.visit_no,v.id::text LIMIT 1;
 SELECT customer_id INTO STRICT customer FROM public.installation_requests WHERE id=q.request_id;
 IF customer IS DISTINCT FROM (q.snapshot->>'customerId')::uuid THEN RAISE EXCEPTION 'P0913_CUSTOMER_SCOPE'; END IF;
 INSERT INTO petatoe_p0913.local_finalize_permit VALUES(pg_current_xact_id(),q.id,l.id,q.request_id,canon,p_actor,customer,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,(intent->>'net')::numeric,p_remote_invoice);
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 created:=public.create_sales_invoice_from_installation_visit_safe_v1(q.request_id,q.anchor_visit_id,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,false,'daftra-finalize:'||l.id::text);
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 local_id:=(created->>'id')::uuid;
 SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=local_id AND installation_request_id=q.request_id AND installation_execution_visit_id=canon AND invoice_number=p_invoice_number AND invoice_amount=(intent->>'net')::numeric AND invoice_date=coalesce(intent->>'invoiceDate',intent->>'executionDate')::date AND status='صادرة' AND NOT is_without_invoice;
 IF NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=p_invoice_number) THEN RAISE EXCEPTION 'P0913_FINALIZE_COLLECTION_HOLD'; END IF;
 INSERT INTO petatoe_p12.finalization_evidence(issue,operation,local_invoice,remote_invoice,remote_payment,invoice_journal,payment_journal,electronic_status,approved_actor,executed_by)
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',p_actor,'p0928_collection_v4');
 INSERT INTO petatoe_p0913.collection_finalization(issue,gross,collected,outstanding,payment_count) VALUES(q.id,(intent->>'gross')::numeric,(intent->>'collected')::numeric,(intent->>'outstanding')::numeric,jsonb_array_length(p_proof->'payments'));
 INSERT INTO petatoe_p0913.collection_payment_evidence(issue,event_id,payment_intent,remote_payment,payment_journal,proof) SELECT q.id,(x->>'eventId')::bigint,(x->>'paymentIntentId')::uuid,(x->>'remotePayment')::bigint,(x->>'paymentJournal')::bigint,x FROM jsonb_array_elements(p_proof->'payments') x;
 IF p_proof->'inventoryDispatchPending'='true'::jsonb THEN
  INSERT INTO petatoe_p0913.inventory_dispatch_pending(issue,operation,remote_invoice,store_id,observed_delivery_status)
  VALUES(q.id,l.id,p_remote_invoice,(intent->>'storeId')::bigint,p_proof->>'remoteDeliveryStatus');
 ELSIF p_proof->'stockNotRequired'='false'::jsonb THEN
  PERFORM petatoe_p0913.record_inventory_finalization(q.id,l.id,l.plan,p_proof);
 END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'complete');
 UPDATE public.daftra_invoice_issue_requests SET status='complete' WHERE id=q.id AND status='awaiting_issue';
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_FINALIZE_QUEUE_HOLD'; END IF;
 DELETE FROM petatoe_p0913.local_finalize_permit WHERE tx=pg_current_xact_id();
 RETURN jsonb_build_object('state','complete','localInvoiceId',local_id,'remoteId',p_remote_invoice,'replay',false,'dispatchAllowed',false);
END $function$
;

CREATE OR REPLACE FUNCTION petatoe_p0913.finalize_verified_paid_service(p_issue uuid, p_actor uuid, p_operation uuid, p_revision bigint, p_fingerprint text, p_remote_invoice bigint, p_invoice_number text, p_remote_payment bigint, p_invoice_journal bigint, p_payment_journal bigint, p_proof jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; l public.daftra_p0906_operation_ledger%ROWTYPE;
 e petatoe_p12.finalization_evidence%ROWTYPE; snap jsonb; ready jsonb; intent jsonb; pay jsonb;
 canon uuid; customer uuid; created jsonb; local_id uuid; old_sub text; old_claims text;
 settings_mode text; a public.sales_invoices%ROWTYPE;
BEGIN
 IF p_issue IS NULL OR p_actor IS NULL OR p_operation IS NULL OR current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P0913_FINALIZE_INPUT'; END IF;
 SELECT requested_mode INTO STRICT settings_mode FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||q.request_id::text,0)) THEN RAISE EXCEPTION 'P0913_BUSY'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue FOR UPDATE;
 IF q.actor_id IS DISTINCT FROM p_actor OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_ACTOR' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT l FROM public.daftra_p0906_operation_ledger WHERE id=p_operation FOR UPDATE;
 snap:=public.daftra_p09_internal_invoice_plan(q.visit_ids);
 IF l.kind<>'invoice' OR l.actor_id IS DISTINCT FROM p_actor OR l.fingerprint IS DISTINCT FROM p_fingerprint
 OR snap->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR snap->>'operationId' IS DISTINCT FROM l.id::text
 OR snap->>'fingerprint' IS DISTINCT FROM l.fingerprint OR l.plan->>'issueRequestId' IS DISTINCT FROM q.id::text
 OR l.plan->>'snapshotSha256' IS DISTINCT FROM q.snapshot_sha256 OR q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex')
 OR l.plan->>'requestId' IS DISTINCT FROM q.request_id::text OR l.plan->>'anchorVisitId' IS DISTINCT FROM q.anchor_visit_id::text
 THEN RAISE EXCEPTION 'P0913_FINALIZE_SCOPE'; END IF;
 IF q.status='complete' THEN
  SELECT * INTO STRICT e FROM petatoe_p12.finalization_evidence WHERE issue=q.id AND operation=l.id AND remote_invoice=l.remote_id;
  SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=e.local_invoice AND installation_request_id=q.request_id;
  IF l.state<>'complete' OR l.remote_id IS DISTINCT FROM p_remote_invoice OR a.invoice_number IS DISTINCT FROM p_invoice_number
    OR e.remote_payment IS DISTINCT FROM p_remote_payment OR e.invoice_journal IS DISTINCT FROM p_invoice_journal OR e.payment_journal IS DISTINCT FROM p_payment_journal
    OR NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=a.invoice_number)
  THEN RAISE EXCEPTION 'P0913_COMPLETE_CONFLICT'; END IF;
  RETURN jsonb_build_object('state','complete','localInvoiceId',e.local_invoice,'remoteId',e.remote_invoice,'replay',true,'dispatchAllowed',false);
 END IF;
 IF q.status<>'awaiting_issue' OR l.state<>'remote_verified' OR l.revision IS DISTINCT FROM p_revision OR l.remote_id IS DISTINCT FROM p_remote_invoice
 OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.dispatch_claim c WHERE c.operation_id=l.id AND c.issue_id=q.id AND c.actor_id=p_actor AND c.fingerprint=l.fingerprint AND c.consumed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LEDGER_HOLD'; END IF;
 -- The only caller is an owner-only future trusted adapter. This proof contract is NOT remote proof by itself.
 IF p_remote_invoice IS NULL OR p_remote_invoice<=0 OR p_remote_payment IS NULL OR p_remote_payment<=0
 OR p_invoice_journal IS NULL OR p_invoice_journal<=0 OR p_payment_journal IS NULL OR p_payment_journal<=0 OR p_invoice_journal=p_payment_journal
 OR p_invoice_number IS NULL OR p_invoice_number !~ '^[A-Za-z0-9/_-]{1,64}$'
 OR (p_proof @> jsonb_build_object('operationId',l.id,'fingerprint',l.fingerprint,'ledgerRevision',l.revision,
 'remoteInvoice',p_remote_invoice,'invoiceNumber',p_invoice_number,'remotePayment',p_remote_payment,'invoiceJournal',p_invoice_journal,'paymentJournal',p_payment_journal,
 'remoteReadComplete',true,'contentMatch',true,'paymentEvidenceVerified',true,'financialPostingVerified',true,'electronicStatus','Valid','linkedDocumentsVerified',true)) IS NOT TRUE
 THEN RAISE EXCEPTION 'P0913_FINALIZE_PROOF_HOLD'; END IF;
 IF NOT petatoe_p0913.inventory_proof_matches(l.plan,p_proof) THEN RAISE EXCEPTION 'P0919D_INVENTORY_PROOF_HOLD'; END IF;
 intent:=l.plan->'intent'; pay:=l.plan->'paymentEvents'->0;
 IF intent->>'roundingContract' IN ('MULTI_SERVICE_EXACT_4DP','EXPANDED_PAID_EXACT_4DP') AND (p_proof->'issueDateVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'issueDate' IS DISTINCT FROM q.snapshot->>'issueDate' OR p_proof->>'issueDate' IS DISTINCT FROM intent->>'issueDate' OR intent->>'invoiceDate' IS DISTINCT FROM intent->>'issueDate' OR p_proof->>'invoiceDate' IS DISTINCT FROM intent->>'invoiceDate') THEN RAISE EXCEPTION 'P0925F_ISSUE_DATE_PROOF_HOLD';END IF;
 IF l.plan->>'environment' IS DISTINCT FROM 'production' OR coalesce(l.plan->>'schemaVersion','') NOT IN ('1','2','3')
 OR intent->>'branchId' IS DISTINCT FROM '1' OR jsonb_typeof(intent->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(intent->'lines') NOT BETWEEN 1 AND 100
 OR jsonb_typeof(l.plan->'paymentEvents') IS DISTINCT FROM 'array' OR jsonb_array_length(l.plan->'paymentEvents')<>1
 OR ((l.plan->>'schemaVersion') IN ('1','2') AND intent->>'headerDiscount' IS NOT NULL)
 OR (l.plan->>'schemaVersion'='3' AND (p_proof->'fixedDiscountVerified' IS DISTINCT FROM 'true'::jsonb OR intent->>'discountKind' IS DISTINCT FROM 'fixed_gross_amount' OR (intent->>'headerDiscount')::numeric IS DISTINCT FROM (q.snapshot->>'requestDiscount')::numeric)) OR NOT coalesce(pay->>'method'='manual_payment_20' OR (l.plan->>'schemaVersion'='2' AND pay->>'method'='bank' AND q.snapshot->'receipts'->0->>'paymentMethod'='تحويل بنكي' AND (intent->>'roundingContract'='EXPANDED_PAID_EXACT_4DP' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(intent->'lines') j WHERE j->'stock' IS DISTINCT FROM 'false'::jsonb OR j->>'expectedType' IS DISTINCT FROM '2'))),false) OR pay->>'treasuryId' IS DISTINCT FROM '2'
 OR (pay->>'amount')::numeric IS DISTINCT FROM (intent->>'gross')::numeric OR (intent->>'net')::numeric IS DISTINCT FROM (q.snapshot->>'net')::numeric
 OR (intent->>'gross')::numeric IS DISTINCT FROM (q.snapshot->>'gross')::numeric OR (intent->>'executionDate')::date IS DISTINCT FROM (q.snapshot->>'executionDate')::date
 OR petatoe_p0913.build_paid_service_plan(q.id) IS DISTINCT FROM l.plan
 THEN RAISE EXCEPTION 'P0913_FINALIZE_CONTRACT_HOLD'; END IF;
 ready:=petatoe_p0913.read_issue(q.id);
 IF (ready @> '{"status":"READ_ONLY","snapshotIntegrity":true,"membershipExact":true,"financialTotalsMatch":true,"receiptEvidenceMatch":true,"localInvoiceCount":0}') IS NOT TRUE
 OR (petatoe_p0913.correction_active_invoice(q.request_id) OR EXISTS(SELECT 1 FROM public.sales_invoices WHERE invoice_number=p_invoice_number))
 OR EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND nullif(btrim(invoice_number),'') IS NOT NULL)
 OR (SELECT count(*) FROM public.installation_request_collection WHERE installation_request_id=q.request_id)<>1
 THEN RAISE EXCEPTION 'P0913_FINALIZE_LOCAL_HOLD'; END IF;
 SELECT v.id INTO STRICT canon FROM public.installation_execution_visits v WHERE v.id=ANY(q.visit_ids) ORDER BY v.visit_no,v.id::text LIMIT 1;
 SELECT customer_id INTO STRICT customer FROM public.installation_requests WHERE id=q.request_id;
 IF customer IS DISTINCT FROM (q.snapshot->>'customerId')::uuid THEN RAISE EXCEPTION 'P0913_CUSTOMER_SCOPE'; END IF;
 INSERT INTO petatoe_p0913.local_finalize_permit VALUES(pg_current_xact_id(),q.id,l.id,q.request_id,canon,p_actor,customer,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,(intent->>'net')::numeric,p_remote_invoice);
 old_sub:=current_setting('request.jwt.claim.sub',true);old_claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claim.sub',p_actor::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'role','authenticated')::text,true);
 created:=public.create_sales_invoice_from_installation_visit_safe_v1(q.request_id,q.anchor_visit_id,p_invoice_number,coalesce(intent->>'invoiceDate',intent->>'executionDate')::date,false,'daftra-finalize:'||l.id::text);
 PERFORM set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
 PERFORM set_config('request.jwt.claims',coalesce(old_claims,''),true);
 local_id:=(created->>'id')::uuid;
 SELECT * INTO STRICT a FROM public.sales_invoices WHERE id=local_id AND installation_request_id=q.request_id AND installation_execution_visit_id=canon AND invoice_number=p_invoice_number AND invoice_amount=(intent->>'net')::numeric AND invoice_date=coalesce(intent->>'invoiceDate',intent->>'executionDate')::date AND status='صادرة' AND NOT is_without_invoice;
 IF NOT EXISTS(SELECT 1 FROM public.installation_request_collection WHERE installation_request_id=q.request_id AND invoice_number=p_invoice_number) THEN RAISE EXCEPTION 'P0913_FINALIZE_COLLECTION_HOLD'; END IF;
 INSERT INTO petatoe_p12.finalization_evidence(issue,operation,local_invoice,remote_invoice,remote_payment,invoice_journal,payment_journal,electronic_status,approved_actor,executed_by)
 VALUES(q.id,l.id,local_id,p_remote_invoice,p_remote_payment,p_invoice_journal,p_payment_journal,'Valid',p_actor,'p0913_owner_verified_paid_service');
 IF p_proof->'inventoryDispatchPending'='true'::jsonb THEN
  INSERT INTO petatoe_p0913.inventory_dispatch_pending(issue,operation,remote_invoice,store_id,observed_delivery_status)
  VALUES(q.id,l.id,p_remote_invoice,(intent->>'storeId')::bigint,p_proof->>'remoteDeliveryStatus');
 ELSIF p_proof->'stockNotRequired'='false'::jsonb THEN
  PERFORM petatoe_p0913.record_inventory_finalization(q.id,l.id,l.plan,p_proof);
 END IF;
 PERFORM public.daftra_p0906_ledger_advance_locked(l.id,l.revision,l.fingerprint,p_actor,'complete');
 UPDATE public.daftra_invoice_issue_requests SET status='complete' WHERE id=q.id AND status='awaiting_issue';
 IF NOT FOUND THEN RAISE EXCEPTION 'P0913_FINALIZE_QUEUE_HOLD'; END IF;
 DELETE FROM petatoe_p0913.local_finalize_permit WHERE tx=pg_current_xact_id();
 RETURN jsonb_build_object('state','complete','localInvoiceId',local_id,'remoteId',p_remote_invoice,'replay',false,'dispatchAllowed',false);
END $function$
;

CREATE OR REPLACE FUNCTION public.p090607b_protect_queued_request()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE old_row jsonb; new_row jsonb; row_data jsonb; rids uuid[]:=ARRAY[]::uuid[]; rid uuid; selected_mode text; row_visit uuid; row_service uuid; row_report uuid;
BEGIN
 IF TG_TABLE_SCHEMA<>'public' OR TG_TABLE_NAME NOT IN ('installation_requests','installation_request_services','installation_request_collection','installation_execution_visits','installation_execution_visit_services','installation_completion_reports','sales_invoices') THEN RAISE EXCEPTION 'P090607B_GUARD_WRONG_TABLE'; END IF;
 IF TG_OP<>'INSERT' THEN old_row:=to_jsonb(OLD); END IF;
 IF TG_OP<>'DELETE' THEN new_row:=to_jsonb(NEW); END IF;
 FOREACH row_data IN ARRAY ARRAY[old_row,new_row] LOOP
  IF row_data IS NULL THEN CONTINUE; END IF;
  IF TG_TABLE_NAME='installation_requests' THEN rids:=array_append(rids,(row_data->>'id')::uuid);
  ELSIF TG_TABLE_NAME='installation_execution_visit_services' THEN
   row_visit:=(row_data->>'visit_id')::uuid; row_service:=(row_data->>'request_service_id')::uuid;
   SELECT v.installation_request_id INTO rid FROM public.installation_execution_visits v WHERE v.id=row_visit; rids:=array_append(rids,rid);
   SELECT v.installation_request_id INTO rid FROM public.installation_request_services v WHERE v.id=row_service; rids:=array_append(rids,rid);
  ELSE
   rids:=array_append(rids,(row_data->>'installation_request_id')::uuid);
   IF TG_TABLE_NAME='sales_invoices' THEN
    row_visit:=(row_data->>'installation_execution_visit_id')::uuid; row_report:=(row_data->>'completion_report_id')::uuid;
    SELECT v.installation_request_id INTO rid FROM public.installation_execution_visits v WHERE v.id=row_visit; rids:=array_append(rids,rid);
    SELECT v.installation_request_id INTO rid FROM public.installation_completion_reports v WHERE v.id=row_report; rids:=array_append(rids,rid);
   END IF;
  END IF;
 END LOOP;
 SELECT coalesce(array_agg(DISTINCT x ORDER BY x),ARRAY[]::uuid[]) INTO rids FROM unnest(rids) x WHERE x IS NOT NULL;
 IF cardinality(rids)>0 THEN
  SELECT requested_mode INTO STRICT selected_mode FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
  -- Share-lock the stable control row even on ordinary manual writes. Older snapshots fail closed on arm/disarm.
  PERFORM 1 FROM public.p090607c_internal_pilot WHERE singleton FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'P090607C_CONTROL_MISSING' USING ERRCODE='55000'; END IF;
  -- Only the owner-only finalizer can insert a transaction-bound permit.
  -- All other tables, operations and requests keep the original guard.
  IF cardinality(rids)=1 AND EXISTS(
    SELECT 1 FROM petatoe_p0913.local_finalize_permit f
    JOIN public.daftra_invoice_issue_requests q ON q.id=f.issue
    JOIN public.daftra_p0906_operation_ledger l ON l.id=f.operation
    WHERE f.tx=pg_current_xact_id() AND f.request_id=rids[1] AND q.request_id=f.request_id
      AND q.status='awaiting_issue' AND l.state='remote_verified'
      AND l.plan->>'issueRequestId'=q.id::text AND l.remote_id=f.remote_invoice
      AND f.actor=auth.uid()
      AND ((TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT'
        AND new_row->>'installation_request_id'=f.request_id::text
        AND new_row->>'installation_execution_visit_id'=f.canonical_visit::text
        AND new_row->>'invoice_number'=f.invoice_number
        AND (new_row->>'invoice_amount')::numeric=f.net
        AND (new_row->>'invoice_date')::date=f.invoice_date
        AND new_row->>'customer_id'=f.customer_id::text
        AND new_row->>'source_type'='installation' AND new_row->>'status'='صادرة'
        AND new_row->>'is_without_invoice'='false')
      OR (TG_TABLE_NAME='installation_request_collection' AND TG_OP='UPDATE'
        AND old_row->>'installation_request_id'=f.request_id::text
        AND nullif(btrim(old_row->>'invoice_number'),'') IS NULL
        AND new_row->>'invoice_number'=f.invoice_number
        AND (old_row-ARRAY['invoice_number','updated_at'])=(new_row-ARRAY['invoice_number','updated_at'])))
  ) THEN
    RETURN NEW;
  END IF;
  -- A reversed invoice is immutable, except the exact transaction-bound cancellation.
  IF TG_TABLE_NAME='sales_invoices' AND TG_OP<>'INSERT' AND EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_invoice=(old_row->>'id')::uuid) THEN
   IF TG_OP='UPDATE' AND old_row->>'status'='صادرة' AND new_row->>'status'='ملغاة' AND (old_row-ARRAY['status','updated_at'])=(new_row-ARRAY['status','updated_at']) AND EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c JOIN petatoe_p0913.correction_tx_permit p ON p.cycle_id=c.id WHERE c.original_invoice=(old_row->>'id')::uuid AND c.state='financial_verified' AND p.tx=pg_current_xact_id() AND p.actor=auth.uid() AND p.action='release') THEN RETURN NEW;END IF;
   RAISE EXCEPTION 'P0929C_ORIGINAL_INVOICE_IMMUTABLE';
  END IF;
  IF cardinality(rids)=1 AND TG_OP='UPDATE' AND TG_TABLE_NAME IN ('installation_requests','installation_execution_visits','installation_execution_visit_services','installation_request_collection') AND EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c JOIN petatoe_p0913.correction_tx_permit p ON p.cycle_id=c.id WHERE c.request_id=rids[1] AND c.state='financial_verified' AND p.tx=pg_current_xact_id() AND p.actor=auth.uid() AND p.action='release') THEN RETURN NEW;END IF;
  -- No direct/manual replacement invoice or standalone confirmation while a correction is open.
  IF EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.request_id=ANY(rids) AND c.state='released' AND c.replacement_issue IS NULL) THEN
   IF TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT' THEN RAISE EXCEPTION 'P0929C_REPLACEMENT_ONLY';END IF;
   IF TG_TABLE_NAME='installation_execution_visits' AND TG_OP='UPDATE' AND new_row->>'status'='مؤكدة' AND old_row->>'status' IS DISTINCT FROM 'مؤكدة' AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c JOIN petatoe_p0913.correction_tx_permit p ON p.cycle_id=c.id WHERE c.request_id=ANY(rids) AND c.state='released' AND c.replacement_issue IS NULL AND p.tx=pg_current_xact_id() AND p.actor=auth.uid() AND p.action='handoff') THEN RAISE EXCEPTION 'P0929C_REPLACEMENT_HANDOFF_ONLY';END IF;
  END IF;
  -- No direct creation of an issued Daftra-linked installation invoice in live mode.
  -- The eventual verified local completion path requires its own reviewed atomic release;
  -- no arbitrary session flag or client-supplied exception is allowed here.
  IF selected_mode='live' AND TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT' AND (new_row->>'is_without_invoice') IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'P090607B_LIVE_DIRECT_INVOICE_LOCKED' USING ERRCODE='55000'; END IF;
  -- Re-read after acquiring the same request lock used by the atomic handoff.
  FOREACH rid IN ARRAY rids LOOP
   IF selected_mode='live' OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c WHERE c.request_id=rid AND c.expires_at>clock_timestamp()) OR EXISTS(SELECT 1 FROM public.p090607c_internal_pilot p WHERE p.singleton AND p.request_id=rid) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=rid AND q.status IN ('awaiting_issue','complete')) THEN
    IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'P090607B_ISOLATION_HOLD' USING ERRCODE='55000'; END IF;
    IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||rid::text,0)) THEN RAISE EXCEPTION 'P090607B_REQUEST_BUSY' USING ERRCODE='55P03'; END IF;
    IF TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT' AND (new_row->>'is_without_invoice') IS DISTINCT FROM 'true' AND EXISTS(SELECT 1 FROM public.p090607c_internal_pilot p WHERE p.singleton AND p.request_id=rid AND p.enabled AND p.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P090607C_PILOT_MANUAL_INVOICE_LOCKED' USING ERRCODE='55000'; END IF;
    IF TG_TABLE_NAME='sales_invoices' AND TG_OP='INSERT' AND (new_row->>'is_without_invoice') IS DISTINCT FROM 'true' AND EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope c JOIN public.daftra_integration_settings s ON s.singleton AND s.requested_mode='manual' AND s.revision=c.settings_revision WHERE c.request_id=rid AND c.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'P0915_CONTROLLED_MANUAL_INVOICE_LOCKED' USING ERRCODE='55000'; END IF;
    IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=rid AND q.status IN ('awaiting_issue','complete') AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released')) THEN RAISE EXCEPTION 'P090607B_ISSUE_REQUEST_LOCKED' USING ERRCODE='55000'; END IF;
   END IF;
  END LOOP;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $function$
;

CREATE OR REPLACE FUNCTION public.daftra_p0913_execution_port(p_actor uuid, p_issue uuid, p_action text, p_revision bigint, p_operation uuid DEFAULT NULL::uuid, p_fingerprint text DEFAULT NULL::text, p_ticket uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; s public.daftra_integration_settings%ROWTYPE; e jsonb; a boolean;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 SELECT enabled INTO STRICT a FROM petatoe_p0913.activation WHERE singleton FOR SHARE;
 IF p_revision IS DISTINCT FROM s.revision THEN RAISE EXCEPTION 'P0913_SETTINGS_CONFLICT'; END IF;
 SELECT * INTO STRICT q FROM public.daftra_invoice_issue_requests WHERE id=p_issue;
 IF q.actor_id IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'P0913_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action='status' THEN RETURN jsonb_build_object('mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision),'ledger',CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END); END IF;
 IF p_action='audit' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_AUDIT_INPUT'; END IF;
  e:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF e->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR e#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text OR e#>>'{plan,snapshotSha256}' IS DISTINCT FROM q.snapshot_sha256 OR e->>'ledgerState' NOT IN ('remote_verified','complete') OR e->>'remoteId' IS NULL THEN
   RETURN jsonb_build_object('reason','REMOTE_ID_NOT_VERIFIED','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'dispatchAllowed',false);
  END IF;
  RETURN jsonb_build_object('reason','AUDIT_SCOPE_READY','mode',s.requested_mode,'revision',s.revision,'enabled',a,'queueState',q.status,'snapshot',e,'dispatchAllowed',false,
   'finalization',(SELECT jsonb_build_object('remoteInvoice',f.remote_invoice,'remotePayment',f.remote_payment,'invoiceJournal',f.invoice_journal,'paymentJournal',f.payment_journal,'electronicStatus',f.electronic_status)||CASE WHEN f.executed_by='p0928_collection_v4' THEN jsonb_build_object('collection',(SELECT jsonb_build_object('gross',c.gross,'collected',c.collected,'outstanding',c.outstanding,'paymentCount',c.payment_count,'payments',(SELECT coalesce(jsonb_agg(p.proof ORDER BY p.event_id),'[]'::jsonb) FROM petatoe_p0913.collection_payment_evidence p WHERE p.issue=f.issue)) FROM petatoe_p0913.collection_finalization c WHERE c.issue=f.issue)) ELSE '{}'::jsonb END
    FROM petatoe_p12.finalization_evidence f WHERE f.issue=q.id AND f.operation=(e->>'operationId')::uuid AND f.remote_invoice=(e->>'remoteId')::bigint AND f.approved_actor=p_actor));
 END IF;
 IF p_action='preview' THEN
  IF p_operation IS NOT NULL OR p_fingerprint IS NOT NULL OR p_ticket IS NOT NULL THEN RAISE EXCEPTION 'P0913_PREVIEW_INPUT'; END IF;
  RETURN petatoe_p0913.preview_paid_service(q.id,p_actor,p_revision)||jsonb_build_object('controlledLive',petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision));
 END IF;
 IF NOT ((s.requested_mode='live' AND a) OR petatoe_p0913.controlled_issue_allowed(p_actor,p_issue,p_revision)) THEN RAISE EXCEPTION 'P0913_DISPATCH_DISABLED'; END IF;
 IF p_action='reserve' THEN RETURN petatoe_p0913.reserve_issue(p_issue,p_actor,p_revision);
 ELSIF p_action='claim' THEN RETURN petatoe_p0913.claim_reserved(p_issue,p_actor,p_operation,p_fingerprint,p_revision);
 ELSIF p_action='consume' THEN RETURN petatoe_p0913.consume_ticket(p_issue,p_operation,p_actor,p_ticket,p_fingerprint,p_revision);
 END IF;
 RAISE EXCEPTION 'P0913_ACTION';
END $function$
;

CREATE OR REPLACE FUNCTION public.daftra_p0914_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; item jsonb; q public.daftra_invoice_issue_requests%ROWTYPE; rows_out jsonb:='[]'; completed jsonb:='[]'; l jsonb; n text;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_DENIED' USING ERRCODE='42501'; END IF;
 b:=public.daftra_p09_workspace_r2();
 IF b->>'code' IS DISTINCT FROM 'P090607_INVOICE_WORKSPACE' OR b->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'P0914_WORKSPACE_HOLD'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(b->'queue') LOOP
  -- Only the original actor may invoke general execution review.
  SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='awaiting_issue' AND request_id::text=item->>'requestId' AND anchor_visit_id::text=item->>'visitId' AND snapshot_sha256=encode(sha256(convert_to(snapshot::text,'UTF8')),'hex');
  IF FOUND THEN item:=item||jsonb_build_object('issueId',q.id,'controlledLive',petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,(b->>'revision')::bigint)); END IF;
  rows_out:=rows_out||jsonb_build_array(item);
 END LOOP;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='complete' ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND (i.status='صادرة' OR (i.status='ملغاة' AND l->>'historical'='true')) AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState',CASE WHEN l->>'historical'='true' THEN 'reversed' ELSE 'complete' END,'verifiedNumber',n,'refundId',l->>'refund'));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $function$
;

CREATE OR REPLACE FUNCTION public.daftra_p09_review_issue_handoff(p_request uuid, p_visit uuid, p_expected_visit_ids uuid[], p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid:=auth.uid(); s public.daftra_integration_settings%ROWTYPE; v public.installation_execution_visits%ROWTYPE;
 ids uuid[]; expected uuid[]; day date; blockers text[]:=ARRAY[]::text[]; line_count integer:=0; qty numeric; line_id uuid; item jsonb; line_ids uuid[]:=ARRAY[]::uuid[]; expected_line_ids uuid[]; submitted_line_ids uuid[]; max_qty numeric; positive_count integer:=0; state_digest text;
BEGIN
 IF uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=uid AND p.is_active AND p.role='super_admin') OR NOT coalesce(public.has_screen_permission('installationCompletion','edit'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','view'),false) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','add'),false) THEN RAISE EXCEPTION 'P090607B_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 IF p_request IS NULL OR p_visit IS NULL OR coalesce(cardinality(p_expected_visit_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_expected_visit_ids,NULL::uuid) IS NOT NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'P090607B_INVALID_INPUT' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'P090607B_INVALID_LINES' USING ERRCODE='22023'; END IF;
 SELECT * INTO v FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request;
 IF NOT FOUND THEN RAISE EXCEPTION 'P090607B_SCOPE_NOT_FOUND' USING ERRCODE='22023'; END IF;
 SELECT array_agg(x ORDER BY x) INTO ids FROM unnest(public.get_installation_execution_group_visit_ids(p_request,p_visit)) x;
 SELECT array_agg(x ORDER BY x) INTO expected FROM (SELECT DISTINCT unnest(p_expected_visit_ids) x) q;
 IF cardinality(expected)<>cardinality(p_expected_visit_ids) OR ids IS DISTINCT FROM expected OR coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100 OR NOT coalesce(p_visit=ANY(ids),false) THEN blockers:=array_append(blockers,'GROUP_CHANGED'); END IF;
 day:=(v.completed_at AT TIME ZONE 'Asia/Riyadh')::date;
 IF day IS NULL OR v.installation_team_id IS NULL OR EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) AND (x.status IS DISTINCT FROM 'بانتظار التأكيد' OR x.installation_team_id IS DISTINCT FROM v.installation_team_id OR (x.completed_at AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM day)) THEN blockers:=array_append(blockers,'GROUP_NOT_PENDING'); END IF;
 IF EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests q WHERE q.request_id=p_request AND q.status='awaiting_issue') OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_request_visits q WHERE q.visit_id=ANY(ids)) THEN blockers:=array_append(blockers,'EXISTING_QUEUE'); END IF;
 IF EXISTS(SELECT 1 FROM public.sales_invoices q WHERE q.installation_request_id=p_request AND (q.installation_execution_visit_id IS NULL OR q.installation_execution_visit_id=ANY(ids)) AND q.status IS DISTINCT FROM 'ملغاة') THEN blockers:=array_append(blockers,'EXISTING_INVOICE'); END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR jsonb_typeof(item->'executedQuantity') IS DISTINCT FROM 'number' OR jsonb_typeof(item->'scheduledQuantity') IS DISTINCT FROM 'number' OR coalesce(item->>'requestServiceId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'P090607B_INVALID_LINE' USING ERRCODE='22023'; END IF;
  line_id:=(item->>'requestServiceId')::uuid; qty:=(item->>'executedQuantity')::numeric;
  IF line_id=ANY(line_ids) THEN RAISE EXCEPTION 'P090607B_DUPLICATE_LINE' USING ERRCODE='22023'; END IF;
  line_ids:=array_append(line_ids,line_id); line_count:=line_count+1;
  IF qty<0 OR qty<>trunc(qty) OR (item->>'scheduledQuantity')::numeric<0 OR (item->>'scheduledQuantity')::numeric<>trunc((item->>'scheduledQuantity')::numeric) THEN RAISE EXCEPTION 'P090607B_INVALID_QUANTITY' USING ERRCODE='22023'; END IF;
  SELECT z.remaining_quantity INTO max_qty FROM public.get_installation_execution_visit_quantity_summary(p_request,p_visit) z WHERE z.request_service_id=line_id;
  IF NOT FOUND OR qty>max_qty OR max_qty IS NULL THEN blockers:=array_append(blockers,'QUANTITY_OR_SERVICE_CHANGED'); END IF;
  IF qty>0 THEN
   positive_count:=positive_count+1;
   IF NOT EXISTS(SELECT 1 FROM public.installation_execution_visit_services x JOIN public.installation_request_services rs ON rs.id=x.request_service_id WHERE x.visit_id=ANY(ids) AND x.request_service_id=line_id AND rs.installation_request_id=p_request) THEN blockers:=array_append(blockers,'SERVICE_NOT_IN_GROUP'); END IF;
  END IF;
 END LOOP;
 SELECT array_agg(DISTINCT z.request_service_id ORDER BY z.request_service_id) INTO expected_line_ids FROM public.get_installation_execution_visit_quantity_summary(p_request,p_visit) z;
 SELECT array_agg(x ORDER BY x) INTO submitted_line_ids FROM unnest(line_ids) x;
 IF expected_line_ids IS DISTINCT FROM submitted_line_ids THEN blockers:=array_append(blockers,'SERVICE_SET_CHANGED'); END IF;
 IF positive_count=0 THEN blockers:=array_append(blockers,'NO_EXECUTED_QUANTITY'); END IF;
 -- Initial protected handoff scope: finish the request, not an outstanding later visit.
 -- The request-level fence would otherwise suspend subsequent scheduling/collection.
 IF EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.installation_request_id=p_request AND NOT(x.id=ANY(coalesce(ids,ARRAY[]::uuid[]))) AND x.status NOT IN ('مؤكدة','ملغاة')) THEN blockers:=array_append(blockers,'OTHER_ACTIVE_VISITS_PILOT_HOLD'); END IF;
 IF EXISTS(SELECT 1 FROM public.installation_request_services rs WHERE rs.installation_request_id=p_request AND rs.quantity IS DISTINCT FROM (coalesce((SELECT sum(vs.executed_quantity) FROM public.installation_execution_visit_services vs JOIN public.installation_execution_visits ev ON ev.id=vs.visit_id WHERE ev.installation_request_id=p_request AND ev.status='مؤكدة' AND NOT(ev.id=ANY(coalesce(ids,ARRAY[]::uuid[]))) AND vs.request_service_id=rs.id),0)+coalesce((SELECT (x->>'executedQuantity')::numeric FROM jsonb_array_elements(p_lines) x WHERE (x->>'requestServiceId')::uuid=rs.id),0))) THEN blockers:=array_append(blockers,'REMAINING_QUANTITY_PILOT_HOLD'); END IF;
 IF NOT EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(ids) AND x.collection_at IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM public.installation_requests x WHERE x.id=p_request AND x.collection_at IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM public.installation_request_collection x WHERE x.installation_request_id=p_request AND x.collected_at IS NOT NULL) THEN blockers:=array_append(blockers,'COLLECTION_STAGE_NOT_RECORDED'); END IF;
 IF EXISTS(SELECT 1 FROM public.installation_request_collection x WHERE x.installation_request_id=p_request AND nullif(btrim(x.invoice_number),'') IS NOT NULL) THEN blockers:=array_append(blockers,'MANUAL_INVOICE_REFERENCE_PRESENT'); END IF;
 -- Bind the preview to current source rows and submitted quantities; never expose the raw source JSON.
 SELECT encode(sha256(convert_to(jsonb_build_object('revision',s.revision,'request',(SELECT to_jsonb(r) FROM public.installation_requests r WHERE r.id=p_request),'visits',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.installation_execution_visits x WHERE x.installation_request_id=p_request),'visitServices',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.installation_execution_visit_services x JOIN public.installation_execution_visits ev ON ev.id=x.visit_id WHERE ev.installation_request_id=p_request),'services',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM public.installation_request_services x WHERE x.installation_request_id=p_request),'collection',(SELECT jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text) FROM public.installation_request_collection x WHERE x.installation_request_id=p_request),'receipts',(SELECT jsonb_agg(to_jsonb(x) ORDER BY x.event_id) FROM public.installation_collection_receipt_evidence x WHERE x.request_id=p_request),'lines',(SELECT jsonb_agg(x ORDER BY x->>'requestServiceId') FROM jsonb_array_elements(p_lines) x))::text,'UTF8')),'hex') INTO state_digest;
 IF petatoe_p0913.correction_open_cycle(p_request) IS NOT NULL THEN state_digest:=encode(sha256(convert_to(state_digest||':cycle:'||petatoe_p0913.correction_open_cycle(p_request)::text,'UTF8')),'hex');END IF;
 SELECT coalesce(array_agg(DISTINCT x ORDER BY x),ARRAY[]::text[]) INTO blockers FROM unnest(blockers) x;
 RETURN jsonb_build_object('code','P090607B_HANDOFF_REVIEW','mode',s.requested_mode,'revision',s.revision,'requestId',p_request,'visitId',p_visit,'groupVisitIds',coalesce(ids,ARRAY[]::uuid[]),'executionDate',day,'lineCount',line_count,'positiveLineCount',positive_count,'scopeReady',cardinality(blockers)=0,'scopeSha256',state_digest,'blockers',blockers,'pilotEligible',cardinality(blockers)=0 AND s.requested_mode='manual' AND s.revision=4 AND EXISTS(SELECT 1 FROM public.p090607c_internal_pilot p WHERE p.singleton AND p.actor_id=uid AND p.request_id=p_request AND p.visit_id=p_visit AND p.enabled AND p.expires_at>clock_timestamp()),'handoffAllowed',false,'financialApproved',false,'dispatchAllowed',false,'writeAttempts',0);
END $function$
;

CREATE OR REPLACE FUNCTION public.daftra_p0920_appointment_read_port(p_actor uuid, p_request_number text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r public.installation_requests%ROWTYPE; v public.installation_execution_visits%ROWTYPE;
 request_data jsonb; visit_data jsonb; lines jsonb; visit_lines jsonb; customer_data jsonb; links jsonb; receipt jsonb;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN
  RAISE EXCEPTION 'P0920_READ_DENIED' USING ERRCODE='42501';
 END IF;
 IF p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' THEN RAISE EXCEPTION 'P0920_READ_INPUT' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM public.installation_requests WHERE request_number=p_request_number)<>1 THEN RETURN NULL; END IF;
 SELECT * INTO STRICT r FROM public.installation_requests WHERE request_number=p_request_number;
 IF r.customer_id IS NULL OR (SELECT count(*) FROM public.installation_execution_visits WHERE installation_request_id=r.id)<>1
 OR petatoe_p0913.correction_active_finance(r.id) THEN RETURN NULL; END IF;
 SELECT * INTO STRICT v FROM public.installation_execution_visits WHERE installation_request_id=r.id;
 IF v.status IS DISTINCT FROM 'بانتظار التأكيد' OR v.confirmed_at IS NOT NULL OR v.completed_at IS NULL THEN RETURN NULL; END IF;
 request_data:=jsonb_build_object('id',r.id,'request_number',r.request_number,'customer_id',r.customer_id,'discount_type',r.discount_type,'discount_value',r.discount_value,'discount_amount',r.discount_amount,'total_services_amount',r.total_services_amount,'tax_rate',r.tax_rate,'tax_amount',r.tax_amount,'final_amount',r.final_amount);
 visit_data:=jsonb_build_object('id',v.id,'status',v.status,'completed_at',v.completed_at,'confirmed_at',v.confirmed_at);
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'quantity',x.quantity,'unit_price',x.unit_price,'line_total',x.line_total) ORDER BY x.id),'[]'::jsonb) INTO lines
 FROM (SELECT id,quantity,unit_price,line_total FROM public.installation_request_services WHERE installation_request_id=r.id ORDER BY id LIMIT 21) x;
 IF jsonb_array_length(lines) NOT BETWEEN 1 AND 20 THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('request_service_id',x.request_service_id,'scheduled_quantity',x.scheduled_quantity,'executed_quantity',x.executed_quantity) ORDER BY x.request_service_id,x.id),'[]'::jsonb) INTO visit_lines
 FROM (SELECT id,request_service_id,scheduled_quantity,executed_quantity FROM public.installation_execution_visit_services WHERE visit_id=v.id ORDER BY request_service_id,id LIMIT 21) x;
 IF jsonb_array_length(visit_lines)<>jsonb_array_length(lines) OR EXISTS(
  SELECT 1 FROM public.installation_execution_visit_services vs LEFT JOIN public.installation_request_services rs ON rs.id=vs.request_service_id AND rs.installation_request_id=r.id WHERE vs.visit_id=v.id AND rs.id IS NULL
 ) OR EXISTS(SELECT 1 FROM public.installation_execution_visit_services WHERE visit_id=v.id GROUP BY request_service_id HAVING count(*)<>1) THEN RETURN NULL; END IF;
 SELECT jsonb_build_object('customer_name',c.customer_name,'phone',c.phone,'normalized_phone',c.normalized_phone,'secondary_phone',c.secondary_phone) INTO customer_data FROM public.customers c WHERE c.id=r.customer_id;
 IF customer_data IS NULL THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(l.daftra_id::text ORDER BY l.daftra_id),'[]'::jsonb) INTO links FROM public.daftra_customer_links l WHERE l.crm_id=r.customer_id AND l.branch_id=1;
 IF jsonb_array_length(links)>1 THEN RETURN NULL; END IF;
 SELECT jsonb_build_object('event_id',e.event_id,'new_amount',e.new_amount,'new_method',e.new_method,'new_collected_at',e.new_collected_at) INTO receipt
 FROM public.installation_collection_events e WHERE e.request_id=r.id ORDER BY e.event_id DESC LIMIT 1;
 RETURN jsonb_build_object('scopeReady',true,'requestNumber',r.request_number,'request',request_data,'visit',visit_data,'lines',lines,'visitLines',visit_lines,'customer',customer_data,'linkedId',links->>0,'collection',receipt);
END $function$
;

CREATE OR REPLACE FUNCTION public.daftra_p0925_customer_create_step(p_actor uuid, p_request_number text, p_request uuid, p_visit uuid, p_crm uuid, p_coverage_sha256 text, p_count integer, p_action text, p_remote jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; e petatoe_p0913.customer_match_reference%ROWTYPE; a petatoe_p0913.customer_operation_approval%ROWTYPE; o petatoe_p0913.customer_operation_ledger%ROWTYPE; ident jsonb; scope jsonb; fp text; z jsonb; rid bigint; prior bigint;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin' FOR SHARE) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_DENIED' USING ERRCODE='42501'; END IF;
 IF p_request IS NULL OR p_visit IS NULL OR p_crm IS NULL OR p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' OR coalesce(p_coverage_sha256,'') !~ '^[0-9a-f]{64}$' OR p_count IS NULL OR p_count NOT BETWEEN 1 AND 2000 OR p_action IS NULL OR p_action NOT IN ('claim','finish','recover') OR (p_action='claim' AND p_remote IS NOT NULL) OR (p_action<>'claim' AND (jsonb_typeof(p_remote) IS DISTINCT FROM 'object' OR octet_length(p_remote::text)>5000 OR coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$')) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_INPUT' USING ERRCODE='22023'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.requested_mode<>'manual' OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_MODE_HOLD'; END IF;
 SELECT * INTO STRICT e FROM petatoe_p0913.customer_match_reference WHERE singleton FOR SHARE;
 IF e.settings_revision<>s.revision OR e.coverage_sha256 IS DISTINCT FROM p_coverage_sha256 OR e.customer_count IS DISTINCT FROM p_count OR e.observed_at>clock_timestamp() OR e.expires_at<=clock_timestamp() OR (p_action='claim' AND e.expires_at<=clock_timestamp()+interval '2 minutes') THEN RAISE EXCEPTION 'CUSTOMER_REFERENCE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||p_crm::text,0)) THEN RAISE EXCEPTION 'CUSTOMER_BUSY'; END IF;
 PERFORM 1 FROM public.installation_requests WHERE id=p_request AND request_number=p_request_number AND customer_id=p_crm FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_REQUEST_HOLD'; END IF;
 PERFORM 1 FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request AND status='بانتظار التأكيد' AND confirmed_at IS NULL AND completed_at IS NOT NULL AND (completed_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date FOR SHARE;
 IF NOT FOUND OR petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'CUSTOMER_VISIT_HOLD'; END IF;
 -- Unknown CRM classification requires the explicit individual confirmation in the UI.
 -- Do not silently convert a classified business to an individual.
 PERFORM 1 FROM public.customers WHERE id=p_crm AND customer_type IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_TYPE_REVIEW_HOLD'; END IF;
 ident:=petatoe_p0913.customer_operation_identity(p_crm);fp:=encode(sha256(convert_to(ident::text,'UTF8')),'hex');
 LOCK TABLE public.daftra_customer_links IN SHARE ROW EXCLUSIVE MODE;
 SELECT daftra_id INTO prior FROM public.daftra_customer_links WHERE crm_id=p_crm;
 IF prior IS NOT NULL THEN RAISE EXCEPTION 'CUSTOMER_LINK_EXISTS'; END IF;
 scope:=public.daftra_p0920_appointment_read_port(p_actor,p_request_number);
 IF scope->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR scope->'request'->>'id' IS DISTINCT FROM p_request::text OR scope->'visit'->>'id' IS DISTINCT FROM p_visit::text OR scope->'request'->>'customer_id' IS DISTINCT FROM p_crm::text THEN RAISE EXCEPTION 'CUSTOMER_SCOPE_CHANGED'; END IF;
 SELECT * INTO o FROM petatoe_p0913.customer_operation_ledger WHERE crm_id=p_crm FOR UPDATE;
 IF p_action='claim' THEN
  IF NOT petatoe_p0913.controlled_coverage_fresh() OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.linked_audit_baseline t WHERE t.settings_revision=s.revision AND t.branch_id=1 AND t.staff_id=3 AND t.role_id=4 AND t.permissions @> '[1,3]'::jsonb AND t.observed_at<=clock_timestamp() AND t.observed_at>clock_timestamp()-interval '13 minutes') THEN RAISE EXCEPTION 'CUSTOMER_CREATE_PERMISSION_HOLD'; END IF;
  IF o.operation_id IS NOT NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm) THEN RAISE EXCEPTION 'CUSTOMER_CREATE_RECOVERY_ONLY'; END IF;
  INSERT INTO petatoe_p0913.customer_operation_approval(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,coverage_sha256,observed_at,expires_at,action_kind,expected_remote_id) VALUES(p_crm,p_request,p_visit,p_actor,s.revision,fp,e.coverage_sha256,e.observed_at,e.expires_at,'create',NULL) RETURNING * INTO a;
  z:=petatoe_p0913.customer_operation_step(a.approval_id,'reserve',e.coverage_sha256);
  IF z->>'state' IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'CUSTOMER_RESERVE_HOLD'; END IF;
  z:=petatoe_p0913.customer_operation_step(a.approval_id,'claim',e.coverage_sha256);
  IF z->>'state' IS DISTINCT FROM 'create_unknown' OR z->>'replay' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'CUSTOMER_CLAIM_HOLD'; END IF;
  RETURN z||jsonb_build_object('postAllowed',true,'dispatchAllowed',false);
 END IF;
 SELECT * INTO STRICT a FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm AND request_id=p_request AND visit_id=p_visit AND actor_id=p_actor AND action_kind='create' AND settings_revision=s.revision AND identity_sha256=fp FOR UPDATE;
 IF o.state IS DISTINCT FROM 'create_unknown' OR o.action_kind IS DISTINCT FROM 'create' OR o.claimed_at IS NULL OR o.actor_id IS DISTINCT FROM p_actor OR o.request_id IS DISTINCT FROM p_request OR o.visit_id IS DISTINCT FROM p_visit THEN RAISE EXCEPTION 'CUSTOMER_CREATE_RECOVERY_HOLD'; END IF;
 IF p_action='finish' AND (a.coverage_sha256 IS DISTINCT FROM e.coverage_sha256 OR a.observed_at IS DISTINCT FROM e.observed_at OR a.expires_at IS DISTINCT FROM e.expires_at) THEN RAISE EXCEPTION 'CUSTOMER_REFERENCE_CHANGED'; END IF;
 IF p_action='recover' AND e.observed_at<o.claimed_at THEN RAISE EXCEPTION 'CUSTOMER_RECOVERY_REFERENCE_BEFORE_CLAIM'; END IF;
 IF p_remote->>'type' IS DISTINCT FROM '2' OR NOT (p_remote ? 'bn1' AND p_remote ? 'bn2') OR coalesce(p_remote->>'bn1','')<>'' OR coalesce(p_remote->>'bn2','')<>'' THEN RAISE EXCEPTION 'CUSTOMER_TYPE_READBACK_HOLD'; END IF;
 rid:=(p_remote->>'id')::bigint;
 z:=petatoe_p0913.customer_operation_step(a.approval_id,'verify',e.coverage_sha256,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'verified' THEN RAISE EXCEPTION 'CUSTOMER_VERIFY_HOLD'; END IF;
 z:=petatoe_p0913.customer_operation_step(a.approval_id,'link',e.coverage_sha256,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'linked' THEN RAISE EXCEPTION 'CUSTOMER_LINK_HOLD'; END IF;
 RETURN z||jsonb_build_object('postAllowed',false,'dispatchAllowed',false);
END $function$
;

CREATE OR REPLACE FUNCTION public.daftra_p0925_customer_match_commit(p_actor uuid, p_request_number text, p_request uuid, p_visit uuid, p_crm uuid, p_coverage_sha256 text, p_count integer, p_remote jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; e petatoe_p0913.customer_match_reference%ROWTYPE; ident jsonb; scope jsonb; a uuid; rid bigint; prior bigint; z jsonb; fp text;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin' FOR SHARE) THEN RAISE EXCEPTION 'CUSTOMER_MATCH_DENIED' USING ERRCODE='42501'; END IF;
 IF p_request IS NULL OR p_visit IS NULL OR p_crm IS NULL OR p_request_number IS NULL OR p_request_number !~ '^INS-[0-9]{4}-[0-9]{6}$' OR coalesce(p_coverage_sha256,'') !~ '^[0-9a-f]{64}$' OR p_count NOT BETWEEN 1 AND 2000 OR jsonb_typeof(p_remote) IS DISTINCT FROM 'object' OR octet_length(p_remote::text)>5000 OR coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'CUSTOMER_MATCH_INPUT' USING ERRCODE='22023'; END IF;
 rid:=(p_remote->>'id')::bigint;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR SHARE;
 IF s.requested_mode<>'manual' OR NOT petatoe_p0913.controlled_mode_active(s.revision) OR EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) OR EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue') OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope WHERE expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'CUSTOMER_MATCH_MODE_HOLD'; END IF;
 SELECT * INTO STRICT e FROM petatoe_p0913.customer_match_reference WHERE singleton FOR SHARE;
 IF e.settings_revision<>s.revision OR e.coverage_sha256 IS DISTINCT FROM p_coverage_sha256 OR e.customer_count IS DISTINCT FROM p_count OR e.observed_at>clock_timestamp() OR e.expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'CUSTOMER_REFERENCE_HOLD'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||p_crm::text,0)) THEN RAISE EXCEPTION 'CUSTOMER_BUSY'; END IF;
 PERFORM 1 FROM public.installation_requests WHERE id=p_request AND request_number=p_request_number AND customer_id=p_crm FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_REQUEST_HOLD'; END IF;
 PERFORM 1 FROM public.installation_execution_visits WHERE id=p_visit AND installation_request_id=p_request AND status='بانتظار التأكيد' AND confirmed_at IS NULL AND (completed_at AT TIME ZONE 'Asia/Riyadh')::date=(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date FOR SHARE;
 IF NOT FOUND OR petatoe_p0913.correction_active_finance(p_request) THEN RAISE EXCEPTION 'CUSTOMER_VISIT_HOLD'; END IF;
 PERFORM 1 FROM public.customers WHERE id=p_crm FOR SHARE;
 ident:=petatoe_p0913.customer_operation_identity(p_crm);
 -- The canonical remote row must agree with the CRM record independently of the Edge matcher.
 IF p_remote->>'branch_id' IS DISTINCT FROM '1' OR p_remote->>'suspend' IS DISTINCT FROM '0' OR lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g')) IS DISTINCT FROM ident->>'name'
 OR NOT coalesce((ident->>'primary') IN (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)
 OR ((ident->>'secondary') IS NOT NULL AND NOT coalesce((ident->>'secondary') IN (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)) THEN RAISE EXCEPTION 'CUSTOMER_REMOTE_IDENTITY_HOLD'; END IF;
 LOCK TABLE public.daftra_customer_links IN SHARE ROW EXCLUSIVE MODE;
 SELECT daftra_id INTO prior FROM public.daftra_customer_links WHERE crm_id=p_crm;
 IF prior=rid THEN RETURN jsonb_build_object('state','linked','replay',true,'remoteWrites',0,'dispatchAllowed',false); END IF;
 IF prior IS NOT NULL OR EXISTS(SELECT 1 FROM public.daftra_customer_links WHERE daftra_id=rid) OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_approval WHERE crm_id=p_crm) OR EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_ledger WHERE crm_id=p_crm OR remote_id=rid) THEN RAISE EXCEPTION 'CUSTOMER_LINK_CONFLICT'; END IF;
 scope:=public.daftra_p0920_appointment_read_port(p_actor,p_request_number);
 IF scope->'scopeReady' IS DISTINCT FROM 'true'::jsonb OR scope->'request'->>'id' IS DISTINCT FROM p_request::text OR scope->'visit'->>'id' IS DISTINCT FROM p_visit::text OR scope->'request'->>'customer_id' IS DISTINCT FROM p_crm::text THEN RAISE EXCEPTION 'CUSTOMER_SCOPE_CHANGED'; END IF;
 fp:=encode(sha256(convert_to(ident::text,'UTF8')),'hex');
 INSERT INTO petatoe_p0913.customer_operation_approval(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,coverage_sha256,observed_at,expires_at,action_kind,expected_remote_id) VALUES(p_crm,p_request,p_visit,p_actor,s.revision,fp,e.coverage_sha256,e.observed_at,e.expires_at,'match',rid) RETURNING approval_id INTO a;
 z:=petatoe_p0913.customer_operation_step(a,'reserve',e.coverage_sha256);
 z:=petatoe_p0913.customer_operation_step(a,'verify',e.coverage_sha256,rid,p_remote);
 z:=petatoe_p0913.customer_operation_step(a,'link',NULL,rid,p_remote);
 IF z->>'state' IS DISTINCT FROM 'linked' THEN RAISE EXCEPTION 'CUSTOMER_LINK_HOLD'; END IF;
 RETURN z||jsonb_build_object('remoteWrites',0,'dispatchAllowed',false);
END $function$
;
