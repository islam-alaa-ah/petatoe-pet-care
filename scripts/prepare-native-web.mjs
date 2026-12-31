import { cp, mkdir, readFile, rm } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { assertReleaseConsistency } from "./assert-release-consistency.mjs";
import { assertPublicBundle, PUBLIC_ROOT_FILES } from "./assert-public-bundle.mjs";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const output = path.join(root,"www");
const read = name => readFile(path.join(root,name),"utf8");
const [manifest, updater, html, worker] = await Promise.all(
  ["version.json","assets/js/pwa.js","index.html","service-worker.js"].map(read)
);
assertReleaseConsistency(JSON.parse(manifest),updater,html,worker);
await assertPublicBundle(root);
// Regression gates run offline before publishing any public bundle.
for (const suite of [
  "pwa-release-consistency.mjs",
  "cloudflare-public-bundle.mjs",
  "bi03c2_reconciliation_load.mjs",
  "bi03c3-evidence.mjs",
  "bi03c4-archive.mjs",
  "bi04a-expense-report.mjs",
  "bi05a-collection-breakdown.mjs",
  "bi04b-monthly-profit.mjs",
  "bi04b2-expense-details.mjs",
  "bi04b4-expense-import.mjs",
  "bi04b4-expense-import-ui.mjs",
  "bi06-sales-targets.mjs",
  "bi07-forecast.mjs",
  "bi08-dashboard-integration.mjs",
  "bi-final-dashboard-ui.mjs",
  "cf04-session-boundary.mjs",
  "cf06-backup-crypto.mjs",
  "cf07-backup-core.mjs",
  "pm01_settings_structure.mjs",
  "p10_recurrence_ui.mjs",
  "p10_appointment_detail.mjs",
  "p10_contract_permissions.mjs",
  "p10_deferred_credit_preview.mjs",
  "p10_credit_distribution_readback.mjs",
  "p10_local_contract_balance_ui.mjs",
  "p10_native_credit_readback.mjs",
  "p0933d_confirmation_hold_feedback.cjs",
  "p0933d_customer_address_guard.mjs",
  "p0933_customer_update_readback.mjs",
  "p0933_customer_contact_scope.mjs",
  "p0933d_reviewed_duplicate_customer.mjs",
  "p0933d_month_rollover.mjs"
]) await import(new URL("../tests/" + suite, import.meta.url));
await rm(output,{recursive:true,force:true});
await mkdir(output,{recursive:true});
for (const name of PUBLIC_ROOT_FILES) await cp(path.join(root,name),path.join(output,name));
await cp(path.join(root,"assets"),path.join(output,"assets"),{recursive:true});
console.log("PETATOE public web bundle validated and prepared in www/");
