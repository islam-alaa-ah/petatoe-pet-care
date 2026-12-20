begin;
do $$begin if exists(select 1 from public.p10_contract_changes where kind='value_amended') then raise exception 'P10_VALUE_AMEND_ROLLBACK_BLOCKED';end if;end$$;
drop function public.p10_contract_value_amend(uuid,uuid,jsonb);
drop function public.p10_contract_value_amend_read(uuid);
drop function public.p10_value_amend_eligible(uuid);
drop table public.p10_value_amend_gate;
commit;
