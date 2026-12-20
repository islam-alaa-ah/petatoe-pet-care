begin;
do $$
declare base jsonb; p jsonb; a jsonb;b jsonb; r jsonb; cid uuid; did uuid:=gen_random_uuid(); review_id uuid:=gen_random_uuid(); op uuid:=gen_random_uuid(); s1 public.p10_contract_sessions%rowtype;s2 public.p10_contract_sessions%rowtype; start_day date:=(now() at time zone 'Asia/Riyadh')::date+310; paid numeric; ck text;
begin
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000001',false);
 select payload into strict base from public.p10_contract_drafts where id='70000000-0000-4000-8000-000000000001';
 a:=(base->'sessions'->0)||jsonb_build_object('date',start_day,'time','12:00');b:=a||jsonb_build_object('date',start_day+1);
 p:=base||jsonb_build_object('name','Partial settlement fixture','start_date',start_day,'end_date',start_day+10,'expected_total','230.00','sessions',jsonb_build_array(a,b),'initial_receipts','[]'::jsonb);
 update public.p10_contract_release_gate set booking_ready=true;
 perform public.p10_contract_save_draft(did,0,p);r:=public.p10_contract_approve(did,1);cid:=(r->>'contract_id')::uuid;
 select * into strict s1 from public.p10_contract_sessions where contract_id=cid and ordinal=1;
 select * into strict s2 from public.p10_contract_sessions where contract_id=cid and ordinal=2;
 update public.installation_execution_visits set selected_for_execution_at=now() where id=s1.initial_visit_id;
 update public.p10_contract_capture_gate set evidence_capture_ready=true;
 perform public.p10_contract_financial_submit(gen_random_uuid(),cid,'receipt_evidence',jsonb_build_object('amount','100.00','received_date',(now() at time zone 'Asia/Riyadh')::date,'method','cash','reference','PARTIAL-SETTLEMENT-FIX','treasury_label','Fixture','actual_received',true));
 select sum(amount) into paid from public.p10_contract_receipt_evidence where contract_id=cid;
 perform public.p10_contract_financial_submit(review_id,cid,'settlement_review','{"kind":"cancel","reason":"fixture pending settlement"}');
 update public.p10_contract_operational_gate set ready=true;
 r:=public.p10_contract_operational_submit(op,cid,'hold_for_settlement',jsonb_build_object('review_id',review_id));
 if r->>'state'<>'paused' or r->>'session_count'<>'1' or r->>'settlement_pending'<>'true' or r->>'refund_created'<>'false' or public.p10_contract_operational_submit(op,cid,'hold_for_settlement',jsonb_build_object('review_id',review_id))<>r then raise exception 'P10_PARTIAL_HOLD_WRONG';end if;
 if (select request_ids from public.p10_contract_operational_holds where contract_id=cid) is distinct from array[s2.request_id] or (select status from public.customer_contracts where id=cid)<>'نشط' then raise exception 'P10_PARTIAL_SCOPE_WRONG';end if;
 begin update public.installation_requests set status=status where id=s2.request_id;raise exception 'EXPECTED_HELD';exception when check_violation then if sqlerrm<>'P10_CONTRACT_APPOINTMENT_HELD' then raise;end if;end;
 -- Started session remains writable through original engine and can be invoiced.
 update public.installation_requests set status=status where id=s1.request_id;
 select conname into strict ck from pg_constraint where conrelid='public.p10_contract_release_gate'::regclass and contype='c' and pg_get_constraintdef(oid) like '%NOT financial_ready%';
 execute format('alter table public.p10_contract_release_gate drop constraint %I',ck);
 update public.p10_contract_release_gate set financial_ready=true;
 update public.p10_session_invoice_gate set ready=true;
 if public.p10_contract_confirmation_policy(s1.request_id)->>'invoice_ready'<>'true' or public.p10_contract_confirmation_policy(s2.request_id)->>'invoice_ready'<>'false' then raise exception 'P10_PARTIAL_INVOICE_SCOPE_WRONG';end if;
 if (select sum(amount) from public.p10_contract_receipt_evidence where contract_id=cid)<>paid or (select contract_value from public.customer_contracts where id=cid)<>230 then raise exception 'P10_PARTIAL_FINANCIAL_CHANGE';end if;
 begin perform public.p10_contract_operational_submit(gen_random_uuid(),cid,'resume','{}');raise exception 'EXPECTED_REVIEW_OPEN';exception when others then if sqlerrm<>'P10_SETTLEMENT_REVIEW_OPEN' then raise;end if;end;
 perform public.p10_contract_financial_submit(gen_random_uuid(),cid,'withdraw_review',jsonb_build_object('review_id',review_id));
 r:=public.p10_contract_operational_submit(gen_random_uuid(),cid,'resume','{}');
 if r->>'state'<>'resumed' or exists(select 1 from public.p10_contract_operational_holds where contract_id=cid) then raise exception 'P10_PARTIAL_RESUME_WRONG';end if;
 update public.installation_requests set status=status where id=s2.request_id;
 raise notice 'P10_PARTIAL_SETTLEMENT_HOLD_FIXTURE_PASS';
end $$;
rollback;
