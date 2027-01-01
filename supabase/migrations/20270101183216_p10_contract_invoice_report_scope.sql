-- Expose verified session identities to existing read-only report; no financial authority.
DO $guard$ BEGIN IF md5(pg_get_functiondef('public.p10_pooled_credit_scope(uuid,uuid)'::regprocedure)) <> 'fa48802266e43d1fbdf721a2280231d2' THEN RAISE EXCEPTION 'P10_INVOICE_REPORT_BASELINE'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION public.p10_pooled_credit_scope(p_actor uuid, p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; client bigint; n integer; result jsonb; pending integer;
begin
 if auth.role() is distinct from 'service_role' or petatoe_p0913.contract_settlement_actor_p0932e(p_actor,p_contract,'view') is not true then raise exception 'P10_POOLED_SCOPE_DENIED' using errcode='42501';end if;
 select * into strict c from public.customer_contracts where id=p_contract and exists(select 1 from public.p10_contract_sessions where contract_id=p_contract);
 select count(*),min(daftra_id) into n,client from public.daftra_customer_links where crm_id=c.customer_id and branch_id=1 and daftra_id>0;
 if exists(select 1 from petatoe_p0913.p10_contract_opening_credits z where z.customer_id=c.customer_id) and n<>1 then
  -- Still not ready for allocation/refund audit. Only the read-only ledger report may use this identity.
  return jsonb_build_object('contractId',c.id,'reason','P10_OPENING_CREDIT_LEDGER_REVIEW_REQUIRED','ready',false,'ledgerReportReady',n=1,'clientId',case when n=1 then client else null end,'singleActiveContract',c.status='نشط' and (select count(*) from public.customer_contracts x where x.customer_id=c.customer_id and x.status='نشط')=1);
 end if;
 if n<>1 then return jsonb_build_object('contractId',c.id,'reason','P10_POOLED_CUSTOMER_LINK_HOLD','ready',false);end if;
 if (select count(*) from public.p10_contract_sessions where contract_id=c.id)>120 or (select count(*) from public.p10_contract_receipt_evidence where customer_id=c.customer_id)>1000 then raise exception 'P10_POOLED_SCOPE_LIMIT';end if;
 -- A local invoice without uniquely bound finalization is not a known remote document.
 with docs as (
 select s.id,s.ordinal,s.agreed_value,not public.p10_session_unstarted(s.request_id) as protected,
 (select count(*) from public.sales_invoices i where i.installation_request_id=s.request_id) as local_count,
 (select count(*) from public.daftra_invoice_issue_requests q where q.request_id=s.request_id) as issue_count,
 (select count(*) from public.daftra_invoice_issue_requests q join petatoe_p12.finalization_evidence f on f.issue=q.id join public.sales_invoices i on i.id=f.local_invoice where q.request_id=s.request_id and q.status='complete' and q.anchor_visit_id=s.initial_visit_id and i.installation_request_id=s.request_id and i.customer_id=c.customer_id and i.final_amount=s.agreed_value and i.is_without_invoice=false and f.electronic_status='Valid' and f.remote_invoice>0 and f.remote_payment is null and f.payment_journal is null) as verified_count,
 (select min(f.remote_invoice) from public.daftra_invoice_issue_requests q join petatoe_p12.finalization_evidence f on f.issue=q.id join public.sales_invoices i on i.id=f.local_invoice where q.request_id=s.request_id and q.status='complete' and q.anchor_visit_id=s.initial_visit_id and i.installation_request_id=s.request_id and i.customer_id=c.customer_id and i.final_amount=s.agreed_value and i.is_without_invoice=false and f.electronic_status='Valid' and f.remote_invoice>0 and f.remote_payment is null and f.payment_journal is null) as remote_id
 from public.p10_contract_sessions s where s.contract_id=c.id
 )
 select jsonb_build_object('contractId',c.id,'customerId',c.customer_id,'clientId',client,'contractNumber',c.contract_number,'ready',true,'reason','P10_POOLED_SCOPE_READY','sessions',coalesce(jsonb_agg(jsonb_build_object('ordinal',ordinal,'amount',to_char(agreed_value,'FM999999999999990.00'),'protected',protected,'state',case when local_count=0 and issue_count=0 then 'unissued' when local_count=1 and issue_count=1 and verified_count=1 then 'linked' else 'review' end,'remoteId',case when local_count=1 and issue_count=1 and verified_count=1 then remote_id else null end) order by ordinal),'[]'::jsonb))
 into result from docs;
 if exists(select 1 from petatoe_p0913.p10_contract_opening_credits z where z.customer_id=c.customer_id) then
  return result||jsonb_build_object('reason','P10_OPENING_CREDIT_LEDGER_REVIEW_REQUIRED','ready',false,'ledgerReportReady',true,'singleActiveContract',c.status='نشط' and (select count(*) from public.customer_contracts x where x.customer_id=c.customer_id and x.status='نشط')=1);
 end if;
 select count(*) into pending from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.customer_id=c.customer_id and (d.state is distinct from 'verified' or d.remote_id is null);
 return result||jsonb_build_object('contractValue',to_char(c.contract_value,'FM999999999999990.00'),'refundEvidence',(select coalesce(jsonb_agg(jsonb_build_object('operationId',o.operation_id,'amount',to_char(o.amount,'FM999999999999990.00'),'date',o.refund_date,'journalId',v.journal_id,'expenseId',v.expense_id) order by o.operation_id),'[]'::jsonb) from petatoe_p10_refund.operations o join petatoe_p10_refund.observations v on v.operation_id=o.operation_id where o.contract_id=c.id),'pendingReceiptCount',pending,'knownReceipts',(select coalesce(jsonb_agg(jsonb_build_object('remoteId',d.remote_id,'plan',d.plan,'contractId',e.contract_id) order by e.id),'[]'::jsonb) from public.p10_contract_receipt_evidence e join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.customer_id=c.customer_id and d.state='verified'));
end $function$;
DO $check$ BEGIN IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_pooled_credit_scope(uuid,uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_INVOICE_REPORT_ACL'; END IF; END $check$;