-- P10 candidate only. Reuse P09.28 zero-receipt invoice; never enable financial gate here.
begin;
create table public.p10_session_invoice_gate(singleton boolean primary key default true check(singleton),ready boolean not null default false);
insert into public.p10_session_invoice_gate values(true,false);
alter table public.p10_session_invoice_gate enable row level security;
revoke all on public.p10_session_invoice_gate from public,anon,authenticated,service_role;
create function public.p10_contract_confirmation_policy(p_request uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s public.p10_contract_sessions%rowtype; ready boolean;
begin
 if auth.uid() is null or not exists(select 1 from public.user_profiles p where p.id=auth.uid() and p.is_active)
 or public.has_screen_permission('installationCompletion','view') is distinct from true
 or public.has_screen_permission('installationCompletion','edit') is distinct from true
 or not exists(select 1 from public.installation_requests r where r.id=p_request and public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) is true)
 then raise exception 'P10_CONFIRMATION_SCOPE_DENIED' using errcode='42501';end if;
 select * into s from public.p10_contract_sessions where request_id=p_request;
 if not found then return jsonb_build_object('request_id',p_request,'kind','ordinary');end if;
 ready:=exists(select 1 from public.p10_session_invoice_gate g where g.singleton and g.ready)
 and exists(select 1 from public.p10_contract_release_gate g where g.singleton and g.financial_ready)
 and not exists(select 1 from public.p10_contract_operational_holds h where h.contract_id=s.contract_id and s.request_id=any(h.request_ids))
 and exists(select 1 from public.customer_contracts c where c.id=s.contract_id and c.status='نشط');
 return jsonb_build_object('request_id',p_request,'kind','contract_credit','invoice_ready',ready,'agreed_value',to_char(s.agreed_value,'FM999999999999990.00'),'contract_number',(select c.contract_number from public.customer_contracts c where c.id=s.contract_id),'ordinal',s.ordinal);
end $$;
revoke all on function public.p10_contract_confirmation_policy(uuid) from public,anon,authenticated,service_role;
grant execute on function public.p10_contract_confirmation_policy(uuid) to authenticated;
-- Protect the existing collection tables, including callers that do not use the new UI.
create function public.p10_guard_session_collection() returns trigger language plpgsql security definer set search_path='' as $$
declare j jsonb:=to_jsonb(new); rid uuid; previous_id uuid; amt numeric;
begin
 if tg_table_name='installation_request_collection' then
  rid:=new.installation_request_id;
  if tg_op='UPDATE' then previous_id:=old.installation_request_id;end if;
 elsif tg_table_name in ('installation_collection_events','installation_collection_receipt_evidence') then
  rid:=new.request_id;
  if tg_op='UPDATE' then previous_id:=old.request_id;end if;
 else raise exception 'P10_COLLECTION_GUARD_TABLE';end if;
 if not exists(select 1 from public.p10_contract_sessions s where s.request_id in (rid,previous_id)) then return new;end if;
 if previous_id is not null and previous_id<>rid then raise exception 'P10_CONTRACT_COLLECTION_RELINK' using errcode='23514';end if;
 if tg_table_name='installation_collection_receipt_evidence' then raise exception 'P10_CONTRACT_COLLECTION_FORBIDDEN' using errcode='23514';end if;
 if tg_table_name='installation_collection_events' then
  if coalesce((j->>'new_amount')::numeric,0)<>0 or coalesce((j->>'old_amount')::numeric,0)<>0 or nullif(trim(j->>'new_method'),'') is not null
  then raise exception 'P10_CONTRACT_COLLECTION_FORBIDDEN' using errcode='23514';end if;
 else
  amt:=coalesce((j->>'amount_collected')::numeric,0);
  if amt<>0 or nullif(trim(j->>'payment_method'),'') is not null or nullif(trim(j->>'collection_reference'),'') is not null
   or coalesce(j->>'collection_status','غير محصل')<>'غير محصل' then raise exception 'P10_CONTRACT_COLLECTION_FORBIDDEN' using errcode='23514';end if;
 end if;
 return new;
