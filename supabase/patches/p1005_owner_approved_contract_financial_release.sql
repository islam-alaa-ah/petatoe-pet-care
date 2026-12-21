-- Owner-approved global P10 release, 2026-12-21.
-- First actual receipt/session acceptance deferred to real operations.
-- Does not enable account refunds, alter P09 or issue any document.
begin;
do $release$
begin
 if not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready and not financial_ready)
 or not exists(select 1 from public.p10_receipt_dispatch_gate where singleton and not ready)
 or not exists(select 1 from public.p10_session_invoice_gate where singleton and not ready)
 or to_regnamespace('petatoe_p10_acceptance') is not null
 or (select count(*) from public.p10_receipt_routes where approved and branch_id=1)<>3
 or exists(select 1 from public.customer_contracts)
 or exists(select 1 from public.p10_contract_receipt_evidence)
 or exists(select 1 from public.p10_receipt_dispatch)
 or exists(select 1 from petatoe_p10_refund.operations)
 then raise exception 'P1005_RELEASE_BASELINE_CHANGED';end if;
 if not exists(select 1 from pg_constraint where conrelid='public.p10_contract_release_gate'::regclass and conname='p10_contract_release_gate_financial_ready_check' and pg_get_constraintdef(oid)='CHECK ((NOT financial_ready))') then raise exception 'P1005_RELEASE_LOCK_CHANGED';end if;
 -- Replace the development-only false constraint with an operational invariant.
 alter table public.p10_contract_release_gate drop constraint p10_contract_release_gate_financial_ready_check;
 alter table public.p10_contract_release_gate add constraint p10_contract_release_gate_financial_ready_check check(not financial_ready or booking_ready);
 update public.p10_contract_release_gate set financial_ready=true where singleton;
 update public.p10_receipt_dispatch_gate set ready=true where singleton;
 update public.p10_session_invoice_gate set ready=true where singleton;
 if not exists(select 1 from public.p10_contract_release_gate where singleton and booking_ready and financial_ready)
 or not exists(select 1 from public.p10_receipt_dispatch_gate where singleton and ready)
 or not exists(select 1 from public.p10_session_invoice_gate where singleton and ready)
 then raise exception 'P1005_RELEASE_VERIFY_FAILED';end if;
end $release$;
commit;
-- Emergency disable: update the three gate fields above to false in one
-- transaction, preserving booking_ready and existing financial evidence.
-- Never delete or resend unknown operations.
