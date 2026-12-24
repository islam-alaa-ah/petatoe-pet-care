# BI05A — Continuation of approved BI plan
Baseline a041518b, deployed 18.56.249, all four checks successful. Owner has already authorized autonomous completion, PR merge and deployment on main. No new accounting policy.

- Inspect existing collectionCohort and snapshot; do not create a duplicate ledger. Keep current totals exactly unchanged.
- RED: fixture requires collectionBreakdown (failed for missing function). GREEN: derive monthly and billed/unbilled breakdown from same cohort; check conservation, separate overpayments, missing and multi-visit exclusions. Render in existing executive panel, not new dashboard. Never call scheduled month a due-date aging bucket.
- Verify regression and release consistency, test in isolated branch, review diff and run deployment checks. Rollback frontend release if needed. No DB or financial writes.
- Park independent blockers: BI04B detailed accrual source unavailable; BI05 full ledger requires contract and settlement evidence; BI06 daily_operation_targets has zero rows (fallback defaults not approved executive targets); BI07 forecast method explicitly requires owner approval in existing UI. Do not fabricate them. Existing obligations and deterministic sales alerts remain in their own screens.
