-- Candidate only. Install after all P10 tables/guards; verify the P09 production hashes in
-- p1002_contract_document_notes_precheck.sql before production installation.
begin;
-- Preserve the original builder as an owner-only internal function.
alter function petatoe_p0913.build_collection_plan(uuid,uuid,uuid,uuid[],jsonb,text) rename to p10_collection_plan_original;
revoke all on function petatoe_p0913.p10_collection_plan_original(uuid,uuid,uuid,uuid[],jsonb,text) from public,anon,authenticated,service_role;
create function petatoe_p0913.build_collection_plan(p_issue uuid,p_request uuid,p_visit uuid,p_visits uuid[],s jsonb,p_hash text) returns jsonb
language plpgsql stable set search_path='' as $$
declare p jsonb; session_row public.p10_contract_sessions%rowtype; contract_no text; customer uuid; session_count integer;
begin
 p:=petatoe_p0913.p10_collection_plan_original(p_issue,p_request,p_visit,p_visits,s,p_hash);
 select * into session_row from public.p10_contract_sessions where request_id=p_request;
 if not found then return p;end if;
 select c.contract_number,c.customer_id into strict contract_no,customer from public.customer_contracts c where c.id=session_row.contract_id;
 select count(*) into session_count from public.p10_contract_sessions x where x.contract_id=session_row.contract_id;
 if coalesce(contract_no,'') !~ '^[A-Za-z0-9/_-]{1,64}$' or session_count not between 1 and 120 or session_row.ordinal not between 1 and session_count
 or p_visit is distinct from session_row.initial_visit_id or p_visits is distinct from array[session_row.initial_visit_id]
 or s->>'customerId' is distinct from customer::text
 or p#>>'{intent,roundingContract}' is distinct from 'EXPANDED_COLLECTION_V4'
 or p->'paymentEvents' is distinct from '[]'::jsonb or (p#>>'{intent,collected}')::numeric is distinct from 0::numeric
 or (p#>>'{intent,gross}')::numeric is distinct from session_row.agreed_value
 or (p#>>'{intent,outstanding}')::numeric is distinct from session_row.agreed_value
 or coalesce(p#>>'{intent,reference}','') !~ '^PETATOE-[a-f0-9]{64}$'
 or (p->'intent') ? 'contractSession' then raise exception 'P10_CONTRACT_SESSION_REFERENCE_HOLD';end if;
 return jsonb_set(p,'{intent,contractSession}',jsonb_build_object('contractNumber',contract_no,'ordinal',session_row.ordinal,'sessionCount',session_count),true);
end $$;
revoke all on function petatoe_p0913.build_collection_plan(uuid,uuid,uuid,uuid[],jsonb,text) from public,anon,authenticated,service_role;

-- The existing same-day guard returns only proven completed invoices. Enrich that result
-- from its immutable completed ledger plan, never from the current editable contract.
alter function public.daftra_p0930_known_customer_documents(uuid,uuid,bigint) rename to p10_known_customer_documents_original;
revoke all on function public.p10_known_customer_documents_original(uuid,uuid,bigint) from public,anon,authenticated,service_role;
create function public.daftra_p0930_known_customer_documents(p_actor uuid,p_issue uuid,p_revision bigint) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare p jsonb; inv jsonb; output jsonb:='[]'::jsonb; meta jsonb; matches integer;
begin
 -- Original guard retains its actor/service role, revision, snapshot and customer scope validation.
 p:=public.p10_known_customer_documents_original(p_actor,p_issue,p_revision);
 if jsonb_typeof(p->'invoices') is distinct from 'array' then raise exception 'P10_KNOWN_DOCUMENT_SHAPE_HOLD';end if;
 for inv in select value from jsonb_array_elements(p->'invoices') loop
  select count(*),max((l.plan#>'{intent,contractSession}')::text)::jsonb into matches,meta
  from public.daftra_p0906_operation_ledger l
  where l.state='complete' and l.remote_id::text=inv->>'id' and l.plan#>>'{intent,reference}'=inv->>'reference'
  and (l.plan->'intent') ? 'contractSession';
  if matches>1 then raise exception 'P10_KNOWN_CONTRACT_DOCUMENT_AMBIGUOUS';end if;
  if matches=1 then inv:=inv||jsonb_build_object('contractSession',meta);end if;
  output:=output||jsonb_build_array(inv);
 end loop;
 return jsonb_set(p,'{invoices}',output,false);
end $$;
revoke all on function public.daftra_p0930_known_customer_documents(uuid,uuid,bigint) from public,anon,authenticated,service_role;
grant execute on function public.daftra_p0930_known_customer_documents(uuid,uuid,bigint) to service_role;
commit;
