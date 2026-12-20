-- Candidate: atomic contract approval and actual receipt evidence. No external financial write.
begin;
alter function public.p10_contract_approve(uuid,bigint) rename to p10_contract_approve_booking_internal;
revoke all on function public.p10_contract_approve_booking_internal(uuid,bigint) from public,anon,authenticated,service_role;
create function public.p10_contract_approve(p_id uuid,p_revision bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.p10_contract_drafts%rowtype; receipts jsonb; item jsonb; r jsonb; cid uuid; receipt_ids jsonb:='[]'::jsonb; total numeric; cnt integer;
begin
 perform public.p10_assert_admin();
 select * into d from public.p10_contract_drafts where id=p_id and actor_id=auth.uid() for update;
 if not found then raise exception 'P10_DRAFT_NOT_FOUND';end if;
 receipts:=coalesce(d.payload->'initial_receipts','[]'::jsonb);
 if jsonb_typeof(receipts) is distinct from 'array' or jsonb_array_length(receipts)>20 then raise exception 'P10_INVALID_INITIAL_RECEIPTS';end if;
 if d.approved_contract_id is not null then
  select evidence into r from public.p10_contract_events where contract_id=d.approved_contract_id and event_type='approved' order by id limit 1;
  if r is null then raise exception 'P10_APPROVAL_EVIDENCE_MISSING';end if;
  return r||jsonb_build_object('contract_id',d.approved_contract_id,'state','approved','remote_payments_created',false);
 end if;
 if d.revision is distinct from p_revision then raise exception 'P10_STALE_DRAFT';end if;
 if jsonb_array_length(receipts)>0 and not exists(select 1 from public.p10_contract_capture_gate where singleton and evidence_capture_ready) then raise exception 'P10_CAPTURE_RELEASE_HOLD';end if;
 for item in select value from jsonb_array_elements(receipts) loop
  if jsonb_typeof(item) is distinct from 'object' or coalesce(item->>'id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'P10_INVALID_INITIAL_RECEIPT_ID';end if;
 end loop;
 if jsonb_array_length(receipts)<>(select count(distinct (x->>'id')::uuid) from jsonb_array_elements(receipts) x) then raise exception 'P10_DUPLICATE_INITIAL_RECEIPT';end if;
 r:=public.p10_contract_approve_booking_internal(p_id,p_revision);cid:=(r->>'contract_id')::uuid;
 for item in select value from jsonb_array_elements(receipts) loop
  perform public.p10_contract_financial_submit((item->>'id')::uuid,cid,'receipt_evidence',item-'id');
  receipt_ids:=receipt_ids||jsonb_build_array(item->>'id');
 end loop;
 select coalesce(sum(e.amount),0),count(*) into total,cnt from public.p10_contract_receipt_evidence e where e.contract_id=cid;
 if cnt<>jsonb_array_length(receipts) then raise exception 'P10_INITIAL_RECEIPT_READBACK';end if;
 update public.p10_contract_events set evidence=evidence||jsonb_build_object('receipt_count',cnt,'receipt_ids',receipt_ids,'declared_received',total,'remote_payments_created',false)
 where contract_id=cid and event_type='approved';
 return r||jsonb_build_object('receipt_count',cnt,'receipt_ids',receipt_ids,'declared_received',total,'remote_payments_created',false);
end $$;
revoke all on function public.p10_contract_approve(uuid,bigint) from public,anon,authenticated,service_role;
grant execute on function public.p10_contract_approve(uuid,bigint) to authenticated;
commit;
