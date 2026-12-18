# P09.06/07A — Daftra invoice workspace (locked release)
Baseline: petatoe-pet-care-main - 2026-12-18T150706.562.zip (version 18.56.164 / 185764). Changed/new web files only plus additive SQL and tests. No Edge Function deployment.

## Installation
1. Take a backup. In Supabase SQL Editor execute `sql/00_precheck.sql`. All booleans true, manual revision 4 required. Stop if any mismatch.
2. Execute `sql/01_install.sql` in one session during low usage; then execute `sql/02_verify.sql` in a new query. Expected: queue/membership/RLS/workspace_authenticated/direct_access_locked true; workspace_anon/handoff_authenticated/handoff_service_role false; queued_count 0; manual revision 4.
3. Merge six web files at their exact paths; publish via existing GitHub workflow. Hard reload/PWA refresh. Open DAFTRA & Business Intelligence > إنشاء فواتير دفترة as authorized super_admin. Saved issue requests should be empty; pending preview displays eligible groups (up to 50, only a preview). A preview is not an issue request. Execute `scripts/console-readonly.js` in Console; share summary only, not customer details.
4. Verify old manual confirmation workflow is unchanged. No live test or invoice issuance permitted by this release.

## What is included / not included
- Real screen and read-only workspace RPC, bilingual UI, permission/identity/online checks, stale-response protection. Two new protected queue tables (not another financial ledger). Existing roles and existing manual workflow not modified. No historical backfill.
- Prepared atomic handoff procedure includes existing safe confirmation, group locks, duplicate checks, fixed snapshot and membership uniqueness in one transaction. It is intentionally hard-disabled at the first statement and has no EXECUTE grants for application roles. This body has not been tested in PostgreSQL, and must not be activated by removing the guard. Current mode schema itself disallows live. Confirmation screen integration, edit/cancel/manual invoice write guards, queue processing/financial verification, recovery adapters, local linking and cross-session tests remain open.
- The supplied full baseline lacks `supabase/functions/daftra-connection/core.mjs`, which `index.ts` imports. The P09.06G archive contains a prior core; it was not restored or deployed in this web/SQL release. Reconcile with live baseline before any Edge deployment.
- PostgreSQL runtime not available here. SQL is unexecuted; Supabase validation required. Browser VM tests are not visual desktop/mobile regression. No real financial operation sent.

## Rollback
Restore four original web files in rollback/, remove two new assets. SQL rollback refuses to delete queued evidence. No changes to existing financial functions or permissions.
