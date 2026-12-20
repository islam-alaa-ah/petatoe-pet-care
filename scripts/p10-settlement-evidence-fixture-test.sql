begin;
do $$
declare cid uuid;r jsonb;s public.p10_contract_sessions%rowtype;declared numeric;
begin
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000001',false);
 select approved_contract_id into cid from public.p10_contract_drafts where id='70000000-0000-4000-8000-000000000001';
 select coalesce(sum(amount),0) into declared from public.p10_contract_receipt_evidence where contract_id=cid;
 r:=public.p10_contract_settlement_evidence(cid);
 if (r->>'declared_received')::numeric<>declared or (r->>'unsent_amount')::numeric<>declared or r->>'financial_state'<>'review_required' or r->'refund_due' is distinct from 'null'::jsonb or r->>'refund_allowed'<>'false' or r->>'allocation_allowed'<>'false' or (r->>'future_agreed_value')::numeric+(r->>'protected_agreed_value')::numeric<>(r->>'session_total')::numeric then raise exception 'P10_SETTLEMENT_EVIDENCE_WRONG';end if;
 select * into strict s from public.p10_contract_sessions where contract_id=cid and ordinal=1;
 insert into public.daftra_invoice_issue_requests(request_id,snapshot) select r.id,'{}' from public.installation_requests r where not exists(select 1 from public.p10_contract_sessions x where x.request_id=r.id) limit 1;
 if public.p10_contract_settlement_evidence(cid)->>'issue_history_count'<>r->>'issue_history_count' then raise exception 'P10_SETTLEMENT_SCOPE_LEAK';end if;
 if has_function_privilege('anon','public.p10_contract_settlement_evidence(uuid)','EXECUTE') then raise exception 'P10_SETTLEMENT_GRANT';end if;
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000002',false);
 begin perform public.p10_contract_settlement_evidence(cid);raise exception 'EXPECTED_DENIAL';exception when insufficient_privilege then null;end;
 raise notice 'P10_SETTLEMENT_EVIDENCE_FIXTURE_PASS';
end $$;
rollback;