end $$;
revoke all on function public.p10_guard_session_collection() from public,anon,authenticated,service_role;
create trigger p10_guard_session_collection before insert or update on public.installation_request_collection for each row execute function public.p10_guard_session_collection();
create trigger p10_guard_session_collection_event before insert or update on public.installation_collection_events for each row execute function public.p10_guard_session_collection();
create trigger p10_guard_session_receipt before insert or update on public.installation_collection_receipt_evidence for each row execute function public.p10_guard_session_collection();
-- Candidate gate: existing queue remains the only invoice issuance route for a contract session.
create function public.p10_guard_session_invoice_queue() returns trigger language plpgsql security definer set search_path='' as $$
declare s public.p10_contract_sessions%rowtype;
begin
 select * into s from public.p10_contract_sessions where request_id=new.request_id;
 if not found then return new;end if;
 if not exists(select 1 from public.p10_session_invoice_gate g where g.singleton and g.ready)
 or not exists(select 1 from public.p10_contract_release_gate g where g.singleton and g.financial_ready)
 or exists(select 1 from public.p10_contract_operational_holds h where h.contract_id=s.contract_id and s.request_id=any(h.request_ids))
 or not exists(select 1 from public.customer_contracts c where c.id=s.contract_id and c.status='نشط')
 then raise exception 'P10_SESSION_INVOICE_RELEASE_HOLD' using errcode='23514';end if;
 if new.anchor_visit_id is distinct from s.initial_visit_id or new.visit_ids is distinct from array[s.initial_visit_id]
 or new.snapshot->>'roundingContract' is distinct from 'EXPANDED_COLLECTION_V4'
 or new.snapshot->'receipts' is distinct from '[]'::jsonb
 or (new.snapshot->>'cumulativeCollectionInformational')::numeric is distinct from 0::numeric
 or (new.snapshot->>'gross')::numeric is distinct from s.agreed_value
 or exists(select 1 from public.installation_request_collection c where c.installation_request_id=new.request_id and (coalesce(c.amount_collected,0)<>0 or nullif(trim(c.payment_method),'') is not null))
 or exists(select 1 from public.installation_collection_receipt_evidence e where e.request_id=new.request_id)
 then raise exception 'P10_SESSION_CREDIT_PLAN_HOLD' using errcode='23514';end if;
 return new;
end $$;
revoke all on function public.p10_guard_session_invoice_queue() from public,anon,authenticated,service_role;
create trigger p10_guard_session_invoice_queue before insert on public.daftra_invoice_issue_requests for each row execute function public.p10_guard_session_invoice_queue();
-- Prevent the old without-invoice/standalone local route from bypassing the protected queue.
create function public.p10_guard_session_local_invoice() returns trigger language plpgsql security definer set search_path='' as $$
declare s public.p10_contract_sessions%rowtype;
begin
 select * into s from public.p10_contract_sessions where request_id=new.installation_request_id;
 if not found then return new;end if;
 if new.is_without_invoice is distinct from false or new.final_amount is distinct from s.agreed_value
 or not exists(select 1 from public.daftra_invoice_issue_requests q where q.request_id=s.request_id and q.anchor_visit_id=s.initial_visit_id and q.snapshot->>'roundingContract'='EXPANDED_COLLECTION_V4' and q.snapshot->'receipts'='[]'::jsonb and (q.snapshot->>'cumulativeCollectionInformational')::numeric=0)
 then raise exception 'P10_SESSION_PROTECTED_INVOICE_REQUIRED' using errcode='23514';end if;
 return new;
end $$;
revoke all on function public.p10_guard_session_local_invoice() from public,anon,authenticated,service_role;
create trigger p10_guard_session_local_invoice before insert on public.sales_invoices for each row execute function public.p10_guard_session_local_invoice();
commit;
