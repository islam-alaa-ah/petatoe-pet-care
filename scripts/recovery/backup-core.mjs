export const PROJECT_REF = "sesvwcsekhdnqrmdhnbk";
export const FORMAT = "PETATOE-LOGICAL-DUMP-1";
export const PARTS = Object.freeze([
  Object.freeze({name:"roles.sql.gpg",args:["--role-only"]}),
  Object.freeze({name:"schema.sql.gpg",args:[]}),
  Object.freeze({name:"data.sql.gpg",args:["--data-only","--use-copy","-x","storage.buckets_vectors","-x","storage.vector_indexes"]})
]);
export function fingerprint(value) {
  const v=String(value||"").trim().toUpperCase();
  if(!/^[0-9A-F]{40}$/.test(v)) throw Error("Use the full 40-character GPG public-key fingerprint.");
  return v;
}
export function isWithin(root,candidate,relative,isAbsolute) {
  const r=relative(root,candidate);
  return r===""||(!isAbsolute(r)&&r!==".."&&!r.startsWith("../")&&!r.startsWith("..\\"));
}
export function dumpArgs(part) {
  if(!PARTS.includes(part)) throw Error("Unknown dump part.");
  return ["db","dump","--remote="+PROJECT_REF,...part.args];
}
export function checkManifest(manifest) {
  if(manifest?.format!==FORMAT||manifest.project_ref!==PROJECT_REF||manifest.status!=="encrypted-export-complete"||!Array.isArray(manifest.parts)||manifest.parts.length!==PARTS.length||manifest.storage_objects_included!==false||manifest.restore_tested!==false) throw Error("Invalid or incomplete backup manifest.");
  const known=new Set();
  for(const part of manifest.parts){
    if(!PARTS.some(p=>p.name===part.name)||known.has(part.name)||!Number.isSafeInteger(part.plain_bytes)||part.plain_bytes<=0||!Number.isSafeInteger(part.encrypted_bytes)||part.encrypted_bytes<=0||!(/^[a-f0-9]{64}$/.test(part.plain_sha256))||!(/^[a-f0-9]{64}$/.test(part.encrypted_sha256))) throw Error("Invalid backup part.");
    known.add(part.name);
  }
  return manifest.parts;
}
export async function createSet(io,recipient) {
  const key=fingerprint(recipient);
  await io.preflight(key);
  const staging=await io.start();
  try {
    const parts=[];
    for(const p of PARTS) parts.push({name:p.name,...await io.dumpEncrypted(staging,p,key)});
    const manifest={format:FORMAT,project_ref:PROJECT_REF,created_at:io.now(),status:"encrypted-export-complete",storage_objects_included:false,restore_tested:false,consistency:"separate CLI dumps; not one transaction across roles/schema/data",parts};
    checkManifest(manifest);
    await io.writeManifest(staging,manifest);
    return await io.commit(staging);
  } catch(err){ await io.abort(staging);throw err; }
}
export async function verifySet(io,manifest) {
  const parts=checkManifest(manifest);
  for(const part of parts) {
    const cipher=await io.hashCipher(part.name);
    if(cipher.sha256!==part.encrypted_sha256||cipher.bytes!==part.encrypted_bytes) throw Error("Encrypted file checksum mismatch.");
    const plain=await io.decryptHash(part.name);
    if(plain.sha256!==part.plain_sha256||plain.bytes!==part.plain_bytes) throw Error("Decrypted file checksum mismatch.");
  }
  return {verified_parts:parts.length,restore_tested:false};
}
