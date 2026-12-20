begin;
do $$begin if exists(select 1 from public.p10_receipt_dispatch) or exists(select 1 from public.p10_receipt_routes) then raise exception 'P10_DISPATCH_ROLLBACK_BLOCKED';end if;end$$;
drop function public.p10_receipt_dispatch_read(uuid);
drop function public.p10_receipt_runtime_context(uuid,uuid);
drop function public.p10_receipt_dispatch_verify(uuid,uuid,jsonb);
drop function public.p10_receipt_dispatch_claim(uuid,jsonb);
drop table public.p10_receipt_dispatch,public.p10_receipt_routes,public.p10_receipt_dispatch_gate;
commit;
