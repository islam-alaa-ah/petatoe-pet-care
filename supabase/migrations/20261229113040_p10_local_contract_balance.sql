-- P10 local contract tracking only; preserve existing authorization and remote evidence semantics.
DO $guard$ BEGIN IF md5(pg_get_functiondef('public.p10_contract_financial_read(uuid)'::regprocedure))<>'840753916b0ff1848a804a89b5d8e6d4' THEN RAISE EXCEPTION 'P10_BALANCE_SOURCE_DRIFT'; END IF;END $guard$;
CREATE FUNCTION petatoe_p0913.contract_local_balance_p10(p_value numeric,p_received numeric,p_matched numeric,p_billed numeric,p_count bigint,p_pending bigint,p_hold boolean) RETURNS jsonb
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path='' AS $f$
SELECT CASE WHEN p_value IS NULL OR p_received IS NULL OR p_matched IS NULL OR p_billed IS NULL OR p_count IS NULL OR p_pending IS NULL OR p_hold IS DISTINCT FROM false OR p_value<0 OR p_received<0 OR p_matched<0 OR p_matched>p_received OR p_billed<0 OR p_billed>p_value OR p_received>p_value OR p_count<0 OR p_pending<0 OR p_value<>round(p_value,2) OR p_received<>round(p_received,2) OR p_matched<>round(p_matched,2) OR p_billed<>round(p_billed,2) THEN
 jsonb_build_object('state','hold','source','petatoe_contract','reason','P10_LOCAL_BALANCE_REVIEW','dispatch_allowed',false)
 ELSE jsonb_build_object('state','calculated','source','petatoe_contract','contract_value',p_value,'received',p_received,'receipt_matched',p_matched,'receipt_pending',p_received-p_matched,'billed',p_billed,'applied',least(p_received,p_billed),'remaining_credit',greatest(p_received-p_billed,0),'invoice_due',greatest(p_billed-p_received,0),'remaining_contract_payments',p_value-p_received,'unbilled',p_value-p_billed,'invoice_count',p_count,'pending_issue_count',p_pending,'dispatch_allowed',false) END
$f$;
REVOKE ALL ON FUNCTION petatoe_p0913.contract_local_balance_p10(numeric,numeric,numeric,numeric,bigint,bigint,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.p10_contract_financial_read(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; declared numeric; result jsonb; matched numeric; billed numeric; billed_count bigint; pending_count bigint; receipt_hold boolean; invoice_hold boolean;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_FINANCE_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found or not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;

 select coalesce(sum(e.amount) filter(where d.state='verified'),0),
        coalesce(bool_or(e.customer_id is distinct from c.customer_id OR e.currency is distinct from 'SAR' OR e.amount<=0 OR e.amount<>round(e.amount,2)),false)
 into matched,receipt_hold
 from public.p10_contract_receipt_evidence e left join public.p10_receipt_dispatch d on d.receipt_id=e.id where e.contract_id=c.id;
 select coalesce(sum(i.final_amount) filter(where i.status='صادرة'),0),count(*) filter(where i.status='صادرة'),
 coalesce(bool_or(
   CASE WHEN i.status='صادرة' THEN
    i.customer_id is distinct from c.customer_id OR i.is_without_invoice is distinct from false OR i.final_amount is distinct from s.agreed_value
    OR NOT EXISTS(select 1 from petatoe_p12.finalization_evidence f join public.daftra_invoice_issue_requests q on q.id=f.issue join petatoe_p0913.collection_finalization cf on cf.issue=q.id where f.local_invoice=i.id and f.electronic_status='Valid' and q.request_id=s.request_id and q.status='complete' and cf.gross=i.final_amount and cf.collected=0 and cf.payment_count=0)
   WHEN i.status='ملغاة' THEN NOT EXISTS(select 1 from petatoe_p0913.correction_cycles cy where cy.original_invoice=i.id and cy.request_id=s.request_id and cy.state='released' and cy.gross=i.final_amount)
   ELSE true END),false)
 into billed,billed_count,invoice_hold
 from public.p10_contract_sessions s join public.sales_invoices i on i.installation_request_id=s.request_id where s.contract_id=c.id;
 select count(*) into pending_count from public.daftra_invoice_issue_requests q join public.p10_contract_sessions s on s.request_id=q.request_id where s.contract_id=c.id and q.status='awaiting_issue';
 invoice_hold:=invoice_hold OR EXISTS(select 1 from public.p10_contract_sessions s join public.sales_invoices i on i.installation_request_id=s.request_id and i.status='صادرة' where s.contract_id=c.id group by s.request_id having count(*)>1)
 OR EXISTS(select 1 from petatoe_p0913.correction_cycles cy join public.p10_contract_sessions s on s.request_id=cy.request_id where s.contract_id=c.id and cy.state<>'released')
 OR EXISTS(select 1 from petatoe_p0913.refund_operations ro join public.sales_invoices i on i.id=ro.local_invoice join public.p10_contract_sessions s on s.request_id=i.installation_request_id where s.contract_id=c.id)
 OR EXISTS(select 1 from petatoe_p10_refund.operations op left join petatoe_p10_refund.observations ob on ob.operation_id=op.operation_id where op.contract_id=c.id and (op.state<>'withdrawn' OR ob.operation_id is not null));
 select jsonb_build_object(
 'contract_id',c.id,'capture_ready',g.evidence_capture_ready,'dispatch_ready',false,
 'declared_received',declared,'remaining_against_declarations',greatest(c.contract_value-declared,0),
 'remote_verified_received',null,'allocated_total',null,'refund_due',null,
 'local_contract_balance',petatoe_p0913.contract_local_balance_p10(c.contract_value,declared,matched,billed,billed_count,pending_count,receipt_hold OR invoice_hold),
 'receipts',coalesce((select jsonb_agg(to_jsonb(x) order by x.received_date,x.recorded_at,x.id) from (select id,amount,received_date,currency,method,reference,treasury_label,note,recorded_at,remote_state from public.p10_contract_receipt_evidence where contract_id=c.id) x),'[]'::jsonb),
 'reviews',coalesce((select jsonb_agg(to_jsonb(y) order by y.created_at desc) from (select id,kind,reason,snapshot,created_at,withdrawn_at,resolved_at,resolution from public.p10_contract_settlement_reviews where contract_id=c.id order by created_at desc limit 100) y),'[]'::jsonb)
 ) into result from public.p10_contract_capture_gate g where singleton;
 return result;
end $function$
;
NOTIFY pgrst, 'reload schema';
