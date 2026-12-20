-- Disable only before any approved contract relies on this guard.
begin;
do $$begin
 if exists(select 1 from public.p10_contract_sessions) then raise exception 'P10_SLOT_ROLLBACK_BLOCKED';end if;
end$$;
update public.p10_contract_release_gate set booking_ready=false;
drop trigger p10_guard_visit_slot on public.installation_execution_visits;
drop trigger p10_guard_request_slot on public.installation_requests;
drop function public.p10_guard_shared_slot();
drop index public.p10_active_visit_team_slot_unique;
commit;
