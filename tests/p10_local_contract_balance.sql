BEGIN;
SET LOCAL statement_timeout='12s';
DO $test$
DECLARE x jsonb;r record;n int:=0;
BEGIN
 FOR r IN SELECT * FROM (VALUES
 (0::numeric,0::numeric,0::numeric,0::numeric,0::numeric,0::numeric),
 (1000,1000,690,310,0,690),
 (300,300,690,0,390,300),
 (690,690,690,0,0,690),
 (4140,2000,1380,2760,0,1380),
 (1000,1000,0,1000,0,0),
 (1000,1000,690,310,0,690),
 (0,0,690,0,690,0),
 (0.01,0,690,0,689.99,0.01)
 ) f(received,matched,billed,credit,due,applied) LOOP
 x:=petatoe_p0913.contract_local_balance_p10(6210,r.received,r.matched,r.billed,1,0,false);
 IF x->>'state'<>'calculated' OR (x->>'remaining_credit')::numeric<>r.credit OR (x->>'invoice_due')::numeric<>r.due OR (x->>'applied')::numeric<>r.applied OR (x->>'receipt_pending')::numeric<>r.received-r.matched OR (x->>'remaining_contract_payments')::numeric<>6210-r.received OR (x->>'unbilled')::numeric<>6210-r.billed OR x->>'dispatch_allowed'<>'false' THEN RAISE EXCEPTION 'P10_CALC_MISMATCH';END IF;n:=n+1;
 END LOOP;
 FOR r IN SELECT * FROM (VALUES (1000::numeric,1000::numeric,690::numeric,true),(1000,1001,690,false),(1000,1000,6211,false),(1000,1000,-1,false),(1000,1000,690.001,false),(6211,6211,690,false),(NULL,0,690,false)) f(received,matched,billed,held) LOOP
 x:=petatoe_p0913.contract_local_balance_p10(6210,r.received,r.matched,r.billed,1,0,r.held);
 IF x->>'state'<>'hold' OR x ? 'remaining_credit' THEN RAISE EXCEPTION 'P10_HOLD_MISMATCH';END IF;n:=n+1;
 END LOOP;
 PERFORM set_config('p10.balance.tests',n::text,true);
END $test$;
SELECT set_config('p10.contract.fixture',(select id::text from public.customer_contracts c where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) order by id limit 1),true);
SELECT set_config('request.jwt.claim.sub',(select id::text from public.user_profiles where is_active and role='super_admin' order by id limit 1),true);
SET LOCAL ROLE authenticated;
DO $test$ DECLARE x jsonb; BEGIN
 x:=public.p10_contract_financial_read(current_setting('p10.contract.fixture')::uuid);
 IF x->'local_contract_balance'->>'state'<>'calculated' OR (x->'local_contract_balance'->>'received')::numeric<>(x->>'declared_received')::numeric OR x->>'remote_verified_received' IS NOT NULL OR x->>'allocated_total' IS NOT NULL THEN RAISE EXCEPTION 'P10_READBACK_MISMATCH';END IF;
 PERFORM set_config('p10.balance.live',(x->'local_contract_balance')::text,true);
END $test$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub',(select id::text from public.user_profiles where is_active and role='viewer' order by id limit 1),true);
SET LOCAL ROLE authenticated;
DO $test$ BEGIN BEGIN PERFORM public.p10_contract_financial_read(current_setting('p10.contract.fixture')::uuid);RAISE EXCEPTION 'P10_UNAUTHORIZED_READ';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END $test$;
RESET ROLE;
SELECT current_setting('p10.balance.tests') arithmetic_cases,current_setting('p10.balance.live')::jsonb live,NOT has_function_privilege('authenticated','petatoe_p0913.contract_local_balance_p10(numeric,numeric,numeric,numeric,bigint,bigint,boolean)','EXECUTE') private_denied,NOT has_function_privilege('anon','public.p10_contract_financial_read(uuid)','EXECUTE') anon_denied;

ROLLBACK;
