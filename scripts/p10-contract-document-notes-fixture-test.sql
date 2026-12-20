begin;
do $$
declare cid uuid; s public.p10_contract_sessions%rowtype; c public.customer_contracts%rowtype; snap jsonb; plan jsonb; normal jsonb; other uuid:=gen_random_uuid(); issue uuid:=gen_random_uuid(); actor uuid:='10000000-0000-4000-8000-000000000001'; known jsonb; n integer;
begin
 perform set_config('p10.actor',actor::text,false);
 select approved_contract_id into strict cid from public.p10_contract_drafts where id='70000000-0000-4000-8000-000000000001';
 select * into strict c from public.customer_contracts where id=cid;
 select * into strict s from public.p10_contract_sessions where contract_id=cid and ordinal=1;
 select count(*) into n from public.p10_contract_sessions where contract_id=cid;
 snap:=jsonb_build_object('customerId',c.customer_id,'gross',s.agreed_value::text,'collected','0','outstanding',s.agreed_value::text,'paymentEvents','[]'::jsonb);
 plan:=petatoe_p0913.build_collection_plan(issue,s.request_id,s.initial_visit_id,array[s.initial_visit_id],snap,repeat('a',64));
 if plan#>'{intent,contractSession}' is distinct from jsonb_build_object('contractNumber',c.contract_number,'ordinal',s.ordinal,'sessionCount',n) then raise exception 'P10_DESCRIPTION_CONTEXT_WRONG';end if;
 normal:=petatoe_p0913.build_collection_plan(issue,other,other,array[other],snap,repeat('a',64));
 if normal is distinct from petatoe_p0913.p10_collection_plan_original(issue,other,other,array[other],snap,repeat('a',64)) then raise exception 'P10_ORDINARY_PLAN_CHANGED';end if;
 begin perform petatoe_p0913.build_collection_plan(issue,s.request_id,other,array[other],snap,repeat('a',64));raise exception 'EXPECTED_VISIT';exception when others then if sqlerrm<>'P10_CONTRACT_SESSION_REFERENCE_HOLD' then raise;end if;end;
 begin perform petatoe_p0913.build_collection_plan(issue,s.request_id,s.initial_visit_id,array[s.initial_visit_id],snap||jsonb_build_object('collected','1','paymentEvents','[{}]'::jsonb),repeat('a',64));raise exception 'EXPECTED_CREDIT';exception when others then if sqlerrm<>'P10_CONTRACT_SESSION_REFERENCE_HOLD' then raise;end if;end;
 insert into public.daftra_p0906_operation_ledger(remote_id,state,plan) values(101,'complete',plan),(102,'complete',normal);
 known:=public.daftra_p0930_known_customer_documents(actor,issue,1);
 if not exists(select 1 from jsonb_array_elements(known->'invoices') x where x->>'id'='101' and x->'contractSession'=plan#>'{intent,contractSession}') or not exists(select 1 from jsonb_array_elements(known->'invoices') x where x->>'id'='102' and not (x?'contractSession')) then raise exception 'P10_KNOWN_DESCRIPTION_WRONG';end if;
 if has_function_privilege('service_role','public.p10_known_customer_documents_original(uuid,uuid,bigint)','EXECUTE') or has_function_privilege('authenticated','public.daftra_p0930_known_customer_documents(uuid,uuid,bigint)','EXECUTE') or has_function_privilege('service_role','petatoe_p0913.build_collection_plan(uuid,uuid,uuid,uuid[],jsonb,text)','EXECUTE') then raise exception 'P10_DESCRIPTION_GRANT';end if;
 raise notice 'P10_CONTRACT_DOCUMENT_NOTES_SQL_FIXTURE_PASS';
end $$;
rollback;
