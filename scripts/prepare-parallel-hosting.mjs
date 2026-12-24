import {cp,mkdir,readdir,readFile,rm,lstat,writeFile} from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..'),out=path.join(root,'hosting-dist');
const files=['index.html','offline.html','site.webmanifest','service-worker.js','version.json','enterprise-offline-policy.json'];
const allowed=/\.(?:css|js|mjs|ttf|woff2?|png|ico|svg|webp|jpe?g|gif|json|txt)$/i;
const relative=p=>p.split(path.sep).join('/');
async function walk(dir){
 const list=[];
 for(const entry of await readdir(dir,{withFileTypes:true})){
  if(entry.isSymbolicLink())throw Error('Symlink prohibited: '+entry.name);
  const p=path.join(dir,entry.name);
  if(entry.isDirectory())list.push(...await walk(p));
  else if(entry.isFile()){
   const rel=relative(path.relative(root,p));
   if(!allowed.test(rel)&&!/^assets\/vendor\/[^/]+\/LICENSE$/.test(rel))throw Error('Unexpected asset type: '+rel);
   if(/(?:^|\/)\.|(?:\.env|\.pem|\.key|\.sql|\.map|\.bak)$/i.test(rel))throw Error('Unexpected asset: '+rel);
   list.push(rel);
  }else throw Error('Unsupported filesystem entry');
 }
 return list;
}
const assets=await walk(path.join(root,'assets')),inputs=[...files,...assets].sort(),set=new Set(inputs);
for(const p of files){if(!(await lstat(path.join(root,p))).isFile())throw Error('Missing root file: '+p);}
const localRef=v=>{if(/^(?:[a-z]+:|\/\/|#)/i.test(v))return null;const p=v.split(/[?#]/)[0].replace(/^\.\//,'');if(!p)return null;if(p.startsWith('/')||p.split('/').includes('..'))throw Error('Non-portable reference: '+p);return p;};
const html=await readFile(path.join(root,'index.html'),'utf8');
for(const m of html.matchAll(/\b(?:src|href)=["']([^"']+)["']/g)){const p=localRef(m[1]);if(p&&!set.has(p))throw Error('Missing HTML reference: '+p);}
const manifest=JSON.parse(await readFile(path.join(root,'site.webmanifest'),'utf8'));
if(manifest.scope!=='./'||!manifest.start_url.startsWith('./'))throw Error('PWA scope is not relative');
for(const icon of [...(manifest.icons||[]),...(manifest.shortcuts||[]).flatMap(s=>s.icons||[])]){const p=localRef(icon.src);if(p&&!set.has(p))throw Error('Missing manifest icon: '+p);}
const version=JSON.parse(await readFile(path.join(root,'version.json'),'utf8'));
const sw=await readFile(path.join(root,'service-worker.js'),'utf8');
if(!version.cacheToken||!sw.includes('CACHE_VERSION = "'+version.cacheToken+'"'))throw Error('Version/cache mismatch');
for(const p of inputs.filter(p=>/\.(?:js|mjs|html|json|txt)$/i.test(p))){
 const s=await readFile(path.join(root,p),'utf8');
 // Narrow guard for obvious high-risk literals, not a comprehensive secret audit.
 if(/\bsb_secret_[A-Za-z0-9_-]{12,}|-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----/.test(s))throw Error('Potential secret in '+p);
 for(const m of s.matchAll(/\beyJ[A-Za-z0-9_-]+\.(eyJ[A-Za-z0-9_-]+)\.[A-Za-z0-9_-]+/g)){
  try{if(JSON.parse(Buffer.from(m[1],'base64url').toString()).role==='service_role')throw Error('SERVICE_ROLE_LITERAL');}catch(e){if(e.message==='SERVICE_ROLE_LITERAL')throw Error('Privileged JWT in '+p);}
 }
}
await rm(out,{recursive:true,force:true});await mkdir(out,{recursive:true});
const hashes=[];
for(const p of inputs){const target=path.join(out,p);await mkdir(path.dirname(target),{recursive:true});await cp(path.join(root,p),target);hashes.push([p,createHash('sha256').update(await readFile(target)).digest('hex')]);}
await writeFile(path.join(out,'_headers'),'/version.json\n  Cache-Control: no-store\n/service-worker.js\n  Cache-Control: no-cache\n/index.html\n  Cache-Control: no-cache\n/\n  Cache-Control: no-cache\n/*\n  X-Content-Type-Options: nosniff\n  Referrer-Policy: strict-origin-when-cross-origin\n  X-Robots-Tag: noindex, nofollow\n');
console.log(JSON.stringify({version:version.version,files:hashes.length,manifestSha256:createHash('sha256').update(JSON.stringify(hashes)).digest('hex')}));
