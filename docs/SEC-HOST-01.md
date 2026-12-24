# SEC-HOST-01 — Parallel hosting preparation

Owner-approved sequence: new hosting → isolated tests → user cutover → private repository. No production origin, DNS, auth settings, permissions, financial records, or repository visibility changes in this branch.

## Cloudflare Pages setup
- Import existing repository `islam-alaa-ah/petatoe-pet-care` with access limited to this repository.
- Production branch for parallel testing: `feature/sec-hosting-parallel`. Framework preset: None. Root: repository root. Build command: `node scripts/prepare-parallel-hosting.mjs`. Build output: `hosting-dist`.
- Do not publish repository root. The allowlisted build copies browser assets and six required application root files only. Server functions, SQL, Git metadata, tests, project status and other documentation are excluded. The narrow literal scan is not a full secret scan.
- Disable unneeded branch previews. Record actual HTTPS origin from Cloudflare; do not assume availability of any project name. Keep GitHub Pages live.

## Origin-dependent gates
- Repository baseline 18.56.241 / build 185841; existing Pages deployment 51438700168 success, Supabase ACTIVE_HEALTHY.
- 162 unique HTML local references present in repository. Manifest uses relative scope/start_url; SW registration relative. Existing SW refers to missing optional legacy logo assets/images/kyum-header-logo.png: review cache install log; do not replace assets blindly.
- Source of daftra-execution currently emits fixed CORS origin https://islam-alaa-ah.github.io; attachment-admin uses AM1_ALLOWED_ORIGINS. After actual origin is known, inspect deployed versions and update exact origin allowlists while preserving current origin and authorized native origins. Never use wildcard to bypass a restricted origin. Test allowed/disallowed OPTIONS and authenticated requests; retain JWT/authorization checks.
- Inspect Auth Site URL and redirect allowlist, password reset and any OAuth/magic links. Add only exact necessary new URL(s) before testing; keep old URLs until cutover.
- Browser session, IndexedDB, offline queue and PWA registrations are origin-scoped. No automatic transfer of tokens or unsynced writes. Before moving a user, reconcile old queue, confirm zero pending writes, sign in on new origin and reinstall shortcut as needed.
- Both origins use the existing production database; parallel tests must use read-only checks or isolated fixtures, never create test tax invoices, duplicate payments, refunds or customer records in production. Actual financial acceptance must be separately observed on authorized real activity.

## Acceptance
1. Build succeeds; inspect served manifest/version and static file hashes; excluded SQL/docs paths return no sensitive content (SPA fallback may return HTML).
2. Login/logout, reset, authorized/unauthorized roles, scope, file upload/download, reports, cache-first/delta sync, PWA install/update, mobile/desktop, RTL/LTR, dark/light.
3. Appointments, sales, contracts, inventory, treasury, BI and Daftra read/issue/collection/refund paths: isolated regression plus read-only production evidence. Check old origin still functions.
4. Confirm all users notified, queues drained, new URL verified, rollback plan and hosting auto-build from main verified, then change visibility only after user cutover. Old github.io address is not transferable to Cloudflare. No guarantee of continued old URL after privacy change. Keep recovery artifact/old deployment until approved.
5. Separate security-hardening review remains open. Private repository does not conceal JS served to browsers or erase previously exposed history/clones. Rotate any confirmed leaked secrets.

Status: preparation branch only; Cloudflare account/project not connected, actual hosting URL not provisioned, no authenticated end-to-end test yet. Do not mark cutover complete.
