# BI-04B Monthly Profitability Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans (inline). Steps use checkboxes.

**Goal:** deliver the independent verified-data portion while source retrieval is blocked.
**Architecture:** reuse PetatoeFinancialBI.validate/select and PetatoeExecutiveCore.registryProfit, existing executive and expense panels. No new server/SQL/financial writes.
**Tech Stack:** native JavaScript, existing build gate, GitHub.
**Spec:** docs/superpowers/specs/2026-12-25-bi04b-profitability-design.md

- [x] Read AGENTS.md and status, verify source scope and existing snapshots, discover actual connector execution capability.
- [x] RED: tests/bi04b-monthly-profit.mjs expectations fail on missing expenseMovement.
- [x] GREEN: expenseMovement and monthlyProfitAnalysis; only complete adjacent months, cross-year, source-bound partial months, missing data null; reuse exact existing profit formula.
- [x] Extend existing expense and executive screens; preserve scope guards and labels, no new screens or new ledger.
- [ ] Re-run existing tests and verify exact branch diff, build/release consistency and deployment checks.
- [ ] Record confirmed publication and field-test limitations. Park direct report extraction and account detail until supported call/export is available; BI05B deferred by owner. No unapproved cost allocations.
