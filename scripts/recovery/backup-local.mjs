#!/usr/bin/env node
// Run locally only. No cloud upload, no SQL restore, no credential logging.
import { spawn, spawnSync } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { createReadStream } from "node:fs";
import { mkdir, mkdtemp, realpath, rename, rm, stat, readFile, writeFile, lstat } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { pipeline } from "node:stream/promises";
import { Transform, Writable } from "node:stream";
import { createSet, verifySet, dumpArgs, isWithin } from "./backup-core.mjs";

const repo=await realpath(fileURLToPath(new URL("../../",import.meta.url)));
const TIMEOUT=15*60*1000;
const [, , action, folder, recipient, ...extra]=process.argv;
if(extra.length||!["backup","verify"].includes(action)||!folder||(action==="backup"&&!recipient)||(action==="verify"&&recipient)){
  console.error("Usage: node scripts/recovery/backup-local.mjs backup ABSOLUTE_PRIVATE_FOLDER GPG_FINGERPRINT\n       node scripts/recovery/backup-local.mjs verify ABSOLUTE_BACKUP_SET_FOLDER");process.exit(2);
}
if(!path.isAbsolute(folder)||/^\\\\/.test(folder))throw Error("Choose an absolute local folder outside the repository.");
const root=await realpath(folder);
if(!(await stat(root)).isDirectory()||isWithin(repo,root,path.relative,path.isAbsolute))throw Error("Backup folder must exist outside the repository.");
function execCheck(command,args){
  const r=spawnSync(command,args,{encoding:"utf8",stdio:["ignore","pipe","pipe"],timeout:30000,windowsHide:true});
  if(r.error||r.status!==0)throw Error("Required command or public key unavailable: "+command);
  return r.stdout;
}
function startProcess(command,args,stdio){
  const child=spawn(command,args,{stdio,windowsHide:true});
  const done=new Promise((resolve,reject)=>{
    child.once("error",()=>reject(Error(command+" could not start.")));
    child.once("close",code=>code===0?resolve():reject(Error(command+" failed ("+code+").")));
  });
  // Observe rejection immediately, even when another pipeline operation fails first.
  done.catch(()=>{});
  return {child,done};
}
function meter(){
  const hash=createHash("sha256");let bytes=0;
  const stream=new Transform({transform(chunk,_,cb){hash.update(chunk);bytes+=chunk.length;cb(null,chunk)}});
  return {stream,finish:()=>({sha256:hash.digest("hex"),bytes})};
}
async function hashFile(file){
  const h=createHash("sha256");let bytes=0;
  for await(const chunk of createReadStream(file)){h.update(chunk);bytes+=chunk.length}
  return {sha256:h.digest("hex"),bytes};
}
async function regular(file){
  const info=await lstat(file);if(!info.isFile()||info.isSymbolicLink())throw Error("Invalid backup file.");
  return file;
}
async function dumpEncrypted(staging,part,key){
  const out=path.join(staging,part.name),m=meter();
  const dump=startProcess("supabase",dumpArgs(part),["ignore","pipe","ignore"]);
  const gpg=startProcess("gpg",["--batch","--no-tty","--trust-model","always","--recipient",key,"--output",out,"--encrypt"],["pipe","ignore","ignore"]);
  const timer=setTimeout(()=>{dump.child.kill();gpg.child.kill()},TIMEOUT);
  try{
    await Promise.all([pipeline(dump.child.stdout,m.stream,gpg.child.stdin),dump.done,gpg.done]);
    const p=m.finish(),c=await hashFile(await regular(out));
    if(!p.bytes||!c.bytes)throw Error("Empty dump.");
    return {plain_sha256:p.sha256,plain_bytes:p.bytes,encrypted_sha256:c.sha256,encrypted_bytes:c.bytes};
  }catch(err){dump.child.kill();gpg.child.kill();await Promise.allSettled([dump.done,gpg.done]);throw err}
  finally{clearTimeout(timer)}
}
async function decryptHash(name){
  const file=await regular(path.join(root,name)),h=createHash("sha256");let bytes=0;
  const dec=startProcess("gpg",["--no-tty","--decrypt",file],["ignore","pipe","ignore"]);
  const timer=setTimeout(()=>dec.child.kill(),TIMEOUT);
  try{
    await Promise.all([pipeline(dec.child.stdout,new Writable({write(chunk,_,cb){h.update(chunk);bytes+=chunk.length;cb()}})),dec.done]);
    return {sha256:h.digest("hex"),bytes};
  }catch(err){dec.child.kill();await Promise.allSettled([dec.done]);throw err}
  finally{clearTimeout(timer)}
}
try{
  if(action==="backup"){
    const io={
      preflight:async key=>{
        const help=execCheck("supabase",["db","dump","--help"]);
        for(const flag of ["--remote","--role-only","--data-only","--use-copy","--exclude"])if(!help.includes(flag))throw Error("Supabase CLI needs the current dump flags.");
        execCheck("gpg",["--version"]);
        const keys=execCheck("gpg",["--batch","--with-colons","--fingerprint","--list-keys",key]);
        if(!keys.split(/\r?\n/).some(l=>l.startsWith("fpr:")&&l.split(":")[9]===key))throw Error("GPG public key fingerprint not found.");
      },
      start:()=>mkdtemp(path.join(root,".petatoe-incomplete-")),
      now:()=>new Date().toISOString(),
      dumpEncrypted,
      writeManifest:(staging,m)=>writeFile(path.join(staging,"manifest.json"),JSON.stringify(m,null,2)+"\n",{flag:"wx",mode:0o600}),
      commit:async staging=>{
        const final=path.join(root,"petatoe-"+new Date().toISOString().replaceAll(":","-")+"-"+randomUUID().slice(0,8));
        await rename(staging,final);return final;
      },
      abort:staging=>rm(staging,{recursive:true,force:true})
    };
    const result=await createSet(io,recipient);
    console.log("Encrypted database dump set created:",result);
    console.log("Not a restore certificate. Storage objects excluded. Verify on a separate key-holding device.");
  }else{
    const manifest=JSON.parse(await readFile(await regular(path.join(root,"manifest.json")),"utf8"));
    const result=await verifySet({hashCipher:name=>regular(path.join(root,name)).then(hashFile),decryptHash},manifest);
    console.log("Verified encrypted/decrypted checksums for",result.verified_parts,"parts. No database restore was performed.");
  }
}catch(err){console.error("Backup operation failed:",err.message);process.exitCode=1}
