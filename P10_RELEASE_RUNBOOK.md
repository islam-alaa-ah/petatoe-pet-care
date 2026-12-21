# P10.03 release gate checklist
Candidate branch p10-02-contracts. Do not use these instructions to bypass the financial or operational acceptance gates.

## Before deployment
- Validate fresh main head, branch diff and current version/cache. Preserve main project report.
- Run candidate SQL and browser matrix. Rehearse all 15 patches and reverse-order rollbacks against a clean disposable fixture. Compare schema and existing data before/after. Never run the fixture or destructive rollback on production.
- Check live duplicate slots, screen keys and P09 wrapper fingerprints; repeat immediately before installation. The unique index is active even with booking gate off, so confirm ordinary scheduling against an actual representative staging schema first.
- Pooled customer credit was explicitly approved on 2026-12-21. Verify actual receipt journal, automatic allocation/readback behavior (including already-outstanding invoices), OAuth, compliant advance receipt tax and refund handling; approve role scope before granting additional roles. No synthetic financial transaction in production.
- Confirm backup/restore point and deployment window; preserve financial history and unknown dispatch operations.

## Production order after approval
1. Apply reviewed SQL in workflow order with gates closed and verify every patch. Stop and recover on mismatch. No fixture data. Re-read grants/RLS/trigger status.
2. Deploy complete Edge bundle, JWT verification preserved. Read back version and test ordinary P09 functions plus scoped contract read-only paths.
3. Merge candidate on latest main with report preserved, version/build/cache updated atomically. Verify Pages build/deploy and served assets, all screens, authorization, light/dark and language.
4. Enable only reviewed gates after true operational acceptance; no financial gate until actual accounting evidence. Do not disable P09.
5. For first real contract, verify booking, customer link, actual receipt date and exact treasury/remote receipt, separate session credit invoice, no repeat receipt or stock side effect, and eventual settlement. Record actual IDs/evidence internally and verify no duplicate write.

## Recovery
Before any contracts or evidence exist, use reverse-order rollbacks only after checking all guards and current P09 fingerprints. After real data exists, do not run destructive rollbacks: preserve records, close the relevant gates, investigate and roll forward; never blindly resend unknown receipts or delete posted documents. Backward UI/Edge compatibility and ordinary P09 regression are required.
