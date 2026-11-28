CREATE OR REPLACE FUNCTION public.get_installation_schedule_global()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_result jsonb;
  v_unrestricted_scope boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;

  if not public.has_screen_permission('installationSchedule','view') then
    raise exception 'Missing installation schedule view permission' using errcode='42501';
  end if;

  -- Exactly the universal-true branches of the captured scope helper.
  -- Viewer/own/selected/unknown cases keep the original per-request helper.
  v_unrestricted_scope :=
    public.current_user_role()='super_admin'
    or (public.current_user_role()<>'viewer'
        and public.current_installation_data_access_mode()='all');

  with scoped_requests as materialized (
    select r.id, r.request_number, r.customer_order_number, r.customer_id,
      r.representative_id, r.scheduled_date, r.scheduled_time, r.time_slot,
      r.status, r.priority, r.technician_id, r.assigned_technician_name,
      r.installation_team_id, r.installation_address,
      r.total_services_count, r.total_services_amount, r.assignment_notes,
      case when v_unrestricted_scope then true else
        public.can_access_installation_request_scope(r.representative_id,r.installation_team_id)
      end as can_operate
    from public.installation_requests r
    where coalesce(r.status,'') not in ('ملغي','ملغاة')
  ), items as materialized (
    select jsonb_build_object(
      'id',r.id,
      'request_number',r.request_number,
      'customer_order_number',coalesce(r.customer_order_number,''),
      'customer_name',case when r.can_operate then coalesce(c.customer_name,'') else '' end,
      'customer_phone',case when r.can_operate then coalesce(c.phone,'') else '' end,
      'customer_masked',not r.can_operate,
      'representative_id',r.representative_id,
      'representative_name',coalesce(rep.full_name,''),
      'scheduled_date',r.scheduled_date,
      'scheduled_time',r.scheduled_time,
      'time_slot',coalesce(r.time_slot,''),
      'status',coalesce(r.status,'بانتظار المراجعة'),
      'priority',coalesce(r.priority,'عادية'),
      'technician_id',r.technician_id,
      'technician_name',coalesce(r.assigned_technician_name,tech.full_name,''),
      'technician_status',coalesce(tech.status,''),
      'team_id',r.installation_team_id,
      'team_name',coalesce(team.name,''),
      'installation_address',coalesce(r.installation_address,''),
      'total_services_count',coalesce(r.total_services_count,0),
      'total_services_amount',coalesce(r.total_services_amount,0),
      'assignment_notes',coalesce(r.assignment_notes,''),
      'can_operate',r.can_operate,
      'services',coalesce(s.services,'[]'::jsonb)
    ) item
    from scoped_requests r
    left join public.customers c on c.id=r.customer_id
    left join public.sales_representatives rep on rep.id=r.representative_id
    left join public.installation_technicians tech on tech.id=r.technician_id
    left join public.installation_teams team on team.id=r.installation_team_id
    left join lateral (
      select jsonb_agg(jsonb_build_object(
        'id',rs.id,
        'name',coalesce(st.name,'خدمة'),
        'quantity',coalesce(rs.quantity,0),
        'unit_price',coalesce(rs.unit_price,0),
        'line_total',coalesce(rs.line_total,0)
      ) order by rs.id) services
      from public.installation_request_services rs
      left join public.installation_service_types st on st.id=rs.service_type_id
      where rs.installation_request_id=r.id
    ) s on true
  )
  select coalesce(jsonb_agg(item order by
    item->>'scheduled_date' nulls last,
    item->>'scheduled_time' nulls last,
    item->>'request_number'
  ),'[]'::jsonb) into v_result from items;

  return v_result;
end;
$function$
;
