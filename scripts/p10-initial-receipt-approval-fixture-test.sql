begin;
do $$
declare base jsonb; session jsonb; p jsonb; a jsonb; b jsonb; d uuid:=gen_random_uuid(); d2 uuid:=gen_random_uuid(); d3 uuid:=gen_random_uuid(); cid uuid; res jsonb; before_count integer; future_day date:=(now() at time zone 'Asia/Riyadh')::date+200; original_receipts integer;
begin
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000001',false);
 select payload into strict base from public.p10_contract_drafts where id='70000000-0000-4000-8000-000000000001';
 session:=(base->'sessions'->0)||jsonb_build_object('date',future_day,'time','14:00');
 a:=jsonb_build_object('id',gen_random_uuid(),'amount','40.00','received_date',(now() at time zone 'Asia/Riyadh')::date-1,'method','cash','reference','INITIAL-FIX-A','treasury_label','Fixture','actual_received',true);
 b:=a||jsonb_build_object('id',gen_random_uuid(),'amount','75.00','reference','INITIAL-FIX-B','method','bank','received_date',date_trunc('month',now() at time zone 'Asia/Riyadh')::date-1);
 p:=base||jsonb_build_object('name','Initial receipt fixture','start_date',future_day,'end_date',future_day+10,'expected_total','115.00','sessions',jsonb_build_array(session),'initial_receipts',jsonb_build_array(a,b));
 if has_function_privilege('authenticated','public.p10_contract_approve_booking_internal(uuid,bigint)','EXECUTE') or has_function_privilege('anon','public.p10_contract_approve(uuid,bigint)','EXECUTE') then raise exception 'P10_INITIAL_GRANT_LEAK';end if;
 select count(*) into before_count from public.installation_requests;
 select count(*) into original_receipts from public.p10_contract_receipt_evidence;
 update public.p10_contract_release_gate set booking_ready=true;
 perform public.p10_contract_save_draft(d,0,p);
 begin perform public.p10_contract_approve(d,1);raise exception 'EXPECTED_CAPTURE_HOLD';exception when others then if sqlerrm<>'P10_CAPTURE_RELEASE_HOLD' then raise;end if;end;
 if (select count(*) from public.installation_requests)<>before_count then raise exception 'P10_INITIAL_GATE_SIDE_EFFECT';end if;
 update public.p10_contract_capture_gate set evidence_capture_ready=true;
 res:=public.p10_contract_approve(d,1);cid:=(res->>'contract_id')::uuid;
 if res->>'receipt_count'<>'2' or (res->>'declared_received')::numeric<>115 or res->>'remote_payments_created'<>'false' or (select count(*) from public.installation_requests)<>before_count+1 then raise exception 'P10_INITIAL_APPROVAL_WRONG';end if;
 if (select sum(e.amount) from public.p10_contract_receipt_evidence e where e.contract_id=cid)<>115 or exists(select 1 from public.p10_contract_sessions s join public.installation_requests r on r.id=s.request_id where s.contract_id=cid and (s.payment_kind<>'credit' or r.amount_collected<>0)) then raise exception 'P10_INITIAL_CREDIT_WRONG';end if;
 if not exists(select 1 from public.p10_contract_receipt_evidence e where e.contract_id=cid and e.id=(a->>'id')::uuid and e.received_date=(a->>'received_date')::date) or not exists(select 1 from public.p10_contract_receipt_evidence e where e.contract_id=cid and e.id=(b->>'id')::uuid and e.received_date=(b->>'received_date')::date) then raise exception 'P10_INITIAL_BACKDATED_RECEIPT_WRONG';end if;
 res:=public.p10_contract_approve(d,1);
 if res->>'receipt_count'<>'2' or (select count(*) from public.p10_contract_receipt_evidence)<>original_receipts+2 then raise exception 'P10_INITIAL_REPLAY_WRONG';end if;
 -- Failure after one receipt must roll back the entire approval and both bookings and receipts.
 p:=p||jsonb_build_object('sessions',jsonb_build_array(session||jsonb_build_object('date',future_day+1)),'initial_receipts',jsonb_build_array(a||jsonb_build_object('id',gen_random_uuid(),'reference','INITIAL-FIX-C'),b||jsonb_build_object('id',gen_random_uuid(),'reference','INITIAL-FIX-D','amount','76.00')));
 perform public.p10_contract_save_draft(d2,0,p);
 begin perform public.p10_contract_approve(d2,1);raise exception 'EXPECTED_EXCESS';exception when others then if sqlerrm<>'P10_RECEIPT_EXCEEDS_CONTRACT' then raise;end if;end;
 if (select count(*) from public.installation_requests)<>before_count+1 or (select count(*) from public.p10_contract_receipt_evidence)<>original_receipts+2 or exists(select 1 from public.p10_contract_drafts where id=d2 and approved_contract_id is not null) then raise exception 'P10_INITIAL_ROLLBACK_WRONG';end if;
 update public.p10_contract_capture_gate set evidence_capture_ready=false;
 p:=p||jsonb_build_object('initial_receipts','[]'::jsonb);
 perform public.p10_contract_save_draft(d3,0,p);
 res:=public.p10_contract_approve(d3,1);
 if res->>'receipt_count'<>'0' or (select count(*) from public.installation_requests)<>before_count+2 then raise exception 'P10_UNPAID_APPROVAL_WRONG';end if;
 raise notice 'P10_INITIAL_RECEIPT_APPROVAL_FIXTURE_PASS';
end $$;
rollback;
