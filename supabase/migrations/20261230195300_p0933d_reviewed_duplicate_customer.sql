-- Explicit owner-reviewed duplicate identity group. No live customer seed.
-- The existing financial and customer-link guards remain authoritative.
create table petatoe_p0913.reviewed_duplicate_customer (
 crm_id uuid primary key references public.customers(id) on delete restrict,
 primary_remote_id bigint not null check (primary_remote_id between 1 and 9007199254740991),
 candidate_rows jsonb not null check (case when jsonb_typeof(candidate_rows)='array' then jsonb_array_length(candidate_rows) between 2 and 20 else false end),
 identity_sha256 text not null check (identity_sha256 ~ '^[0-9a-f]{64}$'),
 review_source text not null check (review_source='owner_review'),
 reviewed_at timestamptz not null default clock_timestamp(),
 revoked_at timestamptz
);
alter table petatoe_p0913.reviewed_duplicate_customer enable row level security;
revoke all on table petatoe_p0913.reviewed_duplicate_customer from public,anon,authenticated,service_role;

create function public.daftra_p0933d_reviewed_duplicate_customer_read(p_actor uuid,p_request uuid,p_visit uuid,p_crm uuid)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare a petatoe_p0913.reviewed_duplicate_customer%rowtype;
begin
 if auth.role() is distinct from 'service_role' or p_actor is null or petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit) is not true
 or not exists(select 1 from public.installation_requests where id=p_request and customer_id=p_crm)
 then raise exception 'DUPLICATE_REVIEW_DENIED' using errcode='42501'; end if;
 select * into a from petatoe_p0913.reviewed_duplicate_customer where crm_id=p_crm;
 if not found then return null; end if;
 if a.revoked_at is not null or a.reviewed_at>clock_timestamp()
 or a.identity_sha256 is distinct from encode(sha256(convert_to(petatoe_p0913.customer_operation_identity(p_crm)::text,'UTF8')),'hex')
 or exists(select 1 from jsonb_array_elements(a.candidate_rows) x
    where case when jsonb_typeof(x)='array' then jsonb_array_length(x)<>8
     or jsonb_typeof(x->0) is distinct from 'string' or coalesce(x->>0,'') !~ '^[1-9][0-9]{0,14}$'
     or x->>6 is distinct from '1' or x->>7 is distinct from '0'
    else true end)
 or (select count(distinct x->>0) from jsonb_array_elements(a.candidate_rows) x)<>jsonb_array_length(a.candidate_rows)
 or not exists(select 1 from jsonb_array_elements(a.candidate_rows) x where x->>0=a.primary_remote_id::text)
 or exists(select 1 from public.daftra_customer_links l
   where (l.crm_id=p_crm or exists(select 1 from jsonb_array_elements(a.candidate_rows) x where x->>0=l.daftra_id::text))
   and not (l.crm_id=p_crm and l.daftra_id=a.primary_remote_id and l.branch_id=1))
 then return jsonb_build_object('status','STALE'); end if;
 return jsonb_build_object('primaryId',a.primary_remote_id::text,'rows',a.candidate_rows);
end $function$;
revoke all on function public.daftra_p0933d_reviewed_duplicate_customer_read(uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.daftra_p0933d_reviewed_duplicate_customer_read(uuid,uuid,uuid,uuid) to service_role;

create function public.daftra_p0933d_reviewed_duplicate_match_commit(
 p_actor uuid,p_request_number text,p_request uuid,p_visit uuid,p_crm uuid,
 p_coverage_sha256 text,p_count integer,p_remote jsonb,p_duplicate_approval jsonb)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare a petatoe_p0913.reviewed_duplicate_customer%rowtype; live_approval jsonb; primary_row jsonb; result jsonb;
begin
 if auth.role() is distinct from 'service_role' or p_actor is null or petatoe_p0913.invoice_visit_p0932c(p_actor,p_request,p_visit) is not true
 then raise exception 'DUPLICATE_REVIEW_DENIED' using errcode='42501'; end if;
 perform set_config('lock_timeout','2s',true);
 select * into strict a from petatoe_p0913.reviewed_duplicate_customer where crm_id=p_crm for share;
 live_approval:=public.daftra_p0933d_reviewed_duplicate_customer_read(p_actor,p_request,p_visit,p_crm);
 if live_approval is null or not (live_approval ? 'primaryId') or p_duplicate_approval is distinct from live_approval
 or jsonb_typeof(p_remote) is distinct from 'object' or p_remote->>'id' is distinct from a.primary_remote_id::text
 then raise exception 'DUPLICATE_REVIEW_STALE'; end if;
 select x into strict primary_row from jsonb_array_elements(a.candidate_rows) x where x->>0=a.primary_remote_id::text;
 if primary_row is distinct from jsonb_build_array(p_remote->>'id',p_remote->>'business_name',p_remote->>'first_name',p_remote->>'last_name',p_remote->>'phone1',p_remote->>'phone2',p_remote->>'branch_id',p_remote->>'suspend')
 then raise exception 'DUPLICATE_REVIEW_IDENTITY_CHANGED'; end if;
 -- Preserve every original guard, permission, queue lock and audit record.
 result:=public.daftra_p0925_customer_match_commit(p_actor,p_request_number,p_request,p_visit,p_crm,p_coverage_sha256,p_count,p_remote);
 if result->>'state' is distinct from 'linked'
 or public.daftra_p0933d_reviewed_duplicate_customer_read(p_actor,p_request,p_visit,p_crm) is distinct from live_approval
 then raise exception 'DUPLICATE_REVIEW_LINK_HOLD'; end if;
 return result;
end $function$;
revoke all on function public.daftra_p0933d_reviewed_duplicate_match_commit(uuid,text,uuid,uuid,uuid,text,integer,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.daftra_p0933d_reviewed_duplicate_match_commit(uuid,text,uuid,uuid,uuid,text,integer,jsonb,jsonb) to service_role;
