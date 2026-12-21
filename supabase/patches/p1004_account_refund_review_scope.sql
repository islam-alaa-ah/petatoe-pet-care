-- Read-only scope for the existing private refund review ledger. No claim, posting or balance authority.
create function public.p10_account_refund_review_scope(p_actor uuid,p_contract uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $f$
declare op petatoe_p10_refund.operations%rowtype; c public.customer_contracts%rowtype;
begin
 if auth.role() is distinct from 'service_role' or p_actor is null or not exists(select 1 from public.user_profiles where id=p_actor and is_active and role='super_admin') then raise exception 'P10_REFUND_SCOPE_DENIED' using errcode='42501';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found then return jsonb_build_object('contractId',p_contract,'state','scope_hold');end if;
 select * into op from petatoe_p10_refund.operations where contract_id=c.id;
 if not found then return jsonb_build_object('contractId',c.id,'state','not_registered');end if;
 if op.state<>'review_hold' or op.customer_id<>c.customer_id or op.branch_id<>1 or op.currency<>'SAR' or not exists(select 1 from public.p10_contract_settlement_reviews s where s.id=op.review_id and s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend')) or not exists(select 1 from public.daftra_customer_links l where l.crm_id=c.customer_id and l.branch_id=1 and l.daftra_id=op.remote_client_id) then return jsonb_build_object('contractId',c.id,'state','scope_hold');end if;
 return jsonb_build_object('contractId',c.id,'state','review_hold','operationId',op.operation_id,'contractNumber',c.contract_number,'clientId',op.remote_client_id,'treasuryId',op.treasury_id,'branchId',op.branch_id,'currency',op.currency,'date',op.refund_date,'amount',to_char(op.amount,'FM999999999999990.00'));
end $f$;
revoke all on function public.p10_account_refund_review_scope(uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.p10_account_refund_review_scope(uuid,uuid) to service_role;
