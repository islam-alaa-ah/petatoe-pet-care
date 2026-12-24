# CF-05 — PETATOE recovery and hosting acceptance gate

Status: NOT APPROVED for production restore or primary domain cutover. 2026-12-25 Riyadh.

## Verified findings
- Cloudflare Pages and GitHub Pages deployment checks for commit aa610aaf passed, UI release 18.56.245.
- Supabase project ACTIVE_HEALTHY, PostgreSQL 17.6.1.155. Health does not certify backups.
- Production backup-admin v13 ACTIVE, verify_jwt enabled, source calls public.kyum_backup_table_manifest(), kyum_validate_backup_restore(), restore_kyum_backup_enterprise(). All three absent in the live database; backup_operations has zero rows. Application backup export/dry-run/restore cannot currently be certified. This does not establish the status of provider-managed snapshots.
- At least 184 public tables and 54 tables in the five petatoe_* schemas shown in the inventory. A public-only legacy export is not an enterprise disaster recovery backup. Auth, storage objects, schema, sequences, roles, extensions and integration state require separate coverage. Do not export credentials or private files to GitHub or a public Pages artifact.
- Legacy phase13 restore SQL targets KYUM CRM and ten tables, performs mass deletion. DO NOT deploy or execute it on PETATOE production.

## Required recovery drill (no production writes)
1. Owner verifies Supabase dashboard Database > Backups: actual last successful backup, retention, PITR availability, plan/cost and restore target options. Record UTC timestamp and scope. Do not assume a backup exists from project health.
2. Use a separate isolated recovery environment after explicit approval for any cost. Keep Daftra outbound calls, queues, schedules, notifications and webhooks disabled. Never restore production over itself as a test.
3. Restore an authorized encrypted backup. Confirm schema, grants/RLS, sequences, Auth/users, storage objects and private schemas. Compare aggregate counts and approved non-secret digests against the snapshot, including invoices, refunds, receipts, customers, appointments, contracts and Daftra execution/link ledgers. Reconcile remote fiscal state read-only before any outbound integration is re-enabled. Confirm recovery point and measured recovery time.
4. Redesign app backup export as a separately scoped feature with stable manifest, consistent snapshot, mandatory integrity verification, protected storage and tested recovery; do not claim that the old public-only JSON restores the platform. No financial writes in rehearsal.
5. Before cutover: owner confirms browser login, correct scope for viewer and administrator, reload stability, offline/reconnect without losing queued work, HTTP response headers, and custom-domain/SSL/DNS rollback plan. Existing hosting remains available. Full RPC scope audit and leaked-password protection are open.

## Rollback
- Cloudflare: retain old hosting and last successful deployment; no DNS change made. UI version unchanged in CF-05.
- Database: restore only the four authenticated EXECUTE grants if verified regression in legitimate direct calls; no data rollback required by CF-05. Review and record why direct access is needed before granting. Never reset production data.
