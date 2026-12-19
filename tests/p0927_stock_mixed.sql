-- P09.27A: production-safe, read-only regression for stock and mixed invoices.
-- Run on an authorized database session; no external API, ledger or business writes.
begin read only;
do $p0927_matrix$
declare c record; v jsonb; lines jsonb:='[{"productId":"900001","quantity":2,"netUnit":100,"stock":true},{"productId":"900001","quantity":3,"netUnit":100,"stock":true},{"productId":"900002","quantity":1,"netUnit":50,"stock":false}]';
begin
 for c in select * from (values
 ('exact','[{"productId":"900001","storeId":2,"balance":5}]'::jsonb,2,0,0),
 ('surplus','[{"productId":"900001","storeId":2,"balance":10}]',2,0,0),
 ('short_aggregate','[{"productId":"900001","storeId":2,"balance":4}]',2,0,1),
 ('zero','[{"productId":"900001","storeId":2,"balance":0}]',2,0,1),
 ('changed_balance','[{"productId":"900001","storeId":2,"balance":1}]',2,0,1),
 ('missing','[]',2,1,0),
 ('wrong_store','[{"productId":"900001","storeId":3,"balance":10}]',2,1,0),
 ('duplicate_balance','[{"productId":"900001","storeId":2,"balance":5},{"productId":"900001","storeId":2,"balance":5}]',2,1,0),
 ('negative','[{"productId":"900001","storeId":2,"balance":-1}]',2,1,0),
 ('service_balance_not_required','[{"productId":"900001","storeId":2,"balance":5},{"productId":"900002","storeId":2,"balance":0}]',2,0,0)
 ) as cases(name,balances,store,missing,shortage) loop
  v:=petatoe_p0913.calculate_expanded_preview(lines,c.balances,c.store);
  if not coalesce((v->>'missingStock')::int=c.missing and (v->>'insufficientStock')::int=c.shortage and (v->>'stockReviewMatch')::boolean=(c.missing=0 and c.shortage=0) and v @> '{"status":"PREVIEW_ONLY","stockLines":2,"serviceLines":1,"net":550,"gross":632.5,"vat":82.5,"dispatchAllowed":false,"financialApproved":false,"writeAttempts":0}'::jsonb,false) then
   raise exception 'P0927_MATRIX_FAIL: %',c.name;
  end if;
 end loop;
 if petatoe_p0913.expanded_route_store(1,'VAN A - AXB 2558') is distinct from 2::bigint
 or petatoe_p0913.expanded_route_store(2,'VAN B - SXB 6066') is distinct from 3::bigint
 or petatoe_p0913.expanded_route_store(1,'VAN B - SXB 6066') is not null
 or petatoe_p0913.expanded_route_store(999,'UNKNOWN') is not null then raise exception 'P0927_ROUTE_FAIL'; end if;
end $p0927_matrix$;
-- The following rehearsal uses existing mappings only. IDs and snapshots never leave the DB.
do $p0927$
declare q record; stock_id uuid; service_id uuid; method text; s jsonb; v jsonb; issue uuid:='00000000-0000-4000-8000-000000000027'; vi uuid:='00000000-0000-4000-8000-000000000028'; req uuid:='00000000-0000-4000-8000-000000000029'; d date;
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
 begin
  perform petatoe_p0913.build_expanded_plan(issue,req,vi,array[vi],s,repeat('0',64));
  raise exception 'P0927_HASH_UNEXPECTED_PASS';
 exception when raise_exception then if sqlerrm<>'P0919F_PLAN_HOLD' then raise; end if; end;
end $p0927$;
select 'P0927_STOCK_AND_MIXED_PLAN_17_OF_17' as result;
rollback;
