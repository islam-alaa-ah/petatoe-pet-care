begin;
create or replace function public.p10_contract_scoped_overview_p0932c(p_screen text) returns jsonb language plpgsql stable security definer set search_path='' as $f$
declare a uuid:=auth.uid(); out_rows jsonb;
begin
 if p_screen not in ('contractsDashboard','contractsList','contractsReports','contractsTemplates') or petatoe_p0913.actor_screen_p0932c(a,p_screen,'view') is not true then raise exception 'P10_SCOPED_VIEW_DENIED' using errcode='42501'; end if;
 if p_screen='contractsTemplates' then
 return jsonb_build_object('templates',coalesce((select jsonb_agg(to_jsonb(t) order by t.updated_at desc) from (select id,name,duration_days,revision,sessions,archived,updated_at from public.p10_contract_templates where not archived order by updated_at desc limit 200)t),'[]'::jsonb));
 end if;
 with allowed as (
 select c.id,c.contract_number,c.contract_type,c.start_date,c.end_date,c.contract_value,c.status,c.created_at,
 (select count(*) from public.p10_contract_sessions s where s.contract_id=c.id) session_count,
 (select count(*) from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where s.contract_id=c.id and r.status='مكتمل') completed_count
 from public.customer_contracts c
 where exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id)
 and not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id and petatoe_p0913.actor_visit_scope_p0932c(a,s.request_id,array(select v.id from public.installation_execution_visits v where v.installation_request_id=s.request_id)) is not true)
 )
 select jsonb_build_object('contracts',coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc) from (select * from allowed order by created_at desc limit 200)x),'[]'::jsonb),'counts',(select jsonb_build_object('contracts',count(*),'sessions',coalesce(sum(session_count),0),'completed',coalesce(sum(completed_count),0),'contracted_value',coalesce(sum(contract_value),0)) from allowed)) into out_rows;
 return out_rows;
end $f$;
revoke all on function public.p10_contract_scoped_overview_p0932c(text) from public,anon,authenticated,service_role;
grant execute on function public.p10_contract_scoped_overview_p0932c(text) to authenticated;
commit;