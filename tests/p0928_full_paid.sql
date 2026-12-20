BEGIN;
do $p0927$
declare q record; stock_id uuid; service_id uuid; method text; s jsonb; v jsonb; newplan jsonb; next_day date; issue uuid:='00000000-0000-4000-8000-000000000027'; vi uuid:='00000000-0000-4000-8000-000000000028'; req uuid:='00000000-0000-4000-8000-000000000029'; d date;
begin
 select snapshot into strict q from public.daftra_invoice_issue_requests where status='complete' and snapshot->>'planSchemaVersion'='2' order by created_at desc limit 1;
 d:=(q.snapshot->>'executionDate')::date;
 select c.crm_id into strict stock_id from public.daftra_p0906_catalog_candidates c join petatoe_p0913.unit_catalog_observation u on u.product_id=c.daftra_id where c.kind='item' and c.crm_active and c.observation->'production_review'->>'track_stock'='true' and (u.observation='no_factor_returned' or (u.crm_unit_approved and petatoe_p0913.approved_base_unit(c.daftra_id) is not null)) order by c.daftra_id limit 1;
 select c.crm_id into strict service_id from public.daftra_p0906_catalog_candidates c where c.kind='item' and c.crm_active and c.observation->'production_review'->>'type'='2' and c.observation->'production_review'->>'track_stock'='false' order by c.daftra_id limit 1;
 select local_method into strict method from petatoe_p0913.payment_route_review where remote_method='manual_payment_20' and treasury_id=2;
 s:=(q.snapshot-'roundingContract'-'issueDate')||jsonb_build_object('lines',jsonb_build_array(jsonb_build_object('typeId',stock_id,'quantity',2,'unitPrice',100),jsonb_build_object('typeId',service_id,'quantity',1,'unitPrice',50)),'net',250,'gross',287.50,'requestDiscount',0,'taxRate',15,'receipts',jsonb_build_array(jsonb_build_object('paymentMethod',method,'amount',287.50,'collectedAt',d::text||'T12:00:00+03:00','eventId','999999999')));
 v:=petatoe_p0913.build_expanded_plan(issue,req,vi,array[vi],s,encode(sha256(convert_to(s::text,'UTF8')),'hex'));
 if not coalesce(v->'intent'->'lines'->0 @> '{"stock":true,"expectedType":"1","quantity":"2"}' and v->'intent'->'lines'->1 @> '{"stock":false,"expectedType":"2","quantity":"1"}' and v->'intent' @> '{"gross":"287.50","net":"250.00","vat":"37.50"}' and v->'paymentEvents'->0 @> '{"method":"manual_payment_20","amount":"287.50","treasuryId":"2"}',false) then raise exception 'P0927_MIXED_ASSERT'; end if;
 begin
  v:=jsonb_set(s,'{receipts,0,paymentMethod}',to_jsonb('تحويل بنكي'::text));
  perform petatoe_p0913.build_expanded_plan(issue,req,vi,array[vi],v,encode(sha256(convert_to(v::text,'UTF8')),'hex'));
  raise exception 'P0927_BANK_UNEXPECTED_PASS';
 exception when raise_exception then if sqlerrm<>'P0925_BANK_SERVICE_ONLY_HOLD' then raise; end if; end;
 next_day:=least(d+1,(date_trunc('month',d::timestamp)+interval '1 month - 1 day')::date);
 v:=jsonb_set(s,'{receipts,0,paymentMethod}',to_jsonb('تحويل بنكي'::text))||jsonb_build_object('roundingContract','EXPANDED_PAID_EXACT_4DP','issueDate',next_day);
 newplan:=petatoe_p0913.build_expanded_plan(issue,req,vi,array[vi],v,encode(sha256(convert_to(v::text,'UTF8')),'hex'));
 IF newplan#>>'{intent,invoiceDate}' IS DISTINCT FROM next_day::text OR newplan#>>'{intent,executionDate}' IS DISTINCT FROM d::text OR newplan#>>'{paymentEvents,0,date}' IS DISTINCT FROM d::text OR newplan#>>'{paymentEvents,0,method}' IS DISTINCT FROM 'bank' OR newplan#>>'{intent,lines,0,stock}' IS DISTINCT FROM 'true' OR newplan#>>'{intent,lines,1,stock}' IS DISTINCT FROM 'false' OR newplan#>>'{intent,gross}' IS DISTINCT FROM '287.50' THEN RAISE EXCEPTION 'P0928_MIXED_BANK';END IF;
 IF petatoe_p0913.inventory_proof_matches(newplan,jsonb_build_object('stockNotRequired',false,'inventoryDispatchPending',true,'inventoryPostingVerified',false,'inventoryStoreId',newplan#>>'{intent,storeId}','remoteDeliveryStatus','3','remoteInvoice',900001)) IS NOT TRUE THEN RAISE EXCEPTION 'P0928_PENDING_INVENTORY';END IF;
 IF petatoe_p0913.inventory_proof_matches(newplan,'{"stockNotRequired":true,"inventoryClassificationVerified":true}') IS TRUE THEN RAISE EXCEPTION 'P0928_FALSE_SERVICE';END IF;
 newplan:=petatoe_p0913.build_expanded_plan(issue,req,vi,array[vi],s||jsonb_build_object('roundingContract','EXPANDED_PAID_EXACT_4DP','issueDate',next_day),encode(sha256(convert_to((s||jsonb_build_object('roundingContract','EXPANDED_PAID_EXACT_4DP','issueDate',next_day))::text,'UTF8')),'hex'));
 IF newplan#>>'{paymentEvents,0,method}' IS DISTINCT FROM 'manual_payment_20' THEN RAISE EXCEPTION 'P0928_MIXED_CARD';END IF;
 BEGIN
  v:=s||jsonb_build_object('roundingContract','EXPANDED_PAID_EXACT_4DP','issueDate',(date_trunc('month',d::timestamp)+interval '1 month')::date);
  PERFORM petatoe_p0913.build_expanded_plan(issue,req,vi,array[vi],v,encode(sha256(convert_to(v::text,'UTF8')),'hex'));
  RAISE EXCEPTION 'P0928_CROSS_MONTH_UNEXPECTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0925F_PLAN_DATES_HOLD' THEN RAISE;END IF; END;
 BEGIN
  v:=jsonb_set(s,'{receipts,0,amount}','100'::jsonb)||jsonb_build_object('roundingContract','EXPANDED_PAID_EXACT_4DP','issueDate',next_day);
  PERFORM petatoe_p0913.build_expanded_plan(issue,req,vi,array[vi],v,encode(sha256(convert_to(v::text,'UTF8')),'hex'));
  RAISE EXCEPTION 'P0928_PARTIAL_UNEXPECTED';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0919F_FINANCIAL_TOTAL' THEN RAISE;END IF; END;
 begin
  perform petatoe_p0913.build_expanded_plan(issue,req,vi,array[vi],s,repeat('0',64));
  raise exception 'P0927_HASH_UNEXPECTED_PASS';
 exception when raise_exception then if sqlerrm<>'P0919F_PLAN_HOLD' then raise; end if; end;
end $p0927$;

DO $historical$ DECLARE n integer; BEGIN
 SELECT count(*) INTO n FROM public.daftra_invoice_issue_requests q JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.remote_id=e.remote_invoice JOIN public.sales_invoices i ON i.id=e.local_invoice AND i.status='صادرة' AND NOT i.is_without_invoice WHERE q.status='complete' AND petatoe_p0913.build_paid_service_plan(q.id)=l.plan;
 IF n<>6 THEN RAISE EXCEPTION 'P0928_HISTORICAL_REBUILD_MISMATCH %',n;END IF;
END $historical$;
SELECT 'P0928_HISTORICAL_6_PASS' AS result;
SELECT 'P0928_SQL_MATRIX_PASS' AS result;

ROLLBACK;
