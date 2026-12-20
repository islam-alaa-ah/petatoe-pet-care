begin;
do $$
declare cid uuid; s public.p10_contract_sessions%rowtype; protected public.p10_contract_sessions%rowtype; ordinary uuid; issue uuid; ordinary_issue uuid; actor uuid:='10000000-0000-4000-8000-000000000001'; review_id uuid:=gen_random_uuid(); op uuid:=gen_random_uuid(); payload jsonb; item jsonb; result jsonb; prior_date date; old_value numeric; old_receipts integer;
begin
 perform set_config('p10.actor',actor::text,false);
 select approved_contract_id into cid from public.p10_contract_drafts where id='70000000-0000-4000-8000-000000000001';
 select * into strict s from public.p10_contract_sessions where contract_id=cid and ordinal=2;
 select * into strict protected from public.p10_contract_sessions where contract_id=cid and ordinal=1;
 select id into ordinary from public.installation_requests r where not exists(select 1 from public.p10_contract_sessions x where x.request_id=r.id) limit 1;
 if ordinary is null then raise exception 'P10_ORDINARY_FIXTURE_REQUIRED';end if;
 -- Queue guard is already installed; enable financial only within rollback fixture to create a credit issue.
 execute (select format('alter table public.p10_contract_release_gate drop constraint %I',conname) from pg_constraint where conrelid='public.p10_contract_release_gate'::regclass and contype='c' and pg_get_constraintdef(oid) like '%NOT financial_ready%');
 update public.p10_contract_release_gate set financial_ready=true,booking_ready=true;
 update public.p10_session_invoice_gate set ready=true;
 insert into public.daftra_invoice_issue_requests(request_id,anchor_visit_id,visit_ids,snapshot) values(protected.request_id,protected.initial_visit_id,array[protected.initial_visit_id],jsonb_build_object('roundingContract','EXPANDED_COLLECTION_V4','receipts','[]'::jsonb,'cumulativeCollectionInformational',0,'gross',protected.agreed_value)) returning id into issue;
 insert into public.daftra_invoice_issue_requests(request_id,snapshot) values(ordinary,'{}') returning id into ordinary_issue;
 if has_function_privilege('service_role','public.p10_p0928_later_collection_internal(uuid,uuid,bigint,text,jsonb)','EXECUTE') or has_function_privilege('authenticated','public.daftra_p0928_later_collection_port(uuid,uuid,bigint,text,jsonb)','EXECUTE') then raise exception 'P10_LATER_GRANT_LEAK';end if;
 result:=public.daftra_p0928_later_collection_port(actor,issue,1,'status',null);
 if result->>'canSend'<>'false' then raise exception 'P10_LATER_STATUS_WRONG';end if;
 begin perform public.daftra_p0928_later_collection_port(actor,issue,1,'claim','{}');raise exception 'EXPECTED_CLAIM';exception when check_violation then if sqlerrm<>'P10_CONTRACT_LATER_COLLECTION_FORBIDDEN' then raise;end if;end;
 begin perform public.daftra_p0928_later_collection_port(actor,issue,1,'finalize','{}');raise exception 'EXPECTED_FINALIZE';exception when check_violation then if sqlerrm<>'P10_CONTRACT_LATER_COLLECTION_FORBIDDEN' then raise;end if;end;
 begin insert into petatoe_p0913.later_collection_receipts(issue,amount) values(issue,1);raise exception 'EXPECTED_LEDGER';exception when check_violation then if sqlerrm<>'P10_CONTRACT_LATER_COLLECTION_FORBIDDEN' then raise;end if;end;
 perform public.daftra_p0928_later_collection_port(actor,ordinary_issue,1,'claim','{}');
 if (select count(*) from petatoe_p0913.later_collection_receipts l where l.issue=ordinary_issue)<>1 then raise exception 'P10_ORDINARY_LATER_CHANGED';end if;
 -- Remove fixture issue before review; the started first session remains protected.
 delete from public.daftra_invoice_issue_requests q where q.id=issue;
 select scheduled_date into prior_date from public.installation_requests where id=s.request_id;
 select contract_value into old_value from public.customer_contracts where id=cid;
 select count(*) into old_receipts from public.p10_contract_receipt_evidence where contract_id=cid;
 perform public.p10_contract_financial_submit(review_id,cid,'settlement_review','{"kind":"amend","reason":"fixture schedule amendment"}');
 result:=public.p10_contract_alerts(90);
 if not exists(select 1 from jsonb_array_elements(result->'alerts') a where a->>'kind'='open_review' and a->>'ref'=review_id::text) or not exists(select 1 from jsonb_array_elements(result->'alerts') a where a->>'kind'='receipt_not_dispatched') then raise exception 'P10_ALERT_MISSING';end if;
 item:=jsonb_build_object('session_id',s.id,'date','2027-01-12','time','16:00','team_id',s.team_id,'car_id',s.car_id);
 payload:=jsonb_build_object('review_id',review_id,'rows',jsonb_build_array(item));
 begin perform public.p10_contract_schedule_amend(op,cid,payload);raise exception 'EXPECTED_GATE';exception when others then if sqlerrm<>'P10_OPERATIONAL_RELEASE_HOLD' then raise;end if;end;
 update public.p10_contract_operational_gate set ready=true;
 begin perform public.p10_contract_schedule_amend(op,cid,jsonb_build_object('review_id',review_id,'rows',jsonb_build_array(item,item||jsonb_build_object('session_id',protected.id))));raise exception 'EXPECTED_PROTECTED';exception when others then if sqlerrm<>'P10_SESSION_STARTED_OR_COMPLEX' then raise;end if;end;
 if (select scheduled_date from public.installation_requests where id=s.request_id)<>prior_date then raise exception 'P10_AMEND_PARTIAL_WRITE';end if;
 result:=public.p10_contract_schedule_amend(op,cid,payload);
 if result->>'state'<>'schedule_amended' or result->>'financial_changes'<>'false' or public.p10_contract_schedule_amend(op,cid,payload)<>result or (select scheduled_date from public.installation_requests where id=s.request_id)<>'2027-01-12'::date then raise exception 'P10_AMEND_WRONG';end if;
 if (select contract_value from public.customer_contracts where id=cid)<>old_value or (select count(*) from public.p10_contract_receipt_evidence where contract_id=cid)<>old_receipts then raise exception 'P10_AMEND_FINANCIAL_CHANGE';end if;
 result:=public.p10_contract_alerts(90);
 if exists(select 1 from jsonb_array_elements(result->'alerts') a where a->>'kind'='open_review' and a->>'ref'=review_id::text) then raise exception 'P10_ALERT_STALE';end if;
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000002',false);
 begin perform public.p10_contract_alerts(14);raise exception 'EXPECTED_ALERT_DENIAL';exception when insufficient_privilege then null;end;
 begin perform public.p10_contract_schedule_amend(gen_random_uuid(),cid,payload);raise exception 'EXPECTED_AMEND_DENIAL';exception when insufficient_privilege then null;end;
 raise notice 'P10_LATER_COLLECTION_AMENDMENT_ALERTS_FIXTURE_PASS';
end $$;
rollback;
