BEGIN;
DO $p0928_collection$
declare q record; stock_id uuid; service_id uuid; method text; s jsonb; v jsonb; newplan jsonb; next_day date; proofs jsonb; proof jsonb; receipts jsonb; mode text; cnt int; amount numeric; discount numeric; issue uuid:='00000000-0000-4000-8000-000000000027'; vi uuid:='00000000-0000-4000-8000-000000000028'; req uuid:='00000000-0000-4000-8000-000000000029'; d date;
begin
 select snapshot into strict q from public.daftra_invoice_issue_requests where status='complete' and snapshot->>'planSchemaVersion'='2' order by created_at desc limit 1;
 d:=(q.snapshot->>'executionDate')::date;
 select c.crm_id into strict stock_id from public.daftra_p0906_catalog_candidates c join petatoe_p0913.unit_catalog_observation u on u.product_id=c.daftra_id where c.kind='item' and c.crm_active and c.observation->'production_review'->>'track_stock'='true' and (u.observation='no_factor_returned' or (u.crm_unit_approved and petatoe_p0913.approved_base_unit(c.daftra_id) is not null)) order by c.daftra_id limit 1;
 select c.crm_id into strict service_id from public.daftra_p0906_catalog_candidates c where c.kind='item' and c.crm_active and c.observation->'production_review'->>'type'='2' and c.observation->'production_review'->>'track_stock'='false' order by c.daftra_id limit 1;
 select local_method into strict method from petatoe_p0913.payment_route_review where remote_method='manual_payment_20' and treasury_id=2;
 s:=(q.snapshot-'roundingContract'-'issueDate')||jsonb_build_object('lines',jsonb_build_array(jsonb_build_object('typeId',stock_id,'quantity',2,'unitPrice',100),jsonb_build_object('typeId',service_id,'quantity',1,'unitPrice',50)),'net',250,'gross',287.50,'requestDiscount',0,'taxRate',15,'receipts',jsonb_build_array(jsonb_build_object('paymentMethod',method,'amount',287.50,'collectedAt',d::text||'T12:00:00+03:00','eventId','999999999')));
 next_day:=least(d+1,(date_trunc('month',d::timestamp)+interval '1 month - 1 day')::date);
 FOR mode,amount,discount,cnt IN SELECT * FROM (VALUES ('deferred',0::numeric,0::numeric,0),('partial',100,0,1),('multiple_partial',180,0,2),('multiple_full',287.50,0,2),('mixed_discount',276,11.50,2),('discount_deferred',0,11.50,0),('cash_and_bank',180,0,2),('card_alias',100,0,1)) c LOOP
  receipts:='[]'::jsonb;
  IF cnt>0 THEN receipts:=jsonb_build_array(jsonb_build_object('eventId',999999991,'amount',CASE WHEN cnt=1 THEN amount ELSE 50 END,'paymentMethod',CASE WHEN mode='cash_and_bank' THEN 'نقدي' WHEN mode='card_alias' THEN 'بطاقة / شبكة' ELSE method END,'collectedAt',d::text||'T12:00:00+03:00','visitIds',jsonb_build_array(vi)));END IF;
  IF cnt=2 THEN receipts:=receipts||jsonb_build_array(jsonb_build_object('eventId',999999992,'amount',amount-50,'paymentMethod','تحويل بنكي','collectedAt',next_day::text||'T12:00:00+03:00','visitIds',jsonb_build_array(vi)));END IF;
  v:=s||jsonb_build_object('roundingContract','EXPANDED_COLLECTION_V4','issueDate',next_day,'requestDiscount',discount,'gross',287.50-discount,'net',round((287.50-discount)/1.15,2),'cumulativeCollectionInformational',amount,'receipts',receipts,'receiptEventIds',(SELECT coalesce(jsonb_agg((x->>'eventId')::bigint ORDER BY (x->>'eventId')::bigint),'[]'::jsonb) FROM jsonb_array_elements(receipts) x));
  newplan:=petatoe_p0913.build_expanded_plan(issue,req,vi,array[vi],v,encode(sha256(convert_to(v::text,'UTF8')),'hex'));
  IF jsonb_array_length(newplan->'paymentEvents')<>cnt OR (newplan#>>'{intent,collected}')::numeric<>amount OR (newplan#>>'{intent,outstanding}')::numeric<>287.50-discount-amount OR (newplan#>>'{intent,headerDiscount}')::numeric<>discount OR newplan#>>'{intent,invoiceDate}'<>next_day::text OR newplan#>>'{intent,lines,0,stock}'<>'true' THEN RAISE EXCEPTION 'P0928_COLLECTION_CASE %',mode;END IF;
  IF mode='cash_and_bank' AND (newplan#>>'{paymentEvents,0,method}'<>'cash' OR newplan#>>'{paymentEvents,0,treasuryId}'<>'1' OR newplan#>>'{paymentEvents,1,treasuryId}'<>'2') THEN RAISE EXCEPTION 'P0928_CASH_ROUTE';END IF;
  SELECT coalesce(jsonb_agg(x||jsonb_build_object('remotePayment',900000+ord,'paymentJournal',910000+ord) ORDER BY ord),'[]'::jsonb) INTO proofs FROM jsonb_array_elements(newplan->'paymentEvents') WITH ORDINALITY AS a(x,ord);
  proof:=jsonb_build_object('invoiceJournal',90001,'collected',newplan#>>'{intent,collected}','outstanding',newplan#>>'{intent,outstanding}','payments',proofs);
  IF NOT petatoe_p0913.collection_proof_matches(newplan,proof) OR petatoe_p0913.collection_proof_matches(newplan,proof||'{"remotePayment":123}') THEN RAISE EXCEPTION 'P0928_COLLECTION_PROOF %',mode;END IF;
  IF cnt>0 AND petatoe_p0913.collection_proof_matches(newplan,jsonb_set(proof,'{payments,0,paymentJournal}','90001'::jsonb)) THEN RAISE EXCEPTION 'P0928_COLLECTION_JOURNAL_COLLISION';END IF;
  IF cnt=2 AND petatoe_p0913.collection_proof_matches(newplan,jsonb_set(proof,'{payments,1,remotePayment}',proofs->0->'remotePayment')) THEN RAISE EXCEPTION 'P0928_COLLECTION_PAYMENT_DUP';END IF;
  BEGIN
   v:=jsonb_set(v,'{cumulativeCollectionInformational}',to_jsonb(amount+1));
   PERFORM petatoe_p0913.build_expanded_plan(issue,req,vi,array[vi],v,encode(sha256(convert_to(v::text,'UTF8')),'hex'));
   RAISE EXCEPTION 'P0928_COLLECTION_CUMULATIVE_UNEXPECTED';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'P0928_COLLECTION_EVIDENCE_TOTAL_HOLD' THEN RAISE;END IF;END;
 END LOOP;
 IF has_table_privilege('authenticated','petatoe_p0913.collection_payment_evidence','SELECT') OR has_table_privilege('service_role','petatoe_p0913.collection_payment_evidence','INSERT') OR has_function_privilege('authenticated','petatoe_p0913.finalize_verified_collection(uuid,uuid,uuid,bigint,text,bigint,text,bigint,bigint,bigint,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'P0928_COLLECTION_ACL';END IF;
END $p0928_collection$;
DO $history$ DECLARE n int;BEGIN
 SELECT count(*) INTO n FROM public.daftra_invoice_issue_requests q JOIN petatoe_p12.finalization_evidence e ON e.issue=q.id JOIN public.daftra_p0906_operation_ledger l ON l.id=e.operation AND l.state='complete' AND l.remote_id=e.remote_invoice WHERE q.status='complete' AND petatoe_p0913.build_paid_service_plan(q.id)=l.plan AND e.remote_payment IS NOT NULL AND e.payment_journal IS NOT NULL;
 IF n<>6 THEN RAISE EXCEPTION 'P0928_LEGACY_MISMATCH %',n;END IF;
END $history$;
SELECT 'P0928_COLLECTION_SQL_MATRIX_PASS' AS result;
ROLLBACK;
