begin;
do $$begin if exists(select 1 from public.role_screen_permissions where screen_key in ('contractsDashboard','contractsNew','contractsList','contractsTemplates','contractsSessions','contractsReceipts','contractsRenewals','contractsSettlements','contractsReports','contractsSettings')) then raise exception 'P10_SCREEN_PERMISSIONS_ROLLBACK_BLOCKED';end if;end$$;
drop function public.p10_contract_calendar_read(text,date,date);
delete from public.app_screens where screen_key in ('contractsDashboard','contractsNew','contractsList','contractsTemplates','contractsSessions','contractsReceipts','contractsRenewals','contractsSettlements','contractsReports','contractsSettings');
commit;
