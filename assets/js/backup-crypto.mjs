const FORMAT = 'PETATOE-ENCRYPTED-SNAPSHOT';
const VERSION = '3.0';
const ITERATIONS = 600000;
const MAX_BYTES = 16 * 1024 * 1024;
const encoder = new TextEncoder();
const aad = encoder.encode(FORMAT + ':' + VERSION);
export function checkPassphrase(passphrase) {
  if (typeof passphrase !== 'string' || [...passphrase].length < 16 || [...passphrase].length > 256) throw new Error('BACKUP_PASSPHRASE_LENGTH');
}
function encode64(bytes) {
  const chunks = [];
  for (let i=0;i<bytes.length;i+=32768) chunks.push(String.fromCharCode(...bytes.subarray(i,i+32768)));
  return btoa(chunks.join(''));
}
function decode64(value, max) {
  if (typeof value !== 'string' || value.length > Math.ceil(max/3)*4) throw new Error('BACKUP_ENVELOPE_INVALID');
  const decoded = atob(value);
  if (decoded.length > max) throw new Error('BACKUP_ENVELOPE_INVALID');
  return Uint8Array.from(decoded,c=>c.charCodeAt(0));
}
async function keyFor(passphrase,salt) {
  checkPassphrase(passphrase);
  const material = await crypto.subtle.importKey('raw',encoder.encode(passphrase),'PBKDF2',false,['deriveKey']);
  return crypto.subtle.deriveKey({name:'PBKDF2',hash:'SHA-256',salt,iterations:ITERATIONS},material,{name:'AES-GCM',length:256},false,['encrypt','decrypt']);
}
export function inspectSnapshot(raw) {
  const data = JSON.parse(raw);
  if (data?.product !== 'PETATOE' || data.format_version !== VERSION || data.scope !== 'selected-business-data' || data.restore_allowed !== false || !Array.isArray(data.manifest) || !data.manifest.length || !data.tables || typeof data.tables !== 'object' || Array.isArray(data.tables)) throw new Error('BACKUP_SNAPSHOT_INVALID');
  const table_counts = Object.create(null); let total_records = 0;
  for (const item of data.manifest) {
    const name = item?.table_name;
    if (typeof name !== 'string' || !/^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*$/.test(name) || Object.hasOwn(table_counts,name) || !Object.hasOwn(data.tables,name) || !Array.isArray(data.tables[name]) || !Number.isSafeInteger(item.row_count) || item.row_count !== data.tables[name].length) throw new Error('BACKUP_MANIFEST_INVALID');
    table_counts[name]=item.row_count; total_records+=item.row_count;
  }
  if (Object.keys(data.tables).length !== data.manifest.length || total_records !== data.total_records) throw new Error('BACKUP_MANIFEST_INVALID');
  return {version:VERSION,scope:data.scope,total_records,table_counts,table_count:data.manifest.length,restore_allowed:false,generated_at:data.generated_at};
}
export async function sealSnapshot(raw,passphrase) {
  checkPassphrase(passphrase);
  if (typeof raw !== 'string' || raw.length > MAX_BYTES) throw new Error('BACKUP_SIZE_LIMIT');
  const plain = encoder.encode(raw);
  if (plain.length > MAX_BYTES) throw new Error('BACKUP_SIZE_LIMIT');
  const metadata = inspectSnapshot(raw);
  const salt = crypto.getRandomValues(new Uint8Array(16)), iv=crypto.getRandomValues(new Uint8Array(12));
  const key = await keyFor(passphrase,salt);
  const encrypted = new Uint8Array(await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:aad,tagLength:128},key,plain));
  return {metadata,backup:{format:FORMAT,version:VERSION,kdf:'PBKDF2-SHA256',iterations:ITERATIONS,cipher:'AES-256-GCM',salt:encode64(salt),iv:encode64(iv),ciphertext:encode64(encrypted)}};
}
export async function openSnapshot(backup,passphrase) {
  checkPassphrase(passphrase);
  if (backup?.format !== FORMAT || backup.version !== VERSION || backup.kdf !== 'PBKDF2-SHA256' || backup.iterations !== ITERATIONS || backup.cipher !== 'AES-256-GCM') throw new Error('BACKUP_ENVELOPE_INVALID');
  const salt=decode64(backup.salt,16),iv=decode64(backup.iv,12),encrypted=decode64(backup.ciphertext,MAX_BYTES+16);
  if(salt.length!==16||iv.length!==12||encrypted.length<16) throw new Error('BACKUP_ENVELOPE_INVALID');
  const key=await keyFor(passphrase,salt);
  let plain;
  try { plain=await crypto.subtle.decrypt({name:'AES-GCM',iv,additionalData:aad,tagLength:128},key,encrypted); } catch { throw new Error('BACKUP_DECRYPT_FAILED'); }
  const raw=new TextDecoder('utf-8',{fatal:true}).decode(plain);
  return {raw,metadata:inspectSnapshot(raw)};
}
