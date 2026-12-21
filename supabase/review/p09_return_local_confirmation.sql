-- P09: a verified returned appointment may be confirmed locally without issuing a new Daftra invoice.
-- Review candidate. No synthetic released-cycle or external proof on production.
ALTER TABLE petatoe_p0913.correction_cycles
 ADD COLUMN replacement_local_invoice uuid UNIQUE REFERENCES public.sales_invoices(id),
 ADD CONSTRAINT p09_local_outcome_check CHECK(replacement_local_invoice IS NULL OR
  (state='released' AND replacement_issue IS NULL AND replacement_local_invoice<>original_invoice));
DROP INDEX petatoe_p0913.p0929c_one_unreplaced_cycle;
CREATE UNIQUE INDEX p0929c_one_unreplaced_cycle ON petatoe_p0913.correction_cycles(request_id)
 WHERE replacement_issue IS NULL AND replacement_local_invoice IS NULL;
ALTER TABLE petatoe_p0913.correction_tx_permit DROP CONSTRAINT correction_tx_permit_action_check;
ALTER TABLE petatoe_p0913.correction_tx_permit ADD CONSTRAINT correction_tx_permit_action_check
 CHECK(action IN ('release','handoff','no_invoice'));

-- Reuse the existing proof read (same actor, confirmed refund, all original receipt reversals,
-- exact single pending visit, no active financial document or conflicting new collection).
CREATE FUNCTION petatoe_p0913.prepare_no_invoice_correction(p_request uuid,p_visit uuid,p_remaining text,p_number text)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; proof jsonb; r public.installation_requests%ROWTYPE;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released'
  AND replacement_issue IS NULL AND replacement_local_invoice IS NULL) THEN RETURN NULL; END IF;
 IF current_setting('transaction_isolation')<>'read committed'
  OR NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:'||p_request::text,0)) THEN RAISE EXCEPTION 'P09_NO_INVOICE_BUSY'; END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE request_id=p_request AND state='released'
  AND replacement_issue IS NULL AND replacement_local_invoice IS NULL FOR UPDATE;
 IF c.actor IS DISTINCT FROM auth.uid() OR c.visit_ids IS DISTINCT FROM ARRAY[p_visit]
  OR p_remaining IS DISTINCT FROM 'completed' OR nullif(btrim(p_number),'') IS NOT NULL
  OR public.has_screen_permission('salesInvoices','add') IS NOT TRUE
  OR EXISTS(SELECT 1 FROM petatoe_p0913.controlled_live_scope s WHERE s.request_id=p_request AND s.expires_at>clock_timestamp())
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_SCOPE'; END IF;
 proof:=public.daftra_p0931_confirmation_receipts(p_request,p_visit);
 SELECT * INTO STRICT r FROM public.installation_requests WHERE id=p_request FOR UPDATE;
 IF proof->>'state' IS DISTINCT FROM 'replacement_draft' OR proof->>'cycleId' IS DISTINCT FROM c.id::text
  OR proof->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb
  OR (proof->>'total')::numeric>r.final_amount OR r.final_amount IS NULL
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_PROOF'; END IF;
 INSERT INTO petatoe_p0913.correction_tx_permit VALUES(pg_current_xact_id(),c.id,c.actor,'no_invoice');
 RETURN c.id;
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.prepare_no_invoice_correction(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION petatoe_p0913.finish_no_invoice_correction(p_cycle uuid,p_result jsonb)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
DECLARE c petatoe_p0913.correction_cycles%ROWTYPE; local_id uuid;
BEGIN
 IF p_cycle IS NULL THEN RETURN; END IF;
 SELECT * INTO STRICT c FROM petatoe_p0913.correction_cycles WHERE id=p_cycle FOR UPDATE;
 IF c.state<>'released' OR c.actor IS DISTINCT FROM auth.uid() OR c.replacement_issue IS NOT NULL OR c.replacement_local_invoice IS NOT NULL
  OR NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_tx_permit p WHERE p.tx=pg_current_xact_id() AND p.cycle_id=c.id AND p.actor=c.actor AND p.action='no_invoice')
  OR p_result->'withoutInvoice' IS DISTINCT FROM 'true'::jsonb OR p_result->'invoiceNumber' IS DISTINCT FROM 'null'::jsonb
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_FINAL_PROOF'; END IF;
 local_id:=(p_result->>'invoiceId')::uuid;
 IF NOT EXISTS(SELECT 1 FROM public.sales_invoices i WHERE i.id=local_id AND i.installation_request_id=c.request_id
  AND i.installation_execution_visit_id=ANY(c.visit_ids) AND i.source_type='installation' AND i.status='صادرة'
  AND i.is_without_invoice AND i.invoice_number LIKE 'NOINV-%')
  OR EXISTS(SELECT 1 FROM public.installation_execution_visits v WHERE v.id=ANY(c.visit_ids)
  AND (v.status IS DISTINCT FROM 'مؤكدة' OR v.confirmed_at IS NULL))
  OR EXISTS(SELECT 1 FROM public.installation_request_collection co WHERE co.installation_request_id=c.request_id
  AND nullif(btrim(co.invoice_number),'') IS NOT NULL)
  THEN RAISE EXCEPTION 'P09_NO_INVOICE_FINAL_RESULT'; END IF;
 UPDATE petatoe_p0913.correction_cycles SET replacement_local_invoice=local_id WHERE id=c.id;
 DELETE FROM petatoe_p0913.correction_tx_permit WHERE tx=pg_current_xact_id() AND cycle_id=c.id AND action='no_invoice';
