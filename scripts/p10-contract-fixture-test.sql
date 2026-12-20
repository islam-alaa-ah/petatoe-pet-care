-- Fixture tests only; no connection to real PETATOE or Daftra.
do $$
declare p jsonb; s jsonb; d uuid:='70000000-0000-4000-8000-000000000001'; d2 uuid:='70000000-0000-4000-8000-000000000002'; r jsonb;
begin
 if has_table_privilege('authenticated','public.p10_contract_drafts','SELECT') or has_function_privilege('anon','public.p10_contract_approve(uuid,bigint)','EXECUTE') then raise exception 'P10_PRIVILEGE_LEAK';end if;
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000002',false);
 begin perform public.p10_contract_workspace();raise exception 'EXPECTED_DENIAL';exception when insufficient_privilege then null;end;
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000001',false);
 s:='{"date":"2027-01-03","time":"12:00","team_id":"60000000-0000-4000-8000-000000000001","car_id":"50000000-0000-4000-8000-000000000001","duration":60,"discount":"0.00","expected_total":"115.00","services":[{"service_type_id":"40000000-0000-4000-8000-000000000001","quantity":1,"unit_price":"100.00"}]}'::jsonb;
 p:=jsonb_build_object('customer_id','30000000-0000-4000-8000-000000000001','neighborhood_id','20000000-0000-4000-8000-000000000001','name','Fixture contract','start_date','2027-01-01','end_date','2027-03-31','expected_total','230.00','sessions',jsonb_build_array(s,s||jsonb_build_object('date','2027-01-10')));
 r:=public.p10_contract_save_draft(d,0,p);
 if r->>'revision'<>'1' or (select count(*) from public.installation_requests)<>0 then raise exception 'DRAFT_WRONG';end if;
 r:=public.p10_contract_save_draft(d,0,p);
 if r->>'revision'<>'1' then raise exception 'DRAFT_REPLAY_WRONG';end if;
 begin perform public.p10_contract_save_draft(d,0,p||jsonb_build_object('name','Changed'));raise exception 'EXPECTED_STALE';exception when others then if sqlerrm<>'P10_STALE_DRAFT' then raise;end if;end;
 begin perform public.p10_contract_approve(d,1);raise exception 'EXPECTED_HOLD';exception when others then if sqlerrm<>'P10_BOOKING_RELEASE_HOLD' then raise;end if;end;
 -- Explicitly enable only in this disposable fixture to exercise candidate SQL.
 update public.p10_contract_release_gate set booking_ready=true;
 r:=public.p10_contract_approve(d,1);
 if r->>'session_count'<>'2' or (select count(*) from public.installation_requests)<>2 or (select count(*) from public.installation_execution_visits)<>2 or (select count(*) from public.p10_contract_sessions)<>2 or exists(select 1 from public.installation_requests where amount_collected<>0 or quotation_id is not null) then raise exception 'ATOMIC_APPROVAL_WRONG';end if;
 r:=public.p10_contract_approve(d,1);
 if r->>'session_count'<>'2' or (select count(*) from public.installation_requests)<>2 then raise exception 'APPROVAL_REPLAY_WRONG';end if;
 p:=p||jsonb_build_object('sessions',jsonb_build_array(s||jsonb_build_object('date','2027-01-17'),s));
 perform public.p10_contract_save_draft(d2,0,p);
 begin perform public.p10_contract_approve(d2,1);raise exception 'EXPECTED_CONFLICT';exception when unique_violation then null;end;
 if (select count(*) from public.installation_requests)<>2 or (select count(*) from public.customer_contracts)<>1 or exists(select 1 from public.p10_contract_drafts where id=d2 and approved_contract_id is not null) then raise exception 'PARTIAL_BOOKING_NOT_ROLLED_BACK';end if;
 update public.p10_contract_release_gate set booking_ready=false;
 raise notice 'P10_FIXTURE_PASS: denial, draft, replay, stale, hold, atomic booking, replay, conflict rollback; productionWrites=false';
end $$;
