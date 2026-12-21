-- P10.04 receipt-scoped individual customer creation. Reuse the P09 ledger,
-- phone reservations and advisory lock; do not modify ordinary-appointment RPCs.
begin;
set local lock_timeout='3s';set local statement_timeout='35s';
create table public.p10_receipt_customer_create_operations(
 operation_id uuid primary key references petatoe_p0913.customer_operation_ledger(operation_id) on delete restrict,
 receipt_id uuid not null unique references public.p10_contract_receipt_evidence(id) on delete restrict,
 customer_id uuid not null unique references public.customers(id) on delete restrict,
 contact_hash text not null check(contact_hash ~ '^[0-9a-f]{64}$'),
 created_at timestamptz not null default clock_timestamp()
);
alter table public.p10_receipt_customer_create_operations enable row level security;
revoke all on public.p10_receipt_customer_create_operations from public,anon,authenticated,service_role;

create function public.p10_receipt_customer_create_scope(p_actor uuid,p_receipt uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare s jsonb; crm uuid; v record; op record; l record; mode text; rev bigint; c jsonb; h text; st text;
begin
 s:=public.p10_receipt_customer_scope(p_actor,p_receipt);crm:=(s->>'customerId')::uuid;
 select customer_name,phone,normalized_phone,secondary_phone,customer_type,address as customer_address,district,city,email
 into strict v from public.customers where id=crm;
 c:=to_jsonb(v);h:=encode(sha256(convert_to(c::text,'UTF8')),'hex');
 select m.operation_id,m.receipt_id,m.contact_hash,o.state,o.actor_id,o.identity_sha256,o.settings_revision
 into op from public.p10_receipt_customer_create_operations m join petatoe_p0913.customer_operation_ledger o on o.operation_id=m.operation_id where m.customer_id=crm;
 select requested_mode,revision into strict mode,rev from public.daftra_integration_settings where singleton;
 if s->>'linkedId' is not null then st:='linked';
 elsif op.operation_id is not null then
  st:=case when op.receipt_id=p_receipt and op.contact_hash=h and op.identity_sha256=s->>'identityHash' and op.settings_revision=rev and op.state='create_unknown' then 'create_unknown' else 'blocked' end;
 elsif exists(select 1 from petatoe_p0913.customer_operation_ledger where crm_id=crm) or exists(select 1 from petatoe_p0913.customer_operation_approval where crm_id=crm) then st:='blocked';
 elsif v.customer_type is not null then st:='blocked';
 else st:='new';end if;
 return s||jsonb_build_object('customer',c||jsonb_build_object('id',crm),'contactHash',h,'createState',st,'operationId',op.operation_id,'revision',rev,'mode',mode);
end $$;
revoke all on function public.p10_receipt_customer_create_scope(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.p10_receipt_customer_create_scope(uuid,uuid) to service_role;

create function public.p10_receipt_customer_create_step(p_actor uuid,p_receipt uuid,p_identity_hash text,p_contact_hash text,p_coverage_hash text,p_count integer,p_action text,p_remote jsonb default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a jsonb; b jsonb; crm uuid; ident jsonb; e petatoe_p0913.customer_match_reference%rowtype; s public.daftra_integration_settings%rowtype; o petatoe_p0913.customer_operation_ledger%rowtype; m public.p10_receipt_customer_create_operations%rowtype; anchor record; rid bigint; ph text; fp text;
begin
 if p_action not in ('claim','finish','recover') or p_action is null or coalesce(p_identity_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_contact_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_coverage_hash,'') !~ '^[0-9a-f]{64}$' or p_count is null or p_count not between 1 and 2000
 or (p_action='claim' and p_remote is not null) or (p_action<>'claim' and (jsonb_typeof(p_remote) is distinct from 'object' or octet_length(p_remote::text)>5000 or coalesce(p_remote->>'id','') !~ '^[1-9][0-9]{0,14}$')) then raise exception 'P10_CUSTOMER_CREATE_INPUT';end if;
 a:=public.p10_receipt_customer_create_scope(p_actor,p_receipt);crm:=(a->>'customerId')::uuid;
 if not pg_try_advisory_xact_lock(hashtextextended('p0920:customer:'||crm::text,0)) then raise exception 'P10_CUSTOMER_BUSY';end if;
 select * into strict s from public.daftra_integration_settings where singleton for share;
 if s.requested_mode<>'manual' or not petatoe_p0913.controlled_mode_active(s.revision) or exists(select 1 from petatoe_p0913.activation where enabled) then raise exception 'P10_CUSTOMER_CREATE_MODE_HOLD';end if;
 perform 1 from public.user_profiles where id=p_actor and is_active and role='super_admin' for share;if not found then raise exception 'P10_CUSTOMER_SCOPE_DENIED';end if;
 perform 1 from public.p10_contract_receipt_evidence where id=p_receipt and customer_id=crm for share;if not found then raise exception 'P10_CUSTOMER_RECEIPT_SCOPE_HOLD';end if;
 perform 1 from public.customers where id=crm and customer_type is null for share;if not found then raise exception 'P10_CUSTOMER_TYPE_REVIEW_HOLD';end if;
 lock table public.daftra_customer_links in share row exclusive mode;
 b:=public.p10_receipt_customer_create_scope(p_actor,p_receipt);
 if b->>'customerId' is distinct from crm::text or b->>'identityHash' is distinct from p_identity_hash or b->>'contactHash' is distinct from p_contact_hash or (b->>'revision')::bigint is distinct from s.revision then raise exception 'P10_CUSTOMER_IDENTITY_CHANGED';end if;
 ident:=petatoe_p0913.customer_operation_identity(crm);
 if p_action='claim' then
  if b->>'createState' is distinct from 'new' or b->>'linkedId' is not null then return jsonb_build_object('state','held','postAllowed',false);end if;
  -- Independent administrator coverage must match the OAuth scan before a POST.
  select * into e from petatoe_p0913.customer_match_reference where singleton for share;
  if not found or e.settings_revision<>s.revision or e.coverage_sha256 is distinct from p_coverage_hash or e.customer_count is distinct from p_count or e.observed_at>clock_timestamp() or e.expires_at<=clock_timestamp()+interval '2 minutes'
   or not petatoe_p0913.controlled_coverage_fresh() or not exists(select 1 from petatoe_p0913.linked_audit_baseline t where t.settings_revision=s.revision and t.branch_id=1 and t.staff_id=3 and t.role_id=4 and t.permissions @> '[1,3]'::jsonb and t.observed_at<=clock_timestamp() and t.observed_at>clock_timestamp()-interval '13 minutes') then return jsonb_build_object('state','held','postAllowed',false,'reason','P10_CUSTOMER_INDEPENDENT_REFERENCE_HOLD');end if;
  select x.request_id,x.initial_visit_id into anchor from public.p10_contract_receipt_evidence r join public.p10_contract_sessions x on x.contract_id=r.contract_id join public.installation_requests q on q.id=x.request_id and q.customer_id=crm join public.installation_execution_visits v on v.id=x.initial_visit_id and v.installation_request_id=q.id where r.id=p_receipt order by x.ordinal limit 1;
  if not found then raise exception 'P10_CUSTOMER_SESSION_SCOPE_HOLD';end if;
  insert into petatoe_p0913.customer_operation_ledger(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,independent_coverage_sha256,observed_at,expires_at,action_kind)
  values(crm,anchor.request_id,anchor.initial_visit_id,p_actor,s.revision,p_identity_hash,e.coverage_sha256,e.observed_at,e.expires_at,'create') returning * into o;
  for ph in select distinct encode(sha256(convert_to(v,'UTF8')),'hex') from unnest(array[ident->>'primary',ident->>'secondary']) v where v is not null order by 1 loop
   insert into petatoe_p0913.customer_operation_phone_claims(phone_sha256,operation_id) values(ph,o.operation_id);
  end loop;
  insert into public.p10_receipt_customer_create_operations(operation_id,receipt_id,customer_id,contact_hash) values(o.operation_id,p_receipt,crm,p_contact_hash);
  update petatoe_p0913.customer_operation_ledger set state='create_unknown',claimed_at=clock_timestamp() where operation_id=o.operation_id returning * into o;
  return jsonb_build_object('state','create_unknown','operationId',o.operation_id,'postAllowed',true,'dispatchAllowed',false);
 end if;
 if b->>'createState' is distinct from 'create_unknown' or b->>'linkedId' is not null then return jsonb_build_object('state','held','postAllowed',false);end if;
 select * into strict m from public.p10_receipt_customer_create_operations where customer_id=crm and receipt_id=p_receipt and contact_hash=p_contact_hash for update;
 select * into strict o from petatoe_p0913.customer_operation_ledger where operation_id=m.operation_id and state='create_unknown' and settings_revision=s.revision and identity_sha256=p_identity_hash for update;
 if p_action='finish' then
  if o.expires_at<=clock_timestamp() or o.actor_id is distinct from p_actor then return jsonb_build_object('state','held','postAllowed',false);end if;
 else
  -- Unknown POST recovery requires fresh independent observation after the claim.
  select * into e from petatoe_p0913.customer_match_reference where singleton for share;
  if not found or e.settings_revision<>s.revision or e.coverage_sha256 is distinct from p_coverage_hash or e.customer_count is distinct from p_count or e.observed_at<o.claimed_at or e.observed_at>clock_timestamp() or e.expires_at<=clock_timestamp() then return jsonb_build_object('state','held','postAllowed',false,'reason','P10_CUSTOMER_RECOVERY_REFERENCE_HOLD');end if;
 end if;
 rid:=(p_remote->>'id')::bigint;
 if p_remote->>'type' is distinct from '2' or not (p_remote ? 'bn1' and p_remote ? 'bn2') or coalesce(p_remote->>'bn1','')<>'' or coalesce(p_remote->>'bn2','')<>''
 or p_remote->>'branch_id' is distinct from '1' or p_remote->>'suspend' is distinct from '0' or lower(regexp_replace(btrim(p_remote->>'business_name'),'[[:space:]]+',' ','g')) is distinct from ident->>'name'
 or not coalesce((ident->>'primary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false)
 or (ident->>'secondary' is not null and not coalesce((ident->>'secondary') in (petatoe_p0913.customer_operation_phone(p_remote->>'phone1'),petatoe_p0913.customer_operation_phone(p_remote->>'phone2')),false))
 or exists(select 1 from public.daftra_customer_links where crm_id=crm or daftra_id=rid)
 or exists(select 1 from petatoe_p0913.customer_operation_ledger where operation_id<>o.operation_id and remote_id=rid) then raise exception 'P10_CUSTOMER_CREATE_IDENTITY_HOLD';end if;
 fp:=encode(sha256(convert_to(p_remote::text,'UTF8')),'hex');
 update petatoe_p0913.customer_operation_ledger set state='verified',remote_id=rid,remote_evidence_sha256=fp,verified_at=clock_timestamp() where operation_id=o.operation_id;
 insert into public.daftra_customer_links(crm_id,daftra_id,branch_id,linked_by,review_fingerprint) values(crm,rid,1,p_actor,fp);
 update petatoe_p0913.customer_operation_ledger set state='linked',linked_at=clock_timestamp() where operation_id=o.operation_id;
 return jsonb_build_object('state','linked','operationId',o.operation_id,'postAllowed',false,'dispatchAllowed',false);
end $$;
revoke all on function public.p10_receipt_customer_create_step(uuid,uuid,text,text,text,integer,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.p10_receipt_customer_create_step(uuid,uuid,text,text,text,integer,text,jsonb) to service_role;
commit;