END $f$;
REVOKE ALL ON FUNCTION petatoe_p0913.finish_no_invoice_correction(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

DO $patch$
DECLARE f record; d text;
BEGIN
 -- Keep the historical P09.29 origin lineage guard unchanged. A later conversion of
 -- the newly confirmed local-only record is separate from this return outcome.
 FOR f IN SELECT * FROM (VALUES
 ('petatoe_p0913.correction_bind_replacement()','625210913470518e7ac83b59e2bbfaa5'),
 ('petatoe_p0913.correction_open_cycle(uuid)','4e5fd1e5bb86c177f1fc1331144b0baf'),
 ('petatoe_p0913.correction_record_new_collection(uuid,uuid,uuid[],uuid)','617c28f6922236eeccb08e2f51a04575'),
 ('public.daftra_p0931_confirmation_receipts(uuid,uuid)','aa402125ea50f3688d6dd1fa654b5eb2'),
 ('public.p090607b_protect_queued_request()','9c9cdf4857610fb8c1fcb97fd2acdb6a'),
 ('public.confirm_installation_execution_and_create_invoice_safe_v1(uuid,uuid,boolean,jsonb,text,jsonb,text,text,date,boolean,text)','ecc7976357dccfe7837036bedbc98c6e')
 ) AS t(signature,expected) LOOP
  d:=pg_get_functiondef(f.signature::regprocedure);
  IF md5(d)<>f.expected THEN RAISE EXCEPTION 'P09_NO_INVOICE_BASELINE_CHANGED: %',f.signature; END IF;
  IF f.signature LIKE 'public.confirm_installation_execution_and_create_invoice_safe_v1%' THEN
   d:=replace(d,'result jsonb;','result jsonb; local_cycle uuid;');
   d:=replace(d,'  if coalesce(p_grouped,false) then',
    '  if coalesce(p_without_invoice,false) then local_cycle:=petatoe_p0913.prepare_no_invoice_correction(p_request_id,p_visit_id,p_remaining_action,p_invoice_number); end if;
  if coalesce(p_grouped,false) then');
   d:=replace(d,'  insert into public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)',
    '  perform petatoe_p0913.finish_no_invoice_correction(local_cycle,result);
  insert into public.installation_financial_operations(user_id,operation_key,operation_type,installation_request_id,installation_execution_visit_id,payload_hash,result)');
   IF position('prepare_no_invoice_correction' in d)=0 OR position('finish_no_invoice_correction' in d)=0 THEN RAISE EXCEPTION 'P09_NO_INVOICE_WRAPPER_ANCHOR';END IF;
  ELSIF f.signature='public.p090607b_protect_queued_request()' THEN
   d:=replace(d,'c.replacement_issue IS NULL','c.replacement_issue IS NULL AND c.replacement_local_invoice IS NULL');
   d:=replace(d,'IF TG_TABLE_NAME=''sales_invoices'' AND TG_OP=''INSERT'' THEN RAISE EXCEPTION ''P0929C_REPLACEMENT_ONLY'';END IF;',
    'IF TG_TABLE_NAME=''sales_invoices'' AND TG_OP=''INSERT'' AND NOT COALESCE((
      cardinality(rids)=1 AND new_row->>''is_without_invoice''=''true'' AND new_row->>''source_type''=''installation''
      AND new_row->>''status''=''صادرة'' AND new_row->>''invoice_number'' LIKE ''NOINV-%''
      AND EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c JOIN petatoe_p0913.correction_tx_permit p ON p.cycle_id=c.id
       WHERE c.request_id=rids[1] AND c.request_id::text=new_row->>''installation_request_id'' AND c.state=''released''
       AND c.replacement_issue IS NULL AND c.replacement_local_invoice IS NULL
       AND (new_row->>''installation_execution_visit_id'')::uuid=ANY(c.visit_ids)
       AND p.tx=pg_current_xact_id() AND p.actor=auth.uid() AND p.action=''no_invoice'')
      ),false) THEN RAISE EXCEPTION ''P0929C_REPLACEMENT_ONLY'';END IF;');
   d:=replace(d,'p.actor=auth.uid() AND p.action=''handoff'') THEN RAISE EXCEPTION ''P0929C_REPLACEMENT_HANDOFF_ONLY'';',
     'p.actor=auth.uid() AND (p.action=''handoff'' OR (p.action=''no_invoice'' AND cardinality(rids)=1 AND c.request_id=rids[1] AND (new_row->>''id'')::uuid=ANY(c.visit_ids)))) THEN RAISE EXCEPTION ''P0929C_REPLACEMENT_HANDOFF_ONLY'';');
   IF position('p.action=''no_invoice''' in d)=0 OR position('c.replacement_local_invoice IS NULL' in d)=0 THEN RAISE EXCEPTION 'P09_NO_INVOICE_GUARD_ANCHOR';END IF;
  ELSE
   -- Only pending-cycle predicates; there is no replacement issue for local-only outcomes.
   d:=replace(d,'replacement_issue IS NULL','replacement_issue IS NULL AND replacement_local_invoice IS NULL');
   IF f.signature IN ('petatoe_p0913.correction_open_cycle(uuid)','public.daftra_p0931_confirmation_receipts(uuid,uuid)') THEN
    d:=replace(d,'AND replacement_local_invoice IS NULL','AND c.replacement_local_invoice IS NULL');
   END IF;
   IF position('replacement_local_invoice IS NULL' in d)=0 THEN RAISE EXCEPTION 'P09_NO_INVOICE_CYCLE_ANCHOR';END IF;
  END IF;
  EXECUTE d;
 END LOOP;
END $patch$;
