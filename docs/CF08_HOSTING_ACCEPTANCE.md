# CF-08 — Hosting acceptance and remaining owner-side gates

2026-12-25 Riyadh. Baseline UI 18.56.246 / build 185846. Latest CF-07 commit f317fe6: GitHub build, deploy, report-build-status and Cloudflare Pages all successful. No DNS cutover approved.

## Automated verification
- Latest existing source: reconciliation orchestration 17/17, offline session boundary 29/29, release recovery 15/15; tested in an isolated JS environment (URL shim for release test).
- Recovery integration: exact repository versions of backup-core and backup-local verified by Git blob hashes (66c5495b and a2e148c4). Node 22.16.0 and GnuPG 2.4.7, isolated temporary fixture, fake Supabase executable, actual encryption and decryption, 18/18 checks. Detects tampering, failed/empty dump, unknown key, incomplete-set cleanup. No live data or real Supabase CLI connection. Run on Linux/macOS with Node 22 and GnuPG: node tests/cf08-recovery-integration.mjs
- Six offline regression suites added to prepare-native-web build gate: release identity, public bundle, reconciliation, sessions, backup crypto and backup orchestration. No GnuPG requirement imposed on Cloudflare builds. These do not replace authenticated browser testing.
- Supabase last-24-hour log query matching three endpoints (reconciliation, workspace manifest and backup-admin): 230 messages across edge/postgrest/postgres, zero messages containing 57014 or statement timeout. This is a narrow text filter, not proof of all request success. Advisor remains 4 anon / 301 authenticated definer functions, 114 RLS no-policy informational findings and leaked password protection warning.
- Backup operation history still 0; no verified real backup. Free plan, no managed daily backup, no isolated recovery target. Do not certify disaster recovery.

## Owner acceptance actions (non-destructive)
1. Open https://petatoe-pet-care.pages.dev from normal browser and verify release 18.56.246, no recurring full-page reload. Open DevTools Network on /version.json, /service-worker.js and root document: check cache directives and security headers against _headers. Tool-side DNS lookup failed, no HTTP certification.
2. Sign in as administrator and test customer/appointments/reconciliation reads; sign out, then sign in with a scoped user and verify access boundaries, no admin backup access. Do not issue test financial transactions on production.
3. On the administrator device open backup screen, choose a strong unique passphrase and confirm it; download one encrypted snapshot. Re-enter it and verify file locally; confirm successful export appears in history. Keep the file and passphrase separately. Do not send either into chat.
4. Choose independent encrypted backup destination and configure the CF07 runner with a verified public key. Run manually before scheduling. Copy private Storage objects separately; verify database and attachment coverage. Test restore on a separate approved environment with outbound integrations disabled.
5. Only after these checks, review Cloudflare custom domain/SSL and record existing DNS, original hosting and rollback plan. No domain changes or removal of existing hosting performed. Do not block independent BI development while awaiting recovery/destination decisions.

Remaining: actual authenticated browser/Offline test, real backup+restore drill, granular RPC audit, leaked password protection configuration, DNS approval. A passing build is not a production acceptance certificate.
