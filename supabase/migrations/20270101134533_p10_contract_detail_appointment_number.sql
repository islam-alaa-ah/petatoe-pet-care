-- Add the human-readable appointment number to the existing scoped contract detail response.
DO $guard$ BEGIN
 IF md5(pg_get_functiondef('public.p10_contract_detail(uuid)'::regprocedure)) <> 'ece35b75eb437648d4d6c7394b848517' THEN RAISE EXCEPTION 'P10_DETAIL_NUMBER_BASELINE'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION public.p10_contract_detail(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if (petatoe_p0913.contract_permission_p0932d('contractsList','view') OR petatoe_p0913.contract_permission_p0932d('contractsReceipts','view') OR petatoe_p0913.contract_permission_p0932d('contractsRenewals','view') OR petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_DETAIL_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 select jsonb_build_object('contract',jsonb_build_object('id',c.id,'number',petatoe_p0913.contract_display_number_p10(c.id,c.contract_number),'name',c.contract_type,'customer_id',c.customer_id,'customer_name',cu.customer_name,'start',c.start_date,'end',c.end_date,'value',c.contract_value,'status',c.status,'notes',c.notes),
 'sessions',(select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'ordinal',s.ordinal,'request_id',r.id,'request_number',r.request_number,'status',r.status,'date',r.scheduled_date,'time',r.scheduled_time,'team_id',r.installation_team_id,'agreed_value',s.agreed_value,'payment_kind',s.payment_kind,'unstarted',public.p10_session_unstarted(r.id),'snapshot',s.snapshot) order by s.ordinal),'[]'::jsonb) from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where s.contract_id=c.id),
 'invoices',(select coalesce(jsonb_agg(jsonb_build_object('number',i.invoice_number,'date',i.invoice_date,'amount',i.final_amount,'status',i.status,'request_id',i.installation_request_id) order by i.invoice_date,i.invoice_number),'[]'::jsonb) from public.sales_invoices i join public.p10_contract_sessions s on s.request_id=i.installation_request_id where s.contract_id=c.id),
 'due_plan',(select coalesce(jsonb_agg(jsonb_build_object('date',d.due_date,'amount',d.amount) order by d.ordinal),'[]'::jsonb) from public.p10_contract_due_plan d where d.contract_id=c.id),
 'changes',(select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) from (select ch.kind,ch.result,ch.created_at from public.p10_contract_changes ch where ch.contract_id=c.id order by ch.created_at desc limit 100)x),
 'previous_contract_id',(select r.previous_contract_id from public.p10_contract_renewals r join public.p10_contract_drafts d on d.id=r.draft_id where d.approved_contract_id=c.id),
 'financial_state','not_verified','receipt_total',null,'refund_total',null) into result
 from public.customer_contracts c join public.customers cu on cu.id=c.customer_id where c.id=p_contract and exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id);
 if result is null then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 return result;
end $function$;
DO $verify$ BEGIN
 IF (SELECT proacl::text FROM pg_proc WHERE oid='public.p10_contract_detail(uuid)'::regprocedure) IS DISTINCT FROM '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}' THEN RAISE EXCEPTION 'P10_DETAIL_NUMBER_ACL'; END IF;
 BEGIN
  PERFORM public.p10_contract_detail(NULL::uuid);
  RAISE EXCEPTION 'P10_DETAIL_NUMBER_UNAUTHENTICATED_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $verify$;
