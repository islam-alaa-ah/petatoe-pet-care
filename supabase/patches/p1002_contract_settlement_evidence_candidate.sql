-- Read-only settlement evidence; not a calculation of an authorized refund.
begin;
create function public.p10_contract_settlement_evidence(p_contract uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare c public.customer_contracts%rowtype; result jsonb; eligible uuid[]; declared numeric; verified numeric; unknown_amount numeric; unsent numeric; remote_link boolean;
begin
 perform public.p10_assert_admin();
 if public.has_screen_permission('contractsSettlements','view') is distinct from true then raise exception 'P10_SETTLEMENT_EVIDENCE_DENIED' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract and exists(select 1 from public.p10_contract_sessions s where s.contract_id=p_contract);
 if not found then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 eligible:=public.p10_future_hold_requests(p_contract);
 select coalesce(sum(e.amount),0),coalesce(sum(e.amount) filter(where d.state='verified'),0),coalesce(sum(e.amount) filter(where d.state='sent_unknown'),0),coalesce(sum(e.amount) filter(where d.receipt_id is null),0)
 into declared,verified,unknown_amount,unsent from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.contract_id=c.id;
 select count(*)=1 into remote_link from public.daftra_customer_links l where l.crm_id=c.customer_id and l.branch_id=1 and l.daftra_id>0;
 with sessions as (
 select s.id,s.request_id,s.ordinal,s.agreed_value,r.status,
 case when s.request_id=any(eligible) then 'eligible_future' when exists(select 1 from public.sales_invoices i where i.installation_request_id=s.request_id) then 'invoice_history' when exists(select 1 from public.daftra_invoice_issue_requests q where q.request_id=s.request_id) then 'issuance_history' else 'protected_other' end as category
 from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where s.contract_id=c.id
 ), totals as (
 select coalesce(sum(agreed_value),0) agreed,coalesce(sum(agreed_value) filter(where category='eligible_future'),0) future,coalesce(sum(agreed_value) filter(where category<>'eligible_future'),0) protected,count(*) filter(where category='eligible_future') future_count from sessions
 )
 select jsonb_build_object('contract_id',c.id,'as_of',now(),'contract_value',c.contract_value,'session_total',totals.agreed,'session_total_matches',totals.agreed=c.contract_value,
 'future_agreed_value',totals.future,'protected_agreed_value',totals.protected,'future_count',totals.future_count,
 'declared_received',declared,'previously_matched_received',verified,'unknown_dispatch_amount',unknown_amount,'unsent_amount',unsent,
 'linked_customer',remote_link,'financial_state','review_required','refund_due',null,'allocation_allowed',false,'refund_allowed',false,
 'sessions',(select coalesce(jsonb_agg(to_jsonb(s) order by s.ordinal),'[]'::jsonb) from sessions s),
 'invoice_history_count',(select count(*) from public.sales_invoices i join sessions s on s.request_id=i.installation_request_id),
 'issue_history_count',(select count(*) from public.daftra_invoice_issue_requests q join sessions s on s.request_id=q.request_id))
 into result from totals;
 return result;
end $$;
revoke all on function public.p10_contract_settlement_evidence(uuid) from public,anon,authenticated,service_role;
grant execute on function public.p10_contract_settlement_evidence(uuid) to authenticated;
commit;
