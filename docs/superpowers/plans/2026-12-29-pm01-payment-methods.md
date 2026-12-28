# PM01 Central Payment Methods Implementation Plan
> **For agentic workers:** use executing-plans and TDD, with release gate across the whole feature.
**Goal:** One catalogue for payment methods across appointment lifecycle, distinct role visibility and verified financial routes.
**Architecture:** Private catalogue, guarded RPCs, stable method IDs and immutable route snapshots. Existing financial records are not rewritten.
**Tech Stack:** PostgreSQL, existing vanilla JS and Supabase, Daftra Edge.
**Spec:** docs/superpowers/specs/2026-12-29-pm01-payment-methods.md

## Global constraints
No live schema/UI deployment until all selection and server-write paths are integrated; preserve V87, historical records, original aliases and tax/collection/idempotency checks. No automatic routing for website/unmapped.

## Tasks
- [x] PM01A: inspect live schema/roles and hardcoded lists; draft catalog SQL, guarded management and audience reads; transaction rollback tests for seeds/add/edit/duplicate/stale/immutable route, driver vs groomer, unauthorized actor/raw/anon.
- [ ] PM01B: (draft panel and bindings implemented; browser/role tests and unmatched field binding pending) integrate settings panel in index.html and installation-settings-management.js; bilingual labels, add/edit/active/three checkboxes, route selection, revision conflict; actual role-bound UI tests. Resolve one unmatched field binding without assigning guessed role.
- [ ] PM01C: stable ID/alias contract, add method identity and frozen accounting-route fields to all affected receipt/collection records. Implement server-side selection validation on appointment create/edit, execution collection, completion/recovery, replacement/append/correction, manual invoice edits, later collections, contracts receipts. Historical labels remain readable. Offline uses scoped cache and revalidates before sync. Inspect all 21 identified SQL functions containing payment literals, including p10_collection_plan_original, confirmation_receipts, append_confirmation_receipts, evidence_scope, correction_record_new_collection, vehicle treasury workspace. Preserve prior snapshots and never use current visibility to invalidate historical recovery.
- [ ] PM01D: replace dropdowns newInstallationPaymentMethod, installationExecutionCollectionMethod, installationQuantityPaymentMethod, manualSalesInvoicePaymentMethod, salesInvoiceEditPaymentMethod, dynamic receipt rows and contracts/later-collection selectors with central scoped catalogue. Update labels and report grouping using stable method ID, include disabled legacy values only for historical display. Verify representative/driver/groomer toggles, add/edit/disable, stale permission, Arabic/English/mobile/dark.
- [ ] PM01E: verify accounting mapping against actual Daftra; known cash/treasury1, bank/treasury2 and card/manual_payment_20/treasury2. Website payment not silently remapped. Test mixed receipts, returns, frozen historical recovery, no invoice, partial payment, no collection, old label aliases. No test financial writes in production. Release coordinated SQL/UI/Edge after all regression gates; version consistency and status update.
