begin;
do $$begin if exists(select 1 from public.p10_contract_templates) then raise exception 'P10_TEMPLATE_ROLLBACK_BLOCKED';end if;end$$;
drop function public.p10_contract_admin_read();
drop function public.p10_contract_template_archive(uuid,bigint);
drop function public.p10_contract_template_save(uuid,bigint,text,integer,jsonb);
drop table public.p10_contract_template_versions,public.p10_contract_templates;
commit;
