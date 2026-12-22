DO $check$ BEGIN
IF replace(pg_get_functiondef('petatoe_p10_refund.reserve_review(uuid,uuid,uuid,numeric,bigint,date)'::regprocedure),chr(13),'') IS DISTINCT FROM $b0$CREATE OR REPLACE FUNCTION petatoe_p10_refund.reserve_review(p_actor uuid, p_review uuid, p_operation uuid, p_amount numeric, p_treasury bigint, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare r record; old petatoe_p10_refund.operations%rowtype; v_client bigint;
begin
 if p_actor is null or not exists(select 1 from public.user_profiles where id=p_actor and is_active and role='super_admin') then raise exception 'P10_REFUND_ADMIN_DENIED' using errcode='42501';end if;
 if p_review is null or p_operation is null or p_amount is null or p_amount<=0 or p_amount>999999999999.99 or p_amount<>round(p_amount,2) or p_treasury is null or p_treasury not between 1 and 999999999999999 or p_date is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
 select s.id,c.id contract_id,c.customer_id into r from public.p10_contract_settlement_reviews s join public.customer_contracts c on c.id=s.contract_id where s.id=p_review and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend') for share of s,c;
 if not found then raise exception 'P10_REFUND_REVIEW_HOLD';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||r.customer_id::text,0));
 select l.daftra_id into strict v_client from public.daftra_customer_links l where l.crm_id=r.customer_id and l.branch_id=1 for share;
 if v_client is null or v_client not between 1 and 999999999999999 then raise exception 'P10_REFUND_LINK_HOLD';end if;
 select * into old from petatoe_p10_refund.operations where operation_id=p_operation or review_id=p_review;
 if found then
  if old.state<>'review_hold' or old.operation_id is distinct from p_operation or old.review_id is distinct from p_review or old.contract_id is distinct from r.contract_id or old.customer_id is distinct from r.customer_id or old.remote_client_id is distinct from v_client or old.amount is distinct from p_amount or old.treasury_id is distinct from p_treasury or old.refund_date is distinct from p_date or old.actor_id is distinct from p_actor then raise exception 'P10_REFUND_RESERVATION_CONFLICT';end if;
  return jsonb_build_object('state','review_hold','operationId',old.operation_id,'replay',true,'dispatchAllowed',false,'refundAllowed',false);
 end if;
 if exists(select 1 from petatoe_p10_refund.operations where customer_id=r.customer_id and state='review_hold') then raise exception 'P10_REFUND_RESERVATION_CONFLICT';end if;
 insert into petatoe_p10_refund.operations(operation_id,review_id,contract_id,customer_id,actor_id,remote_client_id,branch_id,currency,amount,treasury_id,refund_date,reference)
 values(p_operation,p_review,r.contract_id,r.customer_id,p_actor,v_client,1,'SAR',p_amount,p_treasury,p_date,'PETATOE-P10-REFUND:'||p_operation::text);
 return jsonb_build_object('state','review_hold','operationId',p_operation,'replay',false,'dispatchAllowed',false,'refundAllowed',false);
