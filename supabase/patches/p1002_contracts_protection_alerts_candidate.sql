-- P10.02 candidate; no financial activation or writes to Daftra.
begin;
-- Preserve the original P09 function for ordinary appointments, but remove its service RPC entry.
alter function public.daftra_p0928_later_collection_port(uuid,uuid,bigint,text,jsonb) rename to p10_p0928_later_collection_internal;
revoke all on function public.p10_p0928_later_collection_internal(uuid,uuid,bigint,text,jsonb) from public,anon,authenticated,service_role;
create function public.daftra_p0928_later_collection_port(p_actor uuid,p_issue uuid,p_revision bigint,p_action text,p_payload jsonb default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare is_contract boolean; result jsonb;
begin
 if not exists(select 1 from public.user_profiles p where p.id=p_actor and p.is_active and p.role='super_admin') then raise exception 'P0928_LATER_DENIED' using errcode='42501';end if;
 select exists(select 1 from public.daftra_invoice_issue_requests q join public.p10_contract_sessions s on s.request_id=q.request_id where q.id=p_issue) into is_contract;
 if is_contract and (p_action is distinct from 'status' or p_payload is not null) then raise exception 'P10_CONTRACT_LATER_COLLECTION_FORBIDDEN' using errcode='23514';end if;
 result:=public.p10_p0928_later_collection_internal(p_actor,p_issue,p_revision,p_action,p_payload);
 if is_contract then return jsonb_set(result,'{canSend}','false'::jsonb,true);end if;
 return result;
end $$;
revoke all on function public.daftra_p0928_later_collection_port(uuid,uuid,bigint,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.daftra_p0928_later_collection_port(uuid,uuid,bigint,text,jsonb) to service_role;
-- Defence in depth at the old receipt ledger, including callers bound to the old function OID.
create function public.p10_guard_later_collection_ledger() returns trigger language plpgsql security definer set search_path='' as $$
declare old_issue uuid;
begin
 if tg_op='UPDATE' then old_issue:=old.issue;end if;
 if exists(select 1 from public.daftra_invoice_issue_requests q join public.p10_contract_sessions s on s.request_id=q.request_id where q.id in (new.issue,old_issue)) then raise exception 'P10_CONTRACT_LATER_COLLECTION_FORBIDDEN' using errcode='23514';end if;
 return new;
end $$;
revoke all on function public.p10_guard_later_collection_ledger() from public,anon,authenticated,service_role;
create trigger p10_guard_later_collection_ledger before insert or update on petatoe_p0913.later_collection_receipts for each row execute function public.p10_guard_later_collection_ledger();

-- Schedule-only amendment: preserve service, price, receipt and invoice history.
create table public.p10_contract_schedule_amendments(
 operation_id uuid primary key,contract_id uuid not null references public.customer_contracts(id) on delete restrict,
 review_id uuid not null unique references public.p10_contract_settlement_reviews(id) on delete restrict,
 actor_id uuid not null references auth.users(id),input jsonb not null,result jsonb not null,created_at timestamptz not null default now()
);
alter table public.p10_contract_schedule_amendments enable row level security;
revoke all on public.p10_contract_schedule_amendments from public,anon,authenticated,service_role;
create function public.p10_contract_schedule_amend(p_op uuid,p_contract uuid,p_input jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare prior public.p10_contract_schedule_amendments%rowtype; c public.customer_contracts%rowtype; rev public.p10_contract_settlement_reviews%rowtype; detail_now jsonb; item jsonb; rows jsonb; result jsonb; child jsonb; changed jsonb:='[]'::jsonb; seen uuid[]:='{}'; sid uuid;
begin
 perform public.p10_assert_admin();
 if public.has_screen_permission('contractsSettlements','edit') is distinct from true or public.has_screen_permission('installationSchedule','edit') is distinct from true then raise exception 'P10_AMEND_DENIED' using errcode='42501';end if;
 if p_op is null or p_contract is null or jsonb_typeof(p_input) is distinct from 'object' or octet_length(p_input::text)>64000 or p_input-'review_id'-'rows'<>'{}'::jsonb then raise exception 'P10_AMEND_INPUT';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_AMEND:'||p_op::text,0));
 select * into prior from public.p10_contract_schedule_amendments where operation_id=p_op;
 if found then
  if prior.actor_id<>auth.uid() or prior.contract_id<>p_contract or prior.input<>p_input then raise exception 'P10_AMEND_REPLAY_CONFLICT';end if;
  return prior.result;
 end if;
 if not exists(select 1 from public.p10_contract_operational_gate where singleton and ready) or not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready) then raise exception 'P10_OPERATIONAL_RELEASE_HOLD';end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or c.status<>'نشط' or exists(select 1 from public.p10_contract_operational_holds where contract_id=c.id) then raise exception 'P10_CONTRACT_STATE_HOLD';end if;
 select * into rev from public.p10_contract_settlement_reviews where id=(p_input->>'review_id')::uuid and contract_id=c.id and kind='amend' and withdrawn_at is null and resolved_at is null for update;
 if not found then raise exception 'P10_AMEND_REVIEW_REQUIRED';end if;
 rows:=p_input->'rows';
 if jsonb_typeof(rows) is distinct from 'array' or jsonb_array_length(rows) not between 1 and 60 then raise exception 'P10_AMEND_INPUT';end if;
 perform 1 from public.installation_requests r join public.p10_contract_sessions s on s.request_id=r.id where s.contract_id=c.id order by r.id for update of r;
 perform 1 from public.installation_execution_visits v join public.p10_contract_sessions s on s.request_id=v.installation_request_id where s.contract_id=c.id order by v.id for update of v;
 detail_now:=public.p10_contract_detail(c.id);
 if detail_now->'sessions' is distinct from rev.snapshot->'sessions' or detail_now->'contract' is distinct from rev.snapshot->'contract' or detail_now->'invoices' is distinct from rev.snapshot->'invoices' or detail_now->'due_plan' is distinct from rev.snapshot->'due_plan' then raise exception 'P10_REVIEW_SNAPSHOT_STALE';end if;
 for item in select value from jsonb_array_elements(rows) loop
  if jsonb_typeof(item) is distinct from 'object' or item-'session_id'-'date'-'time'-'team_id'-'car_id'<>'{}'::jsonb then raise exception 'P10_AMEND_INPUT';end if;
  sid:=(item->>'session_id')::uuid;
  if sid is null or sid=any(seen) then raise exception 'P10_AMEND_DUPLICATE_SESSION';end if;
  seen:=array_append(seen,sid);
  child:=public.p10_contract_change(gen_random_uuid(),c.id,'reschedule',item);
  if child->>'state' is distinct from 'rescheduled' then raise exception 'P10_AMEND_READBACK';end if;
  changed:=changed||jsonb_build_array(child);
 end loop;
 update public.p10_contract_settlement_reviews set resolved_at=now(),resolved_by=auth.uid(),resolution='schedule_amended' where id=rev.id;
 result:=jsonb_build_object('state','schedule_amended','session_count',cardinality(seen),'changes',changed,'financial_changes',false);
 insert into public.p10_contract_schedule_amendments(operation_id,contract_id,review_id,actor_id,input,result) values(p_op,c.id,rev.id,auth.uid(),p_input,result);
 return result;
end $$;
revoke all on function public.p10_contract_schedule_amend(uuid,uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.p10_contract_schedule_amend(uuid,uuid,jsonb) to authenticated;

-- Dashboard alerts are current read-only observations, not proof of debt or notification delivery.
create function public.p10_contract_alerts(p_days integer default 14) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare today date:=(now() at time zone 'Asia/Riyadh')::date; result jsonb;
begin
 perform public.p10_assert_admin();
 if public.has_screen_permission('contractsDashboard','view') is distinct from true then raise exception 'P10_ALERTS_DENIED' using errcode='42501';end if;
 if p_days is null or p_days not between 1 and 90 then raise exception 'P10_ALERT_HORIZON';end if;
 with candidates as (
  select c.id,c.contract_number,c.end_date as alert_date,'expiring'::text as kind,c.id::text as ref
  from public.customer_contracts c where c.status='نشط' and c.end_date between today and today+p_days and exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id)
  union all
  select c.id,c.contract_number,d.due_date,'planned_due',d.ordinal::text from public.p10_contract_due_plan d join public.customer_contracts c on c.id=d.contract_id where c.status='نشط' and d.due_date<=today+p_days
  union all
  select c.id,c.contract_number,r.received_date,case when x.state='sent_unknown' then 'receipt_unknown' else 'receipt_not_dispatched' end,r.id::text from public.p10_contract_receipt_evidence r join public.customer_contracts c on c.id=r.contract_id left join public.p10_receipt_dispatch x on x.receipt_id=r.id where x.state is distinct from 'verified'
  union all
  select c.id,c.contract_number,(r.created_at at time zone 'Asia/Riyadh')::date,'open_review',r.id::text from public.p10_contract_settlement_reviews r join public.customer_contracts c on c.id=r.contract_id where r.withdrawn_at is null and r.resolved_at is null
  union all
  select c.id,c.contract_number,r.scheduled_date,'missed_unstarted',s.id::text from public.p10_contract_sessions s join public.customer_contracts c on c.id=s.contract_id join public.installation_requests r on r.id=s.request_id where c.status='نشط' and r.scheduled_date<today and not exists(select 1 from public.p10_contract_operational_holds h where h.contract_id=c.id and s.request_id=any(h.request_ids)) and public.p10_session_unstarted(r.id)
 ), limited as (select * from candidates order by alert_date,kind,id,ref limit 200)
 select jsonb_build_object('as_of',today,'horizon_days',p_days,'total',(select count(*) from candidates),
 'alerts',coalesce((select jsonb_agg(to_jsonb(l) order by l.alert_date,l.kind,l.id,l.ref) from limited l),'[]'::jsonb)) into result;
 return result;
end $$;
revoke all on function public.p10_contract_alerts(integer) from public,anon,authenticated,service_role;
grant execute on function public.p10_contract_alerts(integer) to authenticated;
commit;
