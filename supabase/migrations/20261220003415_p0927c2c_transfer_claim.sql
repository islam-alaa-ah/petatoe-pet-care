-- P09.27C2C: durable one-shot transfer creation; never confirms a requisition.
CREATE TABLE petatoe_p0913.warehouse_transfer_claims (
 action_id uuid PRIMARY KEY REFERENCES petatoe_p0913.warehouse_actions(id),
 issue uuid NOT NULL REFERENCES petatoe_p0913.inventory_dispatch_pending(issue),
 reference text NOT NULL UNIQUE,
 plan jsonb NOT NULL CHECK(jsonb_typeof(plan)='object'),
 actor uuid NOT NULL,
 claimed_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE petatoe_p0913.warehouse_transfer_claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.warehouse_transfer_claims FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.daftra_p0927_claim_transfer(p_actor uuid,p_issue uuid,p_action uuid,p_plan jsonb)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $claim$
DECLARE w petatoe_p0913.warehouse_actions%ROWTYPE; ref text;
BEGIN
 IF p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'WAREHOUSE_AUTH' USING ERRCODE='42501';END IF;
 -- Match the existing workflow row-lock order. Serialize direct transfer
 -- claims to prevent simultaneous overlapping unverified source allocations.
 PERFORM 1 FROM petatoe_p0913.inventory_dispatch_pending WHERE issue=p_issue FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','P0927_TRANSFER_SCOPE_HOLD','consumed',false);END IF;
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.inventory_dispatch_pending p JOIN petatoe_p12.finalization_evidence f ON f.issue=p.issue AND f.operation=p.operation AND f.remote_invoice=p.remote_invoice AND f.electronic_status='Valid' JOIN public.daftra_invoice_issue_requests q ON q.id=p.issue AND q.status='complete' JOIN public.sales_invoices i ON i.id=f.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice JOIN public.daftra_p0906_operation_ledger l ON l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice AND l.plan->>'issueRequestId'=p.issue::text AND l.plan#>>'{intent,storeId}'=p.store_id::text WHERE p.issue=p_issue) THEN RETURN jsonb_build_object('code','P0927_TRANSFER_SCOPE_HOLD','consumed',false);END IF;
 PERFORM pg_advisory_xact_lock(92702,2);
 SELECT * INTO w FROM petatoe_p0913.warehouse_actions WHERE id=p_action AND issue=p_issue FOR UPDATE;
 IF NOT FOUND OR w.kind<>'transfer' OR w.state<>'approved' OR w.plan IS DISTINCT FROM p_plan OR w.approved_by IS NULL OR w.approved_at IS NULL OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims WHERE action_id=p_action) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c JOIN petatoe_p0913.warehouse_actions a ON a.id=c.action_id WHERE a.state<>'verified' AND c.plan->>'sourceStore'=w.plan->>'sourceStore' AND EXISTS(SELECT 1 FROM jsonb_array_elements(c.plan->'lines') x JOIN jsonb_array_elements(w.plan->'lines') y ON x->>'productId'=y->>'productId')) THEN RETURN jsonb_build_object('code','P0927_TRANSFER_CLAIM_HOLD','consumed',false);END IF;
 ref:='PETATOE-TRANSFER-'||w.id::text;
 INSERT INTO petatoe_p0913.warehouse_transfer_claims(action_id,issue,reference,plan,actor) VALUES(w.id,p_issue,ref,w.plan,p_actor);
 RETURN jsonb_build_object('code','P0927_TRANSFER_CLAIM','consumed',true,'actionId',w.id,'issueId',p_issue,'reference',ref,'plan',w.plan);
