begin;
do $$begin if exists(select 1 from public.p10_contract_operational_commands) or exists(select 1 from public.p10_contract_operational_holds) then raise exception 'P10_OPERATIONAL_ROLLBACK_BLOCKED';end if;end$$;
drop function public.p10_contract_operational_submit(uuid,uuid,text,jsonb);
drop function public.p10_contract_operational_read(uuid);
drop trigger p10_guard_held_visit on public.installation_execution_visits;
drop trigger p10_guard_held_request on public.installation_requests;
drop function public.p10_guard_held_appointment();
drop table public.p10_contract_operational_commands,public.p10_contract_operational_holds,public.p10_contract_operational_gate;
commit;
