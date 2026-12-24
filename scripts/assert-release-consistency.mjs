// Reject inconsistent release identity before packaging.
export function assertReleaseConsistency(manifest, updater, html, worker) {
  const v = manifest?.version;
  const runtime = updater.match(/\bconst CURRENT_VERSION\s*=\s*"([^"]+)"/)?.[1];
  const tag = html.match(/<script\s+src="assets\/js\/pwa\.js\?v=([^"]+)"/)?.[1];
  const cache = worker.match(/\bconst CACHE_VERSION\s*=\s*"([^"]+)"/)?.[1];
  if (!/^\d+\.\d+\.\d+$/.test(v || "") || runtime !== v ||
      !(tag === v || tag?.startsWith(v + "-")) ||
      !manifest.cacheToken || cache !== manifest.cacheToken ||
      !cache.startsWith("petatoe-pwa-" + v.replace(/\./g, "-") + "-")) {
    throw new Error("PETATOE_RELEASE_MISMATCH: manifest=" + v + ", updater=" + runtime + ", html=" + tag + ", cache=" + cache);
  }
}
