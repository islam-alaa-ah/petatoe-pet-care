begin;
do $$
declare result jsonb; actor uuid:='10000000-0000-4000-8000-000000000001'; n integer;
begin
 perform set_config('p10.actor',actor::text,false);
 if (select count(*) from public.app_screens where screen_key in ('contractsDashboard','contractsNew','contractsList','contractsTemplates','contractsSessions','contractsReceipts','contractsRenewals','contractsSettlements','contractsReports','contractsSettings'))<>10 or exists(select 1 from public.role_screen_permissions) then raise exception 'P10_SCREEN_REGISTRATION_WRONG';end if;
 if has_function_privilege('anon','public.p10_contract_calendar_read(text,date,date)','EXECUTE') then raise exception 'P10_CALENDAR_GRANT';end if;
 result:=public.p10_contract_calendar_read('contractsSessions','2027-01-01','2027-01-31');
 if result->>'complete'<>'true' or jsonb_array_length(result->'rows')<2 or exists(select 1 from jsonb_array_elements(result->'rows') x where x->>'kind'<>'contract' or x?'agreed_value' or x?'customer_id' or x?'amount_collected') then raise exception 'P10_CALENDAR_SCOPE_WRONG';end if;
 begin perform public.p10_contract_calendar_read('contractsSessions','2027-01-01','2027-04-01');raise exception 'EXPECTED_RANGE';exception when others then if sqlerrm<>'P10_CALENDAR_RANGE' then raise;end if;end;
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000002',false);
 begin perform public.p10_contract_calendar_read('contractsSessions','2027-01-01','2027-01-31');raise exception 'EXPECTED_DENIAL';exception when insufficient_privilege then null;end;
 perform set_config('p10.allow_contract_calendar','yes',false);
 perform set_config('p10.allow_scoped_view','yes',false);
 perform set_config('p10.allowed_team','',false);
 result:=public.p10_contract_calendar_read('contractsSessions','2027-01-01','2027-01-31');
 if result->'rows'<>'[]'::jsonb then raise exception 'P10_CALENDAR_SCOPE_LEAK';end if;
 perform set_config('p10.allowed_team','60000000-0000-4000-8000-000000000001',false);
 result:=public.p10_contract_calendar_read('contractsSessions','2027-01-01','2027-01-31');
 if jsonb_array_length(result->'rows')<2 then raise exception 'P10_CALENDAR_SCOPED_READ_WRONG';end if;
 begin perform public.p10_contract_calendar_read('contractsNew','2027-01-01','2027-01-31');raise exception 'EXPECTED_WIZARD_DENIAL';exception when insufficient_privilege then null;end;
 begin perform public.p10_contract_workspace();raise exception 'EXPECTED_ADMIN_DENIAL';exception when insufficient_privilege then null;end;
 raise notice 'P10_CALENDAR_PERMISSIONS_FIXTURE_PASS';
end $$;
rollback;
