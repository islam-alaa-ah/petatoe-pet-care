begin;
do $$
declare e public.p10_contract_receipt_evidence%rowtype; p jsonb; v jsonb; actor uuid:='10000000-0000-4000-8000-000000000001'; ck text;
begin
 perform set_config('p10.actor',actor::text,false);
 select * into strict e from public.p10_contract_receipt_evidence order by recorded_at,id limit 1;
 if has_function_privilege('authenticated','public.p10_receipt_runtime_context(uuid,uuid)','EXECUTE') or not has_function_privilege('service_role','public.p10_receipt_runtime_context(uuid,uuid)','EXECUTE') then raise exception 'P10_RUNTIME_GRANT';end if;
 v:=public.p10_receipt_runtime_context(actor,e.id);
 if v->>'ready'<>'false' or v->'plan' is distinct from 'null'::jsonb then raise exception 'P10_RUNTIME_UNLINKED';end if;
 insert into public.daftra_customer_links values(e.customer_id,123,1);
 insert into public.p10_receipt_routes(method,treasury_label,branch_id,treasury_id,remote_method,revision,approved) values(e.method,e.treasury_label,1,2,'bank',1,true);
 v:=public.p10_receipt_runtime_context(actor,e.id);
 p:=v->'plan';
 if v->>'ready'<>'false' or p->>'client_id'<>'123' or p->>'amount'<>(to_char(e.amount,'FM999999999999990.00')) or p->>'notes' not like '%PETATOE-P10:'||e.id::text then raise exception 'P10_RUNTIME_PLAN';end if;
 begin perform public.p10_receipt_runtime_context('10000000-0000-4000-8000-000000000002',e.id);raise exception 'EXPECTED_DENIED';exception when insufficient_privilege then null;end;
 update public.p10_receipt_dispatch_gate set ready=true;
 select conname into strict ck from pg_constraint where conrelid='public.p10_contract_release_gate'::regclass and contype='c' and pg_get_constraintdef(oid) like '%NOT financial_ready%';
 execute format('alter table public.p10_contract_release_gate drop constraint %I',ck);
 update public.p10_contract_release_gate set financial_ready=true;
 -- Owner-approved pooled account: another active contract for this customer is not a hold.
 insert into public.customer_contracts(id,contract_number,customer_id,contract_type,start_date,end_date,contract_value,status,created_by) values(gen_random_uuid(),'CTR-POOL-FIXTURE',e.customer_id,'اشتراك',current_date,current_date+30,200,'نشط',actor);
 v:=public.p10_receipt_runtime_context(actor,e.id);
 if v->>'creditPolicy'<>'customer_pooled' or v->>'reason'='P10_MULTIPLE_CONTRACTS_REVIEW' then raise exception 'P10_POOLED_CUSTOMER_POLICY';end if;
 v:=public.p10_receipt_dispatch_claim(e.id,p);
 if v->>'kind'<>'fresh' then raise exception 'P10_RUNTIME_CLAIM';end if;
 v:=public.p10_receipt_runtime_context(actor,e.id);
 if v->>'state'<>'sent_unknown' or v->'plan' is distinct from p or v->>'claimToken' is null then raise exception 'P10_RUNTIME_COMMITTED';end if;
 update public.p10_receipt_dispatch_gate set ready=false;
 if public.p10_receipt_runtime_context(actor,e.id)->>'ready'<>'false' then raise exception 'P10_RUNTIME_GATE';end if;
 raise notice 'P10_RECEIPT_RUNTIME_CONTEXT_FIXTURE_PASS';
end $$;
rollback;
