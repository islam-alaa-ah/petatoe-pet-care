-- Candidate only. Register screens without granting any new role permissions.
begin;
insert into public.app_screens(screen_key,screen_name,group_name,display_order,is_active) values
('contractsDashboard','لوحة تحكم العقود','العقود والاشتراكات',2000,true),
('contractsNew','إنشاء عقد جديد','العقود والاشتراكات',2001,true),
('contractsList','إدارة العقود','العقود والاشتراكات',2002,true),
('contractsTemplates','قوالب العقود والباقات','العقود والاشتراكات',2003,true),
('contractsSessions','متابعة الجلسات','العقود والاشتراكات',2004,true),
('contractsReceipts','التحصيل والاستحقاقات','العقود والاشتراكات',2005,true),
('contractsRenewals','تجديد العقود','العقود والاشتراكات',2006,true),
('contractsSettlements','الإلغاءات والتسويات','العقود والاشتراكات',2007,true),
('contractsReports','تقارير العقود','العقود والاشتراكات',2008,true),
('contractsSettings','إعدادات العقود','العقود والاشتراكات',2009,true);
-- Metadata-only calendar. Scope is the existing appointment scope, never the entire customer account.
create function public.p10_contract_calendar_read(p_screen text,p_from date,p_to date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb; is_admin boolean; total_count bigint;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles p where p.id=auth.uid() and p.is_active)
 or p_screen is null or p_screen not in ('contractsNew','contractsSessions')
 or public.has_screen_permission(p_screen,'view') is distinct from true then raise exception 'P10_CALENDAR_DENIED' using errcode='42501';end if;
 is_admin:=public.current_user_role()='super_admin'::public.app_role;
 if p_screen='contractsNew' and not is_admin then raise exception 'P10_CALENDAR_DENIED' using errcode='42501';end if;
 if not is_admin and public.has_screen_permission('installationSchedule','view') is distinct from true and public.has_screen_permission('installationExecution','view') is distinct from true then raise exception 'P10_CALENDAR_DENIED' using errcode='42501';end if;
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>41 then raise exception 'P10_CALENDAR_RANGE';end if;
 with rows as (
 select v.id,v.scheduled_date as day,v.scheduled_time as slot,v.installation_team_id as team_id,t.name as team_name,
 a.appointment_car_id as car_id,ca.name as car_name,v.status,
 case when s.id is null then 'ordinary' else 'contract' end as kind,
 c.contract_number,s.ordinal,coalesce(oh.state,'none') as hold
 from public.installation_execution_visits v
 join public.installation_requests r on r.id=v.installation_request_id
 join public.installation_teams t on t.id=v.installation_team_id
 left join lateral public.installation_team_assignment_at(v.installation_team_id,v.scheduled_date) a on true
 left join public.appointment_cars ca on ca.id=a.appointment_car_id
 left join public.p10_contract_sessions s on s.request_id=r.id
 left join public.customer_contracts c on c.id=s.contract_id
 left join public.p10_contract_operational_holds oh on oh.contract_id=s.contract_id and s.request_id=any(oh.request_ids)
 where v.scheduled_date between p_from and p_to and v.scheduled_time is not null
 and public.can_access_installation_request_scope(r.representative_id,v.installation_team_id) is true
 and (s.id is not null or (p_screen='contractsNew' and v.status in ('بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد')))
 ), limited as (select * from rows order by day,slot,team_id,id limit 1500)
 select jsonb_build_object('from',p_from,'to',p_to,'total',(select count(*) from rows),
 'complete',(select count(*) from rows)<=1500,'rows',coalesce((select jsonb_agg(to_jsonb(l) order by l.day,l.slot,l.team_id,l.id) from limited l),'[]'::jsonb)) into result;
 return result;
end $$;
revoke all on function public.p10_contract_calendar_read(text,date,date) from public,anon,authenticated,service_role;
grant execute on function public.p10_contract_calendar_read(text,date,date) to authenticated;
commit;
