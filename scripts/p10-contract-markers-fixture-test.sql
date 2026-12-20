do $$
declare req uuid; ordinary uuid; result jsonb; n integer;
begin
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000001',false);
 select request_id into req from public.p10_contract_sessions order by ordinal limit 1;
 select id into ordinary from public.installation_requests where not exists(select 1 from public.p10_contract_sessions s where s.request_id=installation_requests.id) limit 1;
 if has_function_privilege('anon','public.p10_contract_appointment_markers(uuid[],text)','EXECUTE') then raise exception 'P10_MARKER_ANON_GRANT';end if;
 result:=public.p10_contract_appointment_markers(array[req,ordinary],'installationRequests');
 if jsonb_array_length(result)<>1 or result->0->>'request_id'<>req::text or result->0->>'ordinal'<>'1' or result->0->>'session_count'<>'2' or result->0 ? 'customer_id' or result->0 ? 'agreed_value' then raise exception 'P10_MARKER_DATA_WRONG';end if;
 begin perform public.p10_contract_appointment_markers(array[req],'contractsList');raise exception 'EXPECTED_DENIAL';exception when insufficient_privilege then null;end;
 begin perform public.p10_contract_appointment_markers(array_fill(req,array[201]),'installationRequests');raise exception 'EXPECTED_BATCH';exception when others then if sqlerrm<>'P10_MARKER_BATCH_INVALID' then raise;end if;end;
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000002',false);
 begin perform public.p10_contract_appointment_markers(array[req],'installationRequests');raise exception 'EXPECTED_DENIAL';exception when insufficient_privilege then null;end;
 perform set_config('p10.allow_scoped_view','yes',false);
 perform set_config('p10.allowed_team','',false);
 if public.p10_contract_appointment_markers(array[req],'installationExecution')<>'[]'::jsonb then raise exception 'P10_MARKER_SCOPE_LEAK';end if;
 perform set_config('p10.allowed_team','60000000-0000-4000-8000-000000000001',false);
 if jsonb_array_length(public.p10_contract_appointment_markers(array[req],'installationExecution'))<>1 then raise exception 'P10_MARKER_SCOPE_WRONG';end if;
 raise notice 'P10_APPOINTMENT_MARKERS_FIXTURE_PASS';
end $$;
