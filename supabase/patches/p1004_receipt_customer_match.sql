-- P10.04: receipt-scoped exact existing customer match. No external financial or customer creation.
begin;
set local lock_timeout='3s';set local statement_timeout='30s';
create function public.p10_receipt_customer_scope(p_actor uuid,p_receipt uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare e public.p10_contract_receipt_evidence%rowtype; c public.customer_contracts%rowtype; v record; ident jsonb; linked bigint;
begin
 if auth.role() is distinct from 'service_role' or p_actor is null or not exists(select 1 from public.user_profiles where id=p_actor and is_active and role='super_admin') then raise exception 'P10_CUSTOMER_SCOPE_DENIED' using errcode='42501';end if;
 select * into strict e from public.p10_contract_receipt_evidence where id=p_receipt and amount>0 and currency='SAR';
 select * into strict c from public.customer_contracts where id=e.contract_id and customer_id=e.customer_id and status in ('نشط','منتهي');
 if exists(select 1 from public.p10_receipt_dispatch where receipt_id=e.id)
 or exists(select 1 from public.p10_contract_settlement_reviews where contract_id=c.id and withdrawn_at is null and resolved_at is null)
 or exists(select 1 from public.p10_receipt_dispatch d join public.p10_contract_receipt_evidence x on x.id=d.receipt_id where x.customer_id=e.customer_id and d.state='sent_unknown')
 or not exists(select 1 from public.p10_receipt_routes r where r.approved and r.branch_id=1 and r.method=e.method and r.treasury_label=e.treasury_label) then raise exception 'P10_CUSTOMER_RECEIPT_SCOPE_HOLD';end if;
 select id,customer_name,phone,normalized_phone,secondary_phone into strict v from public.customers where id=e.customer_id;
 ident:=petatoe_p0913.customer_operation_identity(v.id);
 select daftra_id into linked from public.daftra_customer_links where crm_id=v.id and branch_id=1;
 return jsonb_build_object('receiptId',e.id,'customerId',v.id,'linkedId',linked,'identityHash',encode(sha256(convert_to(ident::text,'UTF8')),'hex'),'customer',to_jsonb(v));
end $$;
revoke all on function public.p10_receipt_customer_scope(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.p10_receipt_customer_scope(uuid,uuid) to service_role;

create function public.p10_receipt_customer_match(p_actor uuid,p_receipt uuid,p_identity_hash text,p_coverage_hash text,p_count integer,p_remote jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a jsonb;b jsonb;ident jsonb;crm uuid;rid bigint; existing bigint; fingerprint text;
begin
 if coalesce(p_identity_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_coverage_hash,'') !~ '^[0-9a-f]{64}$' or p_count is null or p_count not between 1 and 2000 or jsonb_typeof(p_remote) is distinct from 'object' or octet_length(p_remote::text)>5000 or coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$' then raise exception 'P10_CUSTOMER_MATCH_INPUT';end if;
 a:=public.p10_receipt_customer_scope(p_actor,p_receipt);
 crm:=(a->>'customerId')::uuid;rid:=(p_remote->>'id')::bigint;
 if a->>'identityHash' is distinct from p_identity_hash then raise exception 'P10_CUSTOMER_IDENTITY_CHANGED';end if;
 -- Same advisory key and lock order as existing P09 customer operations.
 if not pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||crm::text,0)) then raise exception 'P10_CUSTOMER_BUSY';end if;
 perform 1 from public.user_profiles where id=p_actor and is_active and role='super_admin' for share;
 if not found then raise exception 'P10_CUSTOMER_SCOPE_DENIED';end if;
 perform 1 from public.p10_contract_receipt_evidence where id=p_receipt and customer_id=crm for share;
 if not found then raise exception 'P10_CUSTOMER_RECEIPT_SCOPE_HOLD';end if;
 perform 1 from public.customers where id=crm for share;
 lock table public.daftra_customer_links in share row exclusive mode;
 b:=public.p10_receipt_customer_scope(p_actor,p_receipt);
 if b->>'customerId' is distinct from crm::text or b->>'identityHash' is distinct from p_identity_hash then raise exception 'P10_CUSTOMER_IDENTITY_CHANGED';end if;
 ident:=petatoe_p0913.customer_operation_identity(crm);
 if p_remote->>'branch_id' is distinct from '1' or p_remote->>'suspend' is distinct from '0' or lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g')) is distinct from ident->>'name'
 or not coalesce((ident->>'primary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)
 or (ident->>'secondary' is not null and not coalesce((ident->>'secondary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)) then raise exception 'P10_CUSTOMER_REMOTE_IDENTITY_HOLD';end if;
 select daftra_id into existing from public.daftra_customer_links where crm_id=crm;
 if existing=rid then return jsonb_build_object('state','linked','replay',true,'remoteWrites',0,'dispatchAllowed',false);end if;
 if existing is not null or exists(select 1 from public.daftra_customer_links where daftra_id=rid)
 or exists(select 1 from petatoe_p0913.customer_operation_approval where crm_id=crm)
 or exists(select 1 from petatoe_p0913.customer_operation_ledger where crm_id=crm or remote_id=rid)
 or exists(select 1 from petatoe_p0913.customer_operation_phone_claims pc where pc.phone_sha256 in (select encode(sha256(convert_to(v,'UTF8')),'hex') from unnest(array[ident->>'primary',ident->>'secondary']) v where v is not null)) then raise exception 'P10_CUSTOMER_LINK_CONFLICT';end if;
 fingerprint:=encode(sha256(convert_to(jsonb_build_object('remote',p_remote,'coverage',p_coverage_hash,'count',p_count,'receipt',p_receipt,'identity',p_identity_hash)::text,'UTF8')),'hex');
 insert into public.daftra_customer_links(crm_id,daftra_id,branch_id,linked_by,review_fingerprint) values(crm,rid,1,p_actor,fingerprint);
 return jsonb_build_object('state','linked','replay',false,'remoteWrites',0,'dispatchAllowed',false);
end $$;
revoke all on function public.p10_receipt_customer_match(uuid,uuid,text,text,integer,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.p10_receipt_customer_match(uuid,uuid,text,text,integer,jsonb) to service_role;
commit;
