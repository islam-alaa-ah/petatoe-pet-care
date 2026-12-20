-- Only before any approved contract has initial receipt evidence.
begin;
do $$begin
 if exists(select 1 from public.p10_contract_drafts where approved_contract_id is not null and jsonb_array_length(coalesce(payload->'initial_receipts','[]'::jsonb))>0) then raise exception 'P10_INITIAL_RECEIPT_ROLLBACK_BLOCKED';end if;
end$$;
drop function public.p10_contract_approve(uuid,bigint);
alter function public.p10_contract_approve_booking_internal(uuid,bigint) rename to p10_contract_approve;
grant execute on function public.p10_contract_approve(uuid,bigint) to authenticated;
commit;
