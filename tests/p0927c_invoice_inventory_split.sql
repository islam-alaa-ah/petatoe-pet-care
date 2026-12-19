BEGIN;
-- P09.27C: run after migration in a transaction, without business writes.
DO $p0927_test$
DECLARE stock_id text; service_id text; plan jsonb; proof jsonb; p jsonb; count_pass int:=0;
BEGIN
 SELECT daftra_id::text INTO STRICT stock_id FROM public.daftra_p0906_catalog_candidates WHERE kind='item' AND branch_id=1 AND crm_active AND observation->'production_review' @> '{"catalog_verified":true,"track_stock":true}'::jsonb ORDER BY daftra_id LIMIT 1;
 SELECT daftra_id::text INTO STRICT service_id FROM public.daftra_p0906_catalog_candidates WHERE kind='item' AND branch_id=1 AND crm_active AND observation->'production_review' @> '{"catalog_verified":true,"track_stock":false}'::jsonb ORDER BY daftra_id LIMIT 1;
 plan:=jsonb_build_object('schemaVersion',2,'intent',jsonb_build_object('branchId','1','storeId','2','sourceId','1','routeName','VAN A - AXB 2558','lines',jsonb_build_array(jsonb_build_object('productId',stock_id,'quantity','2','stock',true,'expectedType','1'),jsonb_build_object('productId',service_id,'quantity','1','stock',false,'expectedType','2'))));
 proof:='{"stockNotRequired":false,"inventoryPostingVerified":false,"inventoryDispatchPending":true,"inventoryStoreId":"2","remoteDeliveryStatus":"3","remoteInvoice":900001}'::jsonb;
 IF petatoe_p0913.inventory_proof_matches(plan,proof) IS NOT TRUE THEN RAISE EXCEPTION 'P0927_PENDING_REJECTED'; END IF;count_pass:=count_pass+1;
 IF petatoe_p0913.inventory_proof_matches(plan,jsonb_set(proof,'{remoteDeliveryStatus}','null'::jsonb)) IS NOT TRUE THEN RAISE EXCEPTION 'P0927_UNKNOWN_REJECTED'; END IF;count_pass:=count_pass+1;
 IF petatoe_p0913.inventory_proof_matches(plan,jsonb_set(proof,'{remoteDeliveryStatus}','"1"'::jsonb)) IS NOT TRUE THEN RAISE EXCEPTION 'P0927_ALREADY_POSTED_REJECTED'; END IF;count_pass:=count_pass+1;
 FOR p IN SELECT value FROM jsonb_array_elements(jsonb_build_array(proof-'remoteDeliveryStatus',proof||'{"remoteDeliveryStatus":"9"}',proof||'{"inventoryStoreId":"3"}',proof||'{"inventoryPostingVerified":true}',proof||'{"stockNotRequired":true}',proof||'{"inventoryEvidence":{}}',proof||'{"expandedCoverageVerified":true}',proof||'{"remoteInvoice":0}',proof||'{"inventoryDispatchPending":false}')) LOOP
  IF petatoe_p0913.inventory_proof_matches(plan,p) IS TRUE THEN RAISE EXCEPTION 'P0927_INVALID_PROOF_ACCEPTED'; END IF;count_pass:=count_pass+1;
 END LOOP;
 IF petatoe_p0913.inventory_proof_matches(jsonb_set(plan,'{intent,lines}',jsonb_build_array(plan#>'{intent,lines,1}')),proof) IS TRUE THEN RAISE EXCEPTION 'P0927_SERVICE_MARKED_PENDING';END IF;count_pass:=count_pass+1;
 IF petatoe_p0913.inventory_proof_matches(jsonb_set(plan,'{intent,sourceId}','"2"'),proof) IS TRUE THEN RAISE EXCEPTION 'P0927_ROUTE_MISMATCH';END IF;count_pass:=count_pass+1;
 IF petatoe_p0913.inventory_proof_matches(jsonb_set(plan,'{intent,lines,0,stock}','false'),proof) IS TRUE THEN RAISE EXCEPTION 'P0927_MAPPING_MISMATCH';END IF;count_pass:=count_pass+1;
 IF petatoe_p0913.inventory_proof_matches(jsonb_set(plan,'{schemaVersion}','1'),proof) IS TRUE THEN RAISE EXCEPTION 'P0927_V1_MARKED_PENDING';END IF;count_pass:=count_pass+1;
 IF has_function_privilege('anon','public.daftra_p0927_inventory_workspace(integer,integer)','EXECUTE') OR NOT has_function_privilege('authenticated','public.daftra_p0927_inventory_workspace(integer,integer)','EXECUTE') OR has_table_privilege('authenticated','petatoe_p0913.inventory_dispatch_pending','SELECT') OR has_table_privilege('authenticated','petatoe_p0913.inventory_dispatch_pending','INSERT') THEN RAISE EXCEPTION 'P0927_ACL_HOLD'; END IF; count_pass:=count_pass+1;
 BEGIN
  PERFORM set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000027',true);
  PERFORM set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000027","role":"authenticated"}',true);
  PERFORM public.daftra_p0927_inventory_workspace();
  RAISE EXCEPTION 'P0927_UNAUTHORIZED_READ';
 EXCEPTION WHEN insufficient_privilege THEN count_pass:=count_pass+1;END;
 IF count_pass<>18 THEN RAISE EXCEPTION 'P0927_TEST_COUNT %',count_pass; END IF;
END $p0927_test$;
SELECT 'P0927C_SQL_18_PASS' AS result;
ROLLBACK;
