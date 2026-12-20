begin;
do $$begin if exists(select 1 from public.p10_contract_changes) or exists(select 1 from public.p10_contract_due_plan) or exists(select 1 from public.p10_contract_renewals) then raise exception 'P10_LIFECYCLE_ROLLBACK_BLOCKED';end if;end$$;
drop function public.p10_contract_change(uuid,uuid,text,jsonb);
drop function public.p10_contract_detail(uuid);
drop function public.p10_session_unstarted(uuid);
drop table public.p10_contract_renewals,public.p10_contract_due_plan,public.p10_contract_changes;
commit;