end $function$
$b0$ THEN RAISE EXCEPTION 'P0932E2_BASELINE';END IF;
IF replace(pg_get_functiondef('public.p10_account_refund_draft(uuid,text,uuid,numeric,text,text)'::regprocedure),chr(13),'') IS DISTINCT FROM $b1$CREATE OR REPLACE FUNCTION public.p10_account_refund_draft(p_contract uuid, p_action text, p_review uuid DEFAULT NULL::uuid, p_amount numeric DEFAULT NULL::numeric, p_method text DEFAULT NULL::text, p_treasury_label text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; op petatoe_p10_refund.operations%rowtype; r public.p10_receipt_routes%rowtype; dt date; reply jsonb; v_status text;
begin
 if p_action='status' then
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_SETTLEMENT_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 else perform public.p10_assert_admin();end if;
 if not coalesce(public.has_screen_permission('contractsSettlements',case when p_action='status' then 'view' else 'edit' end),false) then raise exception 'P10_REFUND_SCREEN_DENIED' using errcode='42501';end if;
 if p_action is null or p_action not in ('status','register','withdraw') or p_contract is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found then raise exception 'P10_REFUND_CONTRACT_HOLD';end if;
 if p_action='status' then
  if p_review is not null or p_amount is not null or p_method is not null or p_treasury_label is not null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  select * into op from petatoe_p10_refund.operations where contract_id=c.id and state='review_hold';
  if not found then
   select o.* into op from petatoe_p10_refund.operations o join public.p10_contract_settlement_reviews s on s.id=o.review_id where o.contract_id=c.id and o.state='review_withdrawn' and s.withdrawn_at is null and s.resolved_at is null order by o.withdrawn_at desc limit 1;
   if found then return jsonb_build_object('contractId',c.id,'state','review_withdrawn','reviewId',op.review_id,'operationId',op.operation_id,'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);end if;
   return jsonb_build_object('contractId',c.id,'state','not_registered','dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
  end if;
 else
  if p_review is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  -- Match existing lock order: settlement review and contract, then customer lock.
  perform 1 from public.p10_contract_settlement_reviews s join public.customer_contracts cc on cc.id=s.contract_id where s.id=p_review and cc.id=c.id for share of s,cc;
  if not found then raise exception 'P10_REFUND_REVIEW_HOLD';end if;
  perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||c.customer_id::text,0));
  select * into op from petatoe_p10_refund.operations where review_id=p_review for update;
  if p_action='withdraw' then
   if p_amount is not null or p_method is not null or p_treasury_label is not null or op.operation_id is null or op.contract_id<>c.id or op.customer_id<>c.customer_id then raise exception 'P10_REFUND_WITHDRAW_HOLD';end if;
   if exists(select 1 from petatoe_p10_refund.observations x where x.operation_id=op.operation_id) then raise exception 'P10_REFUND_OBSERVED_DOCUMENT_REVIEW_REQUIRED';end if;
   if op.state='review_hold' then
    update petatoe_p10_refund.operations set state='review_withdrawn',withdrawn_at=clock_timestamp(),withdrawn_by=auth.uid() where operation_id=op.operation_id and state='review_hold' returning * into op;
   end if;
   return jsonb_build_object('contractId',c.id,'state','review_withdrawn','reviewId',op.review_id,'operationId',op.operation_id,'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
  end if;
  if c.status not in ('نشط','منتهي','ملغي') or p_amount is null or p_amount<=0 or p_amount>999999999999.99 or p_amount<>round(p_amount,2) or p_method is null or p_treasury_label is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  select * into r from public.p10_receipt_routes where approved and branch_id=1 and method=p_method and treasury_label=p_treasury_label for share;
  if not found then raise exception 'P10_REFUND_ROUTE_HOLD';end if;
  -- The settlement review ID is the stable operation ID. Retried requests use original date.
  dt:=coalesce(op.refund_date,(now() at time zone 'Asia/Riyadh')::date);
  reply:=petatoe_p10_refund.reserve_review(auth.uid(),p_review,p_review,p_amount,r.treasury_id,dt);
  select * into strict op from petatoe_p10_refund.operations where operation_id=p_review;
 end if;
 v_status:=case when exists(select 1 from public.p10_contract_settlement_reviews s where s.id=op.review_id and s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend')) then 'review_hold' else 'stale_review' end;
 return jsonb_build_object('contractId',c.id,'state',v_status,'reviewId',op.review_id,'operationId',op.operation_id,'amount',to_char(op.amount,'FM999999999999990.00'),'currency','SAR','date',op.refund_date,'documentObserved',exists(select 1 from petatoe_p10_refund.observations x where x.operation_id=op.operation_id),'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
end $function$
$b1$ THEN RAISE EXCEPTION 'P0932E2_BASELINE';END IF;
END $check$;
CREATE OR REPLACE FUNCTION petatoe_p10_refund.reserve_review(p_actor uuid, p_review uuid, p_operation uuid, p_amount numeric, p_treasury bigint, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare r record; old petatoe_p10_refund.operations%rowtype; v_client bigint;
begin
 if p_actor is null or auth.uid() IS DISTINCT FROM p_actor or petatoe_p0913.actor_screen_p0932c(p_actor,'contractsSettlements','edit') IS NOT TRUE then raise exception 'P10_REFUND_ADMIN_DENIED' using errcode='42501';end if;
 if p_review is null or p_operation is null or p_amount is null or p_amount<=0 or p_amount>999999999999.99 or p_amount<>round(p_amount,2) or p_treasury is null or p_treasury not between 1 and 999999999999999 or p_date is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
 select s.id,c.id contract_id,c.customer_id into r from public.p10_contract_settlement_reviews s join public.customer_contracts c on c.id=s.contract_id where s.id=p_review and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend') for share of s,c;
 if not found then raise exception 'P10_REFUND_REVIEW_HOLD';end if;
 IF petatoe_p0913.contract_settlement_actor_p0932e(p_actor,r.contract_id,'edit') IS NOT TRUE THEN RAISE EXCEPTION 'P0932E_REFUND_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||r.customer_id::text,0));
 select l.daftra_id into strict v_client from public.daftra_customer_links l where l.crm_id=r.customer_id and l.branch_id=1 for share;
 if v_client is null or v_client not between 1 and 999999999999999 then raise exception 'P10_REFUND_LINK_HOLD';end if;
 select * into old from petatoe_p10_refund.operations where operation_id=p_operation or review_id=p_review;
 if found then
  if old.state<>'review_hold' or old.operation_id is distinct from p_operation or old.review_id is distinct from p_review or old.contract_id is distinct from r.contract_id or old.customer_id is distinct from r.customer_id or old.remote_client_id is distinct from v_client or old.amount is distinct from p_amount or old.treasury_id is distinct from p_treasury or old.refund_date is distinct from p_date or old.actor_id is distinct from p_actor then raise exception 'P10_REFUND_RESERVATION_CONFLICT';end if;
  return jsonb_build_object('state','review_hold','operationId',old.operation_id,'replay',true,'dispatchAllowed',false,'refundAllowed',false);
 end if;
 if exists(select 1 from petatoe_p10_refund.operations where customer_id=r.customer_id and state='review_hold') then raise exception 'P10_REFUND_RESERVATION_CONFLICT';end if;
 insert into petatoe_p10_refund.operations(operation_id,review_id,contract_id,customer_id,actor_id,remote_client_id,branch_id,currency,amount,treasury_id,refund_date,reference)
 values(p_operation,p_review,r.contract_id,r.customer_id,p_actor,v_client,1,'SAR',p_amount,p_treasury,p_date,'PETATOE-P10-REFUND:'||p_operation::text);
 return jsonb_build_object('state','review_hold','operationId',p_operation,'replay',false,'dispatchAllowed',false,'refundAllowed',false);
end $function$;
CREATE OR REPLACE FUNCTION public.p10_account_refund_draft(p_contract uuid, p_action text, p_review uuid DEFAULT NULL::uuid, p_amount numeric DEFAULT NULL::numeric, p_method text DEFAULT NULL::text, p_treasury_label text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.customer_contracts%rowtype; op petatoe_p10_refund.operations%rowtype; r public.p10_receipt_routes%rowtype; dt date; reply jsonb; v_status text;
begin
 if p_action='status' then
 if (petatoe_p0913.contract_permission_p0932d('contractsSettlements','view')) is not true then raise exception 'P0932D_SETTLEMENT_READ_DENIED' using errcode='42501';end if;
 if (petatoe_p0913.contract_scope_p0932d(p_contract)) is not true then raise exception 'P0932D_CONTRACT_SCOPE' using errcode='42501';end if;
 else
 IF petatoe_p0913.contract_settlement_actor_p0932e(auth.uid(),p_contract,'edit') IS NOT TRUE THEN RAISE EXCEPTION 'P0932E_REFUND_SCOPE_DENIED' USING ERRCODE='42501';END IF;
 end if;
 if not coalesce(public.has_screen_permission('contractsSettlements',case when p_action='status' then 'view' else 'edit' end),false) then raise exception 'P10_REFUND_SCREEN_DENIED' using errcode='42501';end if;
 if p_action is null or p_action not in ('status','register','withdraw') or p_contract is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
 select * into c from public.customer_contracts where id=p_contract;
 if not found then raise exception 'P10_REFUND_CONTRACT_HOLD';end if;
 if p_action='status' then
  if p_review is not null or p_amount is not null or p_method is not null or p_treasury_label is not null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  select * into op from petatoe_p10_refund.operations where contract_id=c.id and state='review_hold';
  if not found then
   select o.* into op from petatoe_p10_refund.operations o join public.p10_contract_settlement_reviews s on s.id=o.review_id where o.contract_id=c.id and o.state='review_withdrawn' and s.withdrawn_at is null and s.resolved_at is null order by o.withdrawn_at desc limit 1;
   if found then return jsonb_build_object('contractId',c.id,'state','review_withdrawn','reviewId',op.review_id,'operationId',op.operation_id,'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);end if;
   return jsonb_build_object('contractId',c.id,'state','not_registered','dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
  end if;
 else
  if p_review is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  -- Match existing lock order: settlement review and contract, then customer lock.
  perform 1 from public.p10_contract_settlement_reviews s join public.customer_contracts cc on cc.id=s.contract_id where s.id=p_review and cc.id=c.id for share of s,cc;
  if not found then raise exception 'P10_REFUND_REVIEW_HOLD';end if;
  perform pg_advisory_xact_lock(hashtextextended('P10_CLIENT_RECEIPT:'||c.customer_id::text,0));
  select * into op from petatoe_p10_refund.operations where review_id=p_review for update;
  if p_action='withdraw' then
   if p_amount is not null or p_method is not null or p_treasury_label is not null or op.operation_id is null or op.contract_id<>c.id or op.customer_id<>c.customer_id then raise exception 'P10_REFUND_WITHDRAW_HOLD';end if;
   if exists(select 1 from petatoe_p10_refund.observations x where x.operation_id=op.operation_id) then raise exception 'P10_REFUND_OBSERVED_DOCUMENT_REVIEW_REQUIRED';end if;
   if op.state='review_hold' then
    update petatoe_p10_refund.operations set state='review_withdrawn',withdrawn_at=clock_timestamp(),withdrawn_by=auth.uid() where operation_id=op.operation_id and state='review_hold' returning * into op;
   end if;
   return jsonb_build_object('contractId',c.id,'state','review_withdrawn','reviewId',op.review_id,'operationId',op.operation_id,'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
  end if;
  if c.status not in ('نشط','منتهي','ملغي') or p_amount is null or p_amount<=0 or p_amount>999999999999.99 or p_amount<>round(p_amount,2) or p_method is null or p_treasury_label is null then raise exception 'P10_REFUND_INPUT_HOLD';end if;
  select * into r from public.p10_receipt_routes where approved and branch_id=1 and method=p_method and treasury_label=p_treasury_label for share;
  if not found then raise exception 'P10_REFUND_ROUTE_HOLD';end if;
  -- The settlement review ID is the stable operation ID. Retried requests use original date.
  dt:=coalesce(op.refund_date,(now() at time zone 'Asia/Riyadh')::date);
  reply:=petatoe_p10_refund.reserve_review(auth.uid(),p_review,p_review,p_amount,r.treasury_id,dt);
  select * into strict op from petatoe_p10_refund.operations where operation_id=p_review;
 end if;
 v_status:=case when exists(select 1 from public.p10_contract_settlement_reviews s where s.id=op.review_id and s.contract_id=c.id and s.withdrawn_at is null and s.resolved_at is null and s.kind in ('cancel','amend')) then 'review_hold' else 'stale_review' end;
 return jsonb_build_object('contractId',c.id,'state',v_status,'reviewId',op.review_id,'operationId',op.operation_id,'amount',to_char(op.amount,'FM999999999999990.00'),'currency','SAR','date',op.refund_date,'documentObserved',exists(select 1 from petatoe_p10_refund.observations x where x.operation_id=op.operation_id),'dispatchAllowed',false,'refundAllowed',false,'availableCredit',null);
end $function$;
