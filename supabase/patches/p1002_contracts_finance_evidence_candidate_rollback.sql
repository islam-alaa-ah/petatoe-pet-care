begin;
do $$begin if exists(select 1 from public.p10_contract_finance_commands) or exists(select 1 from public.p10_contract_receipt_evidence) or exists(select 1 from public.p10_contract_settlement_reviews) then raise exception 'P10_FINANCE_ROLLBACK_BLOCKED';end if;end$$;
drop function public.p10_contract_financial_submit(uuid,uuid,text,jsonb);
drop function public.p10_contract_financial_read(uuid);
drop table public.p10_contract_finance_commands,public.p10_contract_settlement_reviews,public.p10_contract_receipt_evidence,public.p10_contract_capture_gate;
commit;