END $claim$;
REVOKE ALL ON FUNCTION public.daftra_p0927_claim_transfer(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0927_claim_transfer(uuid,uuid,uuid,jsonb) TO service_role;
CREATE OR REPLACE FUNCTION public.daftra_p0927_warehouse_workflow(p_actor uuid,p_issue uuid,p_action text,p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $p0927_workflow$
DECLARE p petatoe_p0913.inventory_dispatch_pending%ROWTYPE; a petatoe_p0913.warehouse_actions%ROWTYPE; f petatoe_p12.finalization_evidence%ROWTYPE; plan jsonb; stock jsonb; ev jsonb; act uuid; kind text; issue_day date; r bigint; j bigint; movement jsonb; output jsonb;
BEGIN
 IF p_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') OR p_action NOT IN ('read','request','approve','cancel','verify_dispatch','verify_transfer') OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'WAREHOUSE_AUTH_OR_INPUT' USING ERRCODE='42501'; END IF;
 SELECT * INTO p FROM petatoe_p0913.inventory_dispatch_pending WHERE issue=p_issue FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','P0927_WORKFLOW_SCOPE_HOLD'); END IF;
 SELECT e.* INTO STRICT f FROM petatoe_p12.finalization_evidence e JOIN public.daftra_invoice_issue_requests q ON q.id=e.issue AND q.status='complete' JOIN public.sales_invoices i ON i.id=e.local_invoice AND i.installation_request_id=q.request_id AND i.status='صادرة' AND NOT i.is_without_invoice WHERE e.issue=p.issue AND e.operation=p.operation AND e.remote_invoice=p.remote_invoice;
 SELECT l.plan,i.invoice_date INTO STRICT plan,issue_day FROM public.daftra_p0906_operation_ledger l JOIN public.sales_invoices i ON i.id=f.local_invoice WHERE l.id=p.operation AND l.state='complete' AND l.remote_id=p.remote_invoice AND l.plan->>'issueRequestId'=p.issue::text AND l.plan#>>'{intent,storeId}'=p.store_id::text;
 SELECT jsonb_agg(jsonb_build_object('productId',product_id,'quantity',qty) ORDER BY product_id) INTO stock FROM (SELECT x->>'productId' product_id,sum((x->>'quantity')::numeric) qty FROM jsonb_array_elements(plan#>'{intent,lines}') x WHERE x->'stock'='true'::jsonb GROUP BY 1) s;
 IF stock IS NULL THEN RAISE EXCEPTION 'WAREHOUSE_STOCK_SCOPE'; END IF;
 IF p_action='request' THEN
  kind:=p_payload->>'kind';ev:=p_payload->'plan';
  IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND state IN ('requested','approved')) OR kind NOT IN ('dispatch','transfer') OR jsonb_typeof(ev) IS DISTINCT FROM 'object' OR ev->>'destinationStore' IS DISTINCT FROM p.store_id::text OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' THEN RAISE EXCEPTION 'WAREHOUSE_REQUEST_HOLD'; END IF;
  IF kind='transfer' THEN
   IF coalesce(ev->>'sourceStore','') NOT IN ('1','2','3') OR ev->>'sourceStore'=p.store_id::text OR jsonb_typeof(ev->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(ev->'lines') NOT BETWEEN 1 AND 100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ev->'lines') x WHERE jsonb_typeof(x->'quantity') IS DISTINCT FROM 'number' OR coalesce(x->>'quantity','') !~ '^[1-9][0-9]{0,8}$' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(stock) s WHERE s->>'productId'=x->>'productId' AND (s->>'quantity')::numeric >= (x->>'quantity')::numeric)) OR (SELECT count(DISTINCT x->>'productId') FROM jsonb_array_elements(ev->'lines') x)<>jsonb_array_length(ev->'lines') THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_PLAN_HOLD';END IF;
  ELSIF ev ? 'lines' OR ev ? 'sourceStore' THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_PLAN_HOLD'; END IF;
  INSERT INTO petatoe_p0913.warehouse_actions(issue,kind,plan,requested_by) VALUES(p_issue,kind,ev,p_actor);
 ELSIF p_action IN ('approve','cancel','verify_transfer') THEN
  IF coalesce(p_payload->>'actionId','') !~ '^[a-f0-9-]{36}$' THEN RAISE EXCEPTION 'WAREHOUSE_ACTION_ID'; END IF;
  act:=(p_payload->>'actionId')::uuid;SELECT * INTO STRICT a FROM petatoe_p0913.warehouse_actions WHERE id=act AND issue=p_issue FOR UPDATE;
  IF p_action='approve' THEN
   IF a.state<>'requested' OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN RAISE EXCEPTION 'WAREHOUSE_APPROVE_HOLD';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='approved',approved_by=p_actor,approved_at=clock_timestamp() WHERE id=act;
  ELSIF p_action='cancel' THEN
   IF a.state<>'requested' AND NOT(a.state='approved' AND a.kind='transfer' AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c WHERE c.action_id=a.id)) THEN RAISE EXCEPTION 'WAREHOUSE_CANCEL_HOLD';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='cancelled' WHERE id=act;
  ELSE
   ev:=p_payload->'proof';
   IF a.kind<>'transfer' OR a.state<>'approved' OR ev->>'sourceStore' IS DISTINCT FROM a.plan->>'sourceStore' OR ev->>'destinationStore' IS DISTINCT FROM a.plan->>'destinationStore' OR ev->'stockLines' IS DISTINCT FROM a.plan->'lines' THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_VERIFY_HOLD';END IF;
  END IF;
 ELSIF p_action='verify_dispatch' THEN
  ev:=p_payload->'proof';
  IF ev->>'remoteInvoice' IS DISTINCT FROM p.remote_invoice::text OR ev->>'storeId' IS DISTINCT FROM p.store_id::text OR ev->'stockLines' IS DISTINCT FROM stock THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_VERIFY_HOLD';END IF;
 END IF;
 IF p_action IN ('verify_transfer','verify_dispatch') THEN
  -- Serialize the two proof families across invoices before checking unique remote IDs.
  PERFORM pg_advisory_xact_lock(92702,1);
  IF jsonb_typeof(ev) IS DISTINCT FROM 'object' OR coalesce(ev->>'requisitionId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockJournalId','') !~ '^[1-9][0-9]{0,14}$' OR coalesce(ev->>'stockCost','') !~ '^[0-9]{1,12}(\.[0-9]{1,12})?$' OR (ev->>'stockCost')::numeric<=0 OR coalesce(ev->>'postingDate','') !~ '^\d{4}-\d{2}-\d{2}$' OR (ev->>'postingDate')::date<issue_day OR (ev->>'postingDate')::date>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR jsonb_typeof(ev->'movementIds') IS DISTINCT FROM 'array' OR jsonb_array_length(ev->'movementIds') NOT BETWEEN 1 AND 200 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ev->'movementIds') x WHERE jsonb_typeof(x) IS DISTINCT FROM 'string' OR (x#>>'{}') !~ '^[1-9][0-9]{0,14}$') OR (SELECT count(DISTINCT x) FROM jsonb_array_elements(ev->'movementIds') x)<>jsonb_array_length(ev->'movementIds') THEN RAISE EXCEPTION 'WAREHOUSE_PROOF_HOLD';END IF;
  r:=(ev->>'requisitionId')::bigint;j:=(ev->>'stockJournalId')::bigint;
  IF EXISTS(SELECT 1 FROM petatoe_p12.finalization_evidence WHERE invoice_journal=j OR payment_journal=j) THEN RAISE EXCEPTION 'WAREHOUSE_JOURNAL_COLLISION'; END IF;
  IF p_action='verify_transfer' THEN
   IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE requisition=r OR stock_journal=j) OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_movements WHERE movement_id IN (SELECT (x#>>'{}')::bigint FROM jsonb_array_elements(ev->'movementIds') x)) OR jsonb_array_length(ev->'movementIds')<2*jsonb_array_length(a.plan->'lines') THEN RAISE EXCEPTION 'WAREHOUSE_TRANSFER_COLLISION';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='verified',proof=ev,verified_at=clock_timestamp(),remote_requisition=r,stock_journal=j WHERE id=act;
   INSERT INTO petatoe_p0913.warehouse_transfer_movements(movement_id,action_id) SELECT (x#>>'{}')::bigint,act FROM jsonb_array_elements(ev->'movementIds') x;
  ELSE
   IF EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND kind='transfer' AND state IN ('requested','approved')) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE kind='transfer' AND (remote_requisition=r OR stock_journal=j)) OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_movements WHERE movement_id IN (SELECT (x#>>'{}')::bigint FROM jsonb_array_elements(ev->'movementIds') x)) OR jsonb_array_length(ev->'movementIds')<jsonb_array_length(stock) THEN RAISE EXCEPTION 'WAREHOUSE_DISPATCH_COLLISION';END IF;
   IF EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN
    IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue AND proof=ev AND requisition=r AND stock_journal=j) THEN RAISE EXCEPTION 'WAREHOUSE_PROOF_CHANGED';END IF;
   ELSE
    INSERT INTO petatoe_p0913.inventory_finalization_evidence(issue,operation,remote_invoice,requisition,stock_journal,store_id,stock_cost,proof) VALUES(p.issue,p.operation,p.remote_invoice,r,j,p.store_id,(ev->>'stockCost')::numeric,ev);
    INSERT INTO petatoe_p0913.inventory_finalization_movements(movement_id,issue) SELECT (x#>>'{}')::bigint,p_issue FROM jsonb_array_elements(ev->'movementIds') x;
   END IF;
   IF EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue AND kind='dispatch' AND state IN ('requested','approved') AND plan->>'requisitionId' IS DISTINCT FROM r::text) THEN RAISE EXCEPTION 'WAREHOUSE_ORIGINAL_REQUISITION_CHANGED';END IF;
   UPDATE petatoe_p0913.warehouse_actions SET state='verified',proof=ev,verified_at=clock_timestamp(),remote_requisition=r,stock_journal=j WHERE issue=p_issue AND kind='dispatch' AND state IN ('requested','approved') AND plan->>'requisitionId'=r::text;
  END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',w.id,'kind',w.kind,'state',w.state,'plan',w.plan,'reference',CASE WHEN w.kind='transfer' THEN 'PETATOE-TRANSFER-'||w.id::text END,'requestedAt',w.requested_at,'approvedAt',w.approved_at,'verifiedAt',w.verified_at,'remoteRequisition',w.remote_requisition::text,'stockJournal',w.stock_journal::text,'remoteClaim',EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_claims c WHERE c.action_id=w.id)) ORDER BY w.requested_at DESC),'[]'::jsonb) INTO output FROM (SELECT * FROM petatoe_p0913.warehouse_actions WHERE issue=p_issue ORDER BY requested_at DESC LIMIT 100) w;
 RETURN jsonb_build_object('code','P0927_WORKFLOW_LOCAL','state',CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence WHERE issue=p_issue) THEN 'posted_verified' ELSE 'pending' END,'actions',output);
END $p0927_workflow$;
