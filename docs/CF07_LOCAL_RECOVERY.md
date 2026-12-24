# CF-07 — Local encrypted recovery exports

Verified 2026-12-25: Supabase organization plan free, no development branches; managed daily backups not included in the free plan. Backup Admin v14 ACTIVE and deployment checks for 18.56.246 passed. backup_operations: 0 export operations at inspection. Storage: 5 private buckets, 123 objects, 337,283,269 bytes reported (not downloaded).

## Local database export
Use the current Supabase CLI with --remote=<ref>, Node.js 22, Docker if required by CLI, GnuPG (Gpg4win on Windows), and an existing private local folder OUTSIDE this repository. Authenticate the CLI locally and provide any required database password through its supported local mechanism/environment, never the command line, GitHub, or chat. Check `supabase db dump --help` and verify the target is PETATOE. Generate or import a GPG encryption public key with a verified full fingerprint; keep its private key and recovery passphrase on a separate protected device. The backup runner never needs the private key.

```powershell
node scripts/recovery/backup-local.mjs backup "D:\PETATOE-Backups" YOUR_40_HEX_PUBLIC_KEY_FINGERPRINT
```

The runner streams each Supabase-supported roles/schema/data dump directly into GPG; no plaintext dump file, no upload, no SQL writes/restore. It uses explicit project ref, excludes documented unsupported vector tables, fails closed on failed subprocess, empty output or hash validation, and marks a complete set only by atomic directory rename. A JSON manifest records plaintext/ciphertext SHA-256 and lengths; not a signed proof of origin. The three dumps are separate snapshots, so avoid schema changes during export; no point-in-time consistency across the three. No automatic deletion. Keep a second encrypted copy in an owner-approved separate location.

After a successful manual run, create a Windows Task Scheduler daily task (suggested 03:00 Riyadh), same command and same local user with access to CLI credentials and public key. Select do not start a new instance if running, and enable restart on failure. Device must be powered and network available. No scheduler or secrets configured by this change.

On a separate key-holding device with the private key, verify the complete set:

```powershell
node scripts/recovery/backup-local.mjs verify "D:\PETATOE-Backups\petatoe-SET_DIRECTORY"
```

The verifier hashes ciphertext, decrypts to a hash sink, checks all three expected parts, and never sends decrypted bytes to a file, DB or console. This is integrity verification, NOT a real restore. Preserve passwords/private keys independently. Treat the dumps as sensitive: roles/auth hashes/financial and customer data may be included. Keep SQL files out of Git and Cloudflare.

## Separate Storage recovery
Database dumps include metadata but not the binary objects. Copy all 5 private buckets via supported Storage/S3 API into a separate encrypted destination (e.g. owner-configured rclone crypt), preserving bucket and path; compare counts, lengths and hashes, account for changes during copy. At inspection: installation-evidence 122 objects, user-whatsapp-templates 1; three other buckets empty. No credentials, remote destination or copying configured in CF-07. Do not make buckets public. Do not copy live data into GitHub.

## Full isolated drill
Follow https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore using a fresh isolated target, never the production ref. Review roles/grants, managed schema customizations, sequences, Auth and storage data, and disable outgoing Daftra, cron jobs, queues, notifications, webhooks and production secrets BEFORE restoring. Confirm aggregate counts and fiscal reconciliation read-only. Set recovery time and recovery point from measured drill. Requires owner-approved isolated environment and credential/destination setup. No restore command is built into this runner.

References: https://supabase.com/kb/faqs/platform/free-plan-backups ; https://supabase.com/docs/guides/deployment/ci/backups ; https://supabase.com/docs/reference/cli/introduction#supabase-db-dump .
