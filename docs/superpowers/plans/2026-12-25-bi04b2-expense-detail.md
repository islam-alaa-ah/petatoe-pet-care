# BI04B2 Expense Detail Implementation Plan

> **For agentic workers:** use superpowers:executing-plans, TDD and verification-before-completion.

**Goal:** integrate owner-provided monthly accrual expense account breakdown in existing expense screen. No new ledger, no source totals altered, no unauthenticated public bundle data. Source files and account-level amounts stay out of Git.

- [x] Inspect both legacy BIFF8 files directly; validate 24 months, 4 groups and 55 leaves each, raw account/subtotals and net profit identities; compare rounded expense totals to existing snapshots. Bind to existing matched-through date, not a newly inferred export coverage date. No change to PETATOE revenue or payments.
- [x] Add narrowly scoped read-only RLS table and import in one checked transaction, verify transfer digest and source SHA256, test admin/viewer/anon in rollback. Ruling: no inferred account IDs; compare identical source names within groups only.
- [x] RED missing validateExpenseDetail; GREEN validate exact period/all source totals, hierarchy, rounding, duplicate and signed-value handling. Render groups and expandable accounts in current screen; no details offline or if matching snapshots change.
- [ ] Review diff, re-run prior suites, verify release, merge and check deployment. No direct API or automatic refresh until supported report call; existing snapshot update and new details must be verified separately.
