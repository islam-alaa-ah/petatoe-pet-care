-- Read-only, synthetic fixtures for the production predicate. Never create a receipt.
WITH scenarios AS (SELECT generate_series(0,12) k), params AS (
 SELECT k,1 p_request,2 p_visit, '2026-12-29 10:00:00+00'::timestamptz t FROM scenarios
)
select count(*) as cases, bool_and((boundary is not distinct from case when k=0 then 2 end)) as all_pass
from (select k,(with ev(event_id,request_id,change_kind,old_amount,new_amount,old_method,new_method,old_reference,new_reference,old_collected_by,new_collected_by,old_collected_at,new_collected_at,actor_id,observed_at) as (
values (1,1,'INSERT',null::numeric,100::numeric,null::text,'bank',null::text,case when k=1 then 'ref' end,null::int,null::int,null::timestamptz,case when k=2 then t end,1,t),
(2,1,'UPDATE',case when k=3 then 90 else 100 end,case when k=4 then 1 else 0 end,'bank',null,null,null,null,case when k=5 then 1 end,null,null,1,t+interval '1 minute'),
(3,1,'UPDATE',0,100,null,'online',null,null,null,2,null,t+interval '2 minutes',2,t+interval '2 minutes')
), evidence as (select case when k=6 then 1 else 3 end event_id,1 request_id,'receipt' operation_key,2 actor_id,'hash' payload_hash,case when k=7 then 99 else 100 end amount,'online' payment_method,t+interval '2 minutes' collected_at,case when k=8 then 3 else 2 end anchor_visit_id,array[2] visit_ids
union all select 2,1,'other',2,'hash',100,'bank',t,2,array[2] where k=9),
ops as (select 'receipt' operation_key,2 user_id,case when k=10 then 'changed' else 'hash' end payload_hash,'collection' operation_type,1 installation_request_id,2 installation_execution_visit_id,t+interval '2 minutes' created_at,jsonb_build_object('ok',k<>11,'amountCollected',100,'paymentMethod','online','collectionAt',t+interval '2 minutes','visitIds',array[2]) result
union all select 'other',2,'other','collection',1,2,t,'{}'::jsonb where k=12)
 SELECT b.event_id
 FROM ev a
 JOIN ev b ON b.request_id=a.request_id
   AND b.event_id=(SELECT min(x.event_id) FROM ev x WHERE x.request_id=a.request_id AND x.event_id>a.event_id)
 JOIN ev c ON c.request_id=b.request_id
   AND c.event_id=(SELECT min(x.event_id) FROM ev x WHERE x.request_id=b.request_id AND x.event_id>b.event_id)
 JOIN evidence z ON z.event_id=c.event_id AND z.request_id=c.request_id
 JOIN ops o ON o.operation_key=z.operation_key AND o.user_id=z.actor_id AND o.payload_hash=z.payload_hash
 WHERE a.request_id=p_request AND a.event_id=(SELECT min(x.event_id) FROM ev x WHERE x.request_id=p_request)
 AND a.change_kind='INSERT' AND a.old_amount IS NULL AND a.old_method IS NULL AND a.old_reference IS NULL
 AND a.old_collected_by IS NULL AND a.old_collected_at IS NULL
 AND a.new_amount>0 AND a.new_amount=round(a.new_amount,2)
 AND a.new_reference IS NULL AND a.new_collected_by IS NULL AND a.new_collected_at IS NULL
 AND b.change_kind='UPDATE' AND b.old_amount=a.new_amount AND b.old_method IS NOT DISTINCT FROM a.new_method
 AND b.old_reference IS NULL AND b.old_collected_by IS NULL AND b.old_collected_at IS NULL
 AND b.new_amount=0 AND b.new_method IS NULL AND b.new_reference IS NULL
 AND b.new_collected_at IS NULL AND b.new_collected_by IS NULL
 AND a.observed_at<=b.observed_at AND b.observed_at<c.observed_at
 AND NOT EXISTS(SELECT FROM evidence earlier WHERE earlier.event_id IN (a.event_id,b.event_id))
 AND NOT EXISTS(SELECT FROM ops earlier WHERE earlier.installation_request_id=p_request AND earlier.operation_type='collection' AND earlier.created_at<=b.observed_at)
 AND c.change_kind='UPDATE' AND c.old_amount=0 AND c.old_method IS NULL AND c.old_reference IS NULL
 AND c.old_collected_by IS NULL AND c.old_collected_at IS NULL
 AND c.new_amount=z.amount AND z.amount>0 AND c.new_method=z.payment_method
 AND c.new_collected_at=z.collected_at AND c.new_collected_by=z.actor_id AND c.actor_id=z.actor_id
 AND z.anchor_visit_id=p_visit AND z.visit_ids=ARRAY[p_visit]
 AND o.operation_type='collection' AND o.installation_request_id=p_request AND o.installation_execution_visit_id=p_visit
 AND o.created_at=z.collected_at AND o.result->'ok'='true'::jsonb
 AND o.result->'amountCollected'=to_jsonb(z.amount) AND o.result->>'paymentMethod'=z.payment_method
 AND o.result->'collectionAt'=to_jsonb(z.collected_at) AND o.result->'visitIds'=to_jsonb(z.visit_ids)) boundary from params) cases;