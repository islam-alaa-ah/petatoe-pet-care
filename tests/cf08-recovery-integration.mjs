// Linux/macOS synthetic integration: real GnuPG, fake Supabase CLI, no network.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,mkdirSync,writeFileSync,readFileSync,readdirSync,rmSync,appendFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const root=mkdtempSync(path.join(tmpdir(),'petatoe-cf08-'));
const home=path.join(root,'gnupg'),bin=path.join(root,'bin'),dest=path.join(root,'backups');
const runner=fileURLToPath(new URL('../scripts/recovery/backup-local.mjs',import.meta.url));
let checks=0;
const eq=(a,b)=>{assert.deepEqual(a,b);checks++};
try{
  mkdirSync(home,{mode:0o700});mkdirSync(bin);mkdirSync(dest);
  const env={...process.env,GNUPGHOME:home,PATH:bin+path.delimiter+process.env.PATH};
  const run=(command,args,overrides={})=>spawnSync(command,args,{env:{...env,...overrides},encoding:'utf8',timeout:30000});
  const gpg=run('gpg',['--batch','--pinentry-mode','loopback','--passphrase','','--quick-generate-key','PETATOE Synthetic Fixture <fixture@example.invalid>','rsa2048','encr','1d']);
  assert.equal(gpg.status,0,gpg.stderr);
  const keys=run('gpg',['--batch','--with-colons','--fingerprint','--list-keys']);
  const key=keys.stdout.split('\n').find(l=>l.startsWith('fpr:')).split(':')[9];
  // Never invoke a real CLI: this executable only returns fixed synthetic output.
  writeFileSync(path.join(bin,'supabase'),`#!/bin/sh
case "$*" in
  'db dump --help') echo '--remote --role-only --data-only --use-copy --exclude'; exit 0;;
esac
[ "$1" = db ] && [ "$2" = dump ] && [ "$3" = --remote=sesvwcsekhdnqrmdhnbk ] || exit 99
if [ "$FIXTURE_FAIL" = 1 ]; then echo 'synthetic partial'; exit 7; fi
if [ "$FIXTURE_EMPTY" = 1 ]; then exit 0; fi
printf '%s\\n' 'SYNTHETIC-ONLY-NOT-PRODUCTION' "$*"
`,{mode:0o700});
  let r=run(process.execPath,[runner,'backup',dest,key]);assert.equal(r.status,0,r.stderr);checks++;
  const dirs=readdirSync(dest);eq(dirs.length,1);assert.match(dirs[0],/^petatoe-/);checks++;
  const set=path.join(dest,dirs[0]);eq(readdirSync(set).sort(),['data.sql.gpg','manifest.json','roles.sql.gpg','schema.sql.gpg']);
  const m=JSON.parse(readFileSync(path.join(set,'manifest.json'),'utf8'));eq(m.parts.length,3);eq(m.restore_tested,false);
  for(const p of m.parts){eq(readFileSync(path.join(set,p.name)).includes(Buffer.from('SYNTHETIC-ONLY-NOT-PRODUCTION')),false)}
  r=run(process.execPath,[runner,'verify',set]);assert.equal(r.status,0,r.stderr);checks++;
  appendFileSync(path.join(set,'data.sql.gpg'),'tamper');r=run(process.execPath,[runner,'verify',set]);eq(r.status,1);assert.match(r.stderr,/checksum mismatch/);checks++;
  r=run(process.execPath,[runner,'backup',dest,key],{FIXTURE_FAIL:'1'});eq(r.status,1);eq(readdirSync(dest),dirs);
  r=run(process.execPath,[runner,'backup',dest,key],{FIXTURE_EMPTY:'1'});eq(r.status,1);eq(readdirSync(dest),dirs);
  r=run(process.execPath,[runner,'backup',dest,'B'.repeat(40)]);eq(r.status,1);eq(readdirSync(dest),dirs);
  console.log('CF08_RECOVERY_INTEGRATION_PASS '+checks);
}finally{spawnSync('gpgconf',['--kill','gpg-agent'],{env:{...process.env,GNUPGHOME:home},stdio:'ignore'});rmSync(root,{recursive:true,force:true});}
