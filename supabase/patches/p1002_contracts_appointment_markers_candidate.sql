-- P10.02 contract appointment markers: metadata only; no financial or appointment writes.
begin;
create function public.p10_contract_appointment_markers(p_request_ids uuid[],p_screen text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles p where p.id=auth.uid() and p.is_active)
 or p_screen is null or p_screen not in ('installationRequests','installationSchedule','installationExecution','installationCompletion')
 or public.has_screen_permission(p_screen,'view') is distinct from true then
  raise exception 'P10_MARKER_ACCESS_DENIED' using errcode='42501';
 end if;
 if p_request_ids is null or cardinality(p_request_ids)>200 then raise exception 'P10_MARKER_BATCH_INVALID';end if;
 select coalesce(jsonb_agg(jsonb_build_object('request_id',s.request_id,'contract_number',c.contract_number,'ordinal',s.ordinal,
 'session_count',(select count(*) from public.p10_contract_sessions ss where ss.contract_id=s.contract_id)) order by s.request_id),'[]'::jsonb)
 into result from public.p10_contract_sessions s
 join public.customer_contracts c on c.id=s.contract_id
 join public.installation_requests r on r.id=s.request_id
 where s.request_id=any(p_request_ids) and c.customer_id=r.customer_id
 and public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) is true;
 return result;
end $$;
revoke all on function public.p10_contract_appointment_markers(uuid[],text) from public,anon,authenticated;
grant execute on function public.p10_contract_appointment_markers(uuid[],text) to authenticated;
commit;
