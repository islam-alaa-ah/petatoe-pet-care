-- Only before activation / no saved data. Never delete live contracts or bookings.
begin;
do $$ begin
 if exists(select 1 from public.p10_contract_drafts) or exists(select 1 from public.p10_contract_sessions) or exists(select 1 from public.p10_contract_events) then
 raise exception 'P10_ROLLBACK_BLOCKED_DATA_EXISTS';
 end if;
end $$;
drop function public.p10_contract_approve(uuid,bigint);
drop function public.p10_read_appointment_animals(uuid);
drop function public.p10_normalize_animals(jsonb);
drop function public.p10_contract_catalog();
drop function public.p10_contract_workspace();
drop function public.p10_contract_save_draft(uuid,bigint,jsonb);
drop function public.p10_assert_admin();
drop table public.p10_contract_events,public.p10_contract_sessions,public.p10_contract_drafts,public.p10_contract_release_gate;
commit;
