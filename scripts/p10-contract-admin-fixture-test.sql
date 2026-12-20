do $$
declare template uuid:='a0000000-0000-4000-8000-000000000001'; s jsonb; r jsonb;
begin
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000001',false);
 s:='[{"duration":60,"discount":"0.00","customer_id":"DO-NOT-COPY","date":"2027-02-01","services":[{"service_type_id":"40000000-0000-4000-8000-000000000001","quantity":2,"unit_price":"100.00","note":"DO-NOT-COPY"}]}]'::jsonb;
 r:=public.p10_contract_template_save(template,0,'Fixture template',90,s);
 if r->>'revision'<>'1' or r::text like '%DO-NOT-COPY%' then raise exception 'P10_TEMPLATE_SNAPSHOT_WRONG';end if;
 r:=public.p10_contract_template_save(template,0,'Fixture template',90,s);
 if r->>'revision'<>'1' then raise exception 'P10_TEMPLATE_REPLAY_WRONG';end if;
 r:=public.p10_contract_template_save(template,1,'Fixture template v2',90,s);
 if r->>'revision'<>'2' then raise exception 'P10_TEMPLATE_VERSION_WRONG';end if;
 r:=public.p10_contract_template_archive(template,2);
 if r->>'archived'<>'true' or (select count(*) from public.p10_contract_template_versions where template_id=template)<>3 then raise exception 'P10_TEMPLATE_ARCHIVE_WRONG';end if;
 r:=public.p10_contract_admin_read();
 if r->'counts'->>'sessions'<>'2' or jsonb_array_length(r->'sessions')<>2 then raise exception 'P10_ADMIN_READ_WRONG';end if;
 perform set_config('p10.actor','10000000-0000-4000-8000-000000000002',false);
 begin perform public.p10_contract_admin_read();raise exception 'EXPECTED_DENIAL';exception when insufficient_privilege then null;end;
 raise notice 'P10_ADMIN_FIXTURE_PASS';
end $$;
