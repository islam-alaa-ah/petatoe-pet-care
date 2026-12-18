# P09.06-07E — Financial Execution Readiness (partial release)

Baseline: `petatoe-pet-care-main - 2026-12-18T192152.582.zip`.
This package is NOT a production invoice executor. It contains a read-only internal review dialog, cache invalidation, a browser regression test, and one consolidated live database contract audit. No financial dispatch, approvals, SQL schema changes, customer link changes, permissions changes, or Edge Function deployment are included.

## First step (Supabase)
Run `sql/00_financial_execution_contract_readonly.sql` in SQL Editor as one batch. Export the single result row as CSV/JSON or copy the whole row, including `execution_contracts`, `table_columns`, and `guards`. Do not truncate the JSON columns. The query is read-only. It checks current pilot state and gathers actual function contracts needed to design an atomic claim/dispatch/verification/local-finalization adapter. It does NOT prove remote absence, authorization for external posting, or the Daftra write contract. If any error occurs, return the exact error; do not change functions or permissions to get a PASS.

## Optional independent UI release
Copy only these four files to their exact repository paths:
- `assets/js/daftra-invoice-workspace.js`
- `assets/css/daftra-invoice-workspace.css`
- `index.html`
- `service-worker.js`

Keep every other existing file unchanged. The new review button appears when a saved request is expanded in the invoice workspace. It opens a system-styled HTML dialog. The issue button inside is intentionally disabled. It shows the difference between the stored gross and net; it is not an authoritative fresh VAT calculation or final posting approval. Existing authentication, read RPC and manual workflows are unchanged. No Edge Function upload or SQL installation is needed for this independent UI patch.

Test in the deployed site after refresh: Arabic/English, light/dark, desktop/mobile, open/close dialog, Escape, offline, permission change, navigation away. This package was tested in a local Chromium fixture, not on the full production application.

GitHub Desktop summary: `P09.06-07E: Internal Invoice Review and Financial Contract Audit`
Description: `Add a read-only application dialog for saved issue requests; refresh workspace cache; preserve all existing controls; collect live execution contract evidence without financial writes.`

## Rollback
Restore the four files from `rollback/` at the exact paths above; deploy the rollback as a new commit and refresh clients. No database rollback is needed. The audit makes no persistent changes. Do not remove existing links or ledger records.

## Remaining blockers
- Verify real account invoice/payment write contract (unpaid invoice semantics, VAT-inclusive unit pricing, source/store, payment reference/treasury/date, posting and electronic invoice lifecycle).
- Implement and test durable server-only reservation, claim consumption, separate payment idempotency, evidence verification and atomic local finalization for the confirmed/frozen request.
- Resolve confirmed-visit scope mismatch in existing preflight functions without weakening guards; validate live DB definitions and revision.
- Explicit approval of the actual financial pilot after safe deployment. Do not activate live mode or issue the invoice using this package.
