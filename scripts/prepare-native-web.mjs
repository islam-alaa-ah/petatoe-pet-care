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
await import('../tests/cf06-backup-crypto.mjs');
await rm(output,{recursive:true,force:true});
await mkdir(output,{recursive:true});
for (const name of PUBLIC_ROOT_FILES) await cp(path.join(root,name),path.join(output,name));
await cp(path.join(root,"assets"),path.join(output,"assets"),{recursive:true});
console.log("PETATOE public web bundle validated and prepared in www/");
