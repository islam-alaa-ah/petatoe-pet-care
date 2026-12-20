#!/usr/bin/env bash
# Disposable database only. Never use production secrets or DB connection.
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=fixture PGPASSWORD=fixture
psql -v ON_ERROR_STOP=1 -f scripts/p10-contract-fixture.sql >/dev/null
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
patches=(
  supabase/patches/p1002_contracts_foundation_candidate.sql
  supabase/patches/p1002_contracts_slot_guard_candidate.sql
  supabase/patches/p1002_contracts_admin_candidate.sql
  supabase/patches/p1002_contracts_lifecycle_candidate.sql
  supabase/patches/p1002_contracts_appointment_markers_candidate.sql
  supabase/patches/p1002_contracts_finance_evidence_candidate.sql
  supabase/patches/p1002_contracts_operational_candidate.sql
  supabase/patches/p1002_receipt_dispatch_candidate.sql
  supabase/patches/p1002_initial_receipt_approval_candidate.sql
  supabase/patches/p1002_contract_session_credit_candidate.sql
  supabase/patches/p1002_contracts_protection_alerts_candidate.sql
  supabase/patches/p1002_contracts_calendar_permissions_candidate.sql
  supabase/patches/p1002_contracts_value_amend_candidate.sql
  supabase/patches/p1002_contract_settlement_evidence_candidate.sql
  supabase/patches/p1002_contract_document_notes_candidate.sql
)
# Capture exact schema baseline without non-deterministic pg_dump restriction keys.
schema_snapshot(){
 docker exec "${P10_DB_CONTAINER:?CI PostgreSQL service container required}" pg_dump -U postgres -d fixture --schema-only --no-comments | sed -E '/^\\(un)?restrict /d' > "$1"
}
data_snapshot(){
 psql -At -v ON_ERROR_STOP=1 -c "select jsonb_build_object('contracts',(select count(*) from public.customer_contracts),'requests',(select count(*) from public.installation_requests),'visits',(select count(*) from public.installation_execution_visits),'invoices',(select count(*) from public.sales_invoices),'users',(select count(*) from public.user_profiles),'screens',(select count(*) from public.app_screens));" > "$1"
}
schema_snapshot "$tmp/before.sql"
data_snapshot "$tmp/before.data"
for patch in "${patches[@]}"; do echo "INSTALL $patch";psql -v ON_ERROR_STOP=1 -f "$patch" >/dev/null;done
psql -v ON_ERROR_STOP=1 <<'SQL'
do $$
begin
 if exists(select 1 from public.p10_contract_release_gate where booking_ready or financial_ready)
 or exists(select 1 from public.p10_contract_capture_gate where evidence_capture_ready)
 or exists(select 1 from public.p10_receipt_dispatch_gate where ready)
 or exists(select 1 from public.p10_session_invoice_gate where ready)
 or exists(select 1 from public.p10_contract_operational_gate where ready)
 or exists(select 1 from public.p10_value_amend_gate where ready) then raise exception 'P10_UNSAFE_DEFAULT_GATE';end if;
 if (select count(*) from public.app_screens where screen_key like 'contracts%')<>10 then raise exception 'P10_SCREEN_INSTALL_MISMATCH';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and c.relname like 'p10_%' and not c.relrowsecurity) then raise exception 'P10_RLS_MISSING';end if;
 if exists(select 1 from public.role_screen_permissions where screen_key like 'contracts%') then raise exception 'P10_UNAPPROVED_PERMISSION_GRANT';end if;
end $$;
SQL
for (( i=${#patches[@]}-1;i>=0;i-- )); do
 rollback="${patches[i]%.sql}_rollback.sql"
 echo "ROLLBACK $rollback";psql -v ON_ERROR_STOP=1 -f "$rollback" >/dev/null
done
schema_snapshot "$tmp/after.sql"
data_snapshot "$tmp/after.data"
diff -u "$tmp/before.sql" "$tmp/after.sql"
diff -u "$tmp/before.data" "$tmp/after.data"
echo 'P10_RELEASE_INSTALL_ROLLBACK_REHEARSAL_PASS'
