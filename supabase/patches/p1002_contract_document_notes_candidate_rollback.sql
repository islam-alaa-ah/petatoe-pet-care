begin;
do $$begin if exists(select 1 from public.daftra_p0906_operation_ledger l where (l.plan->'intent') ? 'contractSession') then raise exception 'P10_DESCRIPTION_ROLLBACK_BLOCKED';end if;end$$;
drop function public.daftra_p0930_known_customer_documents(uuid,uuid,bigint);
alter function public.p10_known_customer_documents_original(uuid,uuid,bigint) rename to daftra_p0930_known_customer_documents;
grant execute on function public.daftra_p0930_known_customer_documents(uuid,uuid,bigint) to service_role;
drop function petatoe_p0913.build_collection_plan(uuid,uuid,uuid,uuid[],jsonb,text);
alter function petatoe_p0913.p10_collection_plan_original(uuid,uuid,uuid,uuid[],jsonb,text) rename to build_collection_plan;
commit;
