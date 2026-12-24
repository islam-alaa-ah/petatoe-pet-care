// Strict public-bundle contract. Errors intentionally never print credential values.
import { lstat, readFile, readdir } from "node:fs/promises";
import path from "node:path";

export const PUBLIC_ROOT_FILES = Object.freeze(["index.html","offline.html","site.webmanifest","service-worker.js","version.json","_headers"]);
const allowedExtension = /\.(?:js|mjs|css|svg|png|webp|ico|jpg|jpeg|gif|avif|ttf|otf|woff|woff2)$/i;
const licenses = new Set(["assets/fonts/am1/LICENSE.txt","assets/vendor/noble-hashes-2.0.1/LICENSE","assets/vendor/noble-hashes-2.0.1/package.json"]);
const textExtension = /\.(?:js|mjs|css|svg|html|json|webmanifest|txt)$/i;
function reject(reason, file) { throw new Error("PETATOE_PUBLIC_BUNDLE_REJECTED: " + reason + " (" + file + ")"); }
export function assertPublicPath(relative, directory = false) {
  const pieces = relative.split("/");
  if (pieces.some(p => !p || p.startsWith(".") || p.includes("\\") || /[\x00-\x1f]/.test(p))) reject("unsafe path", relative);
  if (directory) {
    if (pieces[0] !== "assets") reject("unexpected directory", relative);
    return;
  }
  if (PUBLIC_ROOT_FILES.includes(relative)) return;
  if (pieces[0] !== "assets" || pieces.length < 2 || !(allowedExtension.test(relative) || licenses.has(relative))) reject("unapproved public file",relative);
}
export function assertNoPrivilegedCredential(content, relative, decode = value => Buffer.from(value,"base64url").toString("utf8")) {
  if (/\bsb_secret_[A-Za-z0-9_-]{20,}\b/.test(content)) reject("server secret key",relative);
  if (/-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----/.test(content)) reject("private key",relative);
  for (const m of content.matchAll(/\beyJ[A-Za-z0-9_-]{5,}\.([A-Za-z0-9_-]{8,})\.[A-Za-z0-9_-]{8,}\b/g)) {
    let payload;
    try { payload=JSON.parse(decode(m[1])); } catch { continue; }
    if (payload?.role === "service_role" || payload?.role === "supabase_admin") reject("privileged JWT",relative);
  }
}
export async function assertPublicBundle(root) {
  async function visit(relative, directory = false) {
    const absolute = path.join(root,relative);
    const info = await lstat(absolute);
    if (info.isSymbolicLink()) reject("symbolic link",relative);
    if (directory !== info.isDirectory() || (!directory && !info.isFile())) reject("unexpected file type",relative);
    assertPublicPath(relative,directory);
    if (directory) {
      for (const child of await readdir(absolute,{withFileTypes:true})) {
        if (child.isSymbolicLink()) reject("symbolic link",relative+"/"+child.name);
        await visit(relative+"/"+child.name,child.isDirectory());
      }
    } else if (textExtension.test(relative) || relative === "_headers" || relative.endsWith("/LICENSE")) {
      assertNoPrivilegedCredential(await readFile(absolute,"utf8"),relative);
    }
  }
  for (const file of PUBLIC_ROOT_FILES) await visit(file);
  await visit("assets",true);
}
