// Read-only compatibility gate. Does not copy, delete, publish or change browser storage.
import fs from 'node:fs';import path from 'node:path';import {createHash} from 'node:crypto';
const root=process.argv[2];if(!root){console.error('Usage: node TOOLS/preflight.mjs /path/to/current/project');process.exit(2);}
const manifest=JSON.parse(fs.readFileSync(new URL('../MANIFEST.json',import.meta.url),'utf8'));
const hash=file=>fs.existsSync(file)?createHash('sha256').update(fs.readFileSync(file)).digest('hex'):null;
let release=null;try{release=JSON.parse(fs.readFileSync(path.join(root,'version.json'),'utf8')).version;}catch(_){}
const mismatches=[],states=[];
for(const row of manifest.updateFiles){const current=hash(path.join(root,row.path));if(current===row.sha256)states.push('post');else if(current===row.baselineSha256)states.push('pre');else mismatches.push({path:row.path,status:current?'DIFFERENT_CONTENT':'MISSING_REQUIRED_BASE_FILE'});}
for(const row of manifest.protectedUnchangedFiles){if(hash(path.join(root,row.path))!==row.sha256)mismatches.push({path:row.path,status:'PROTECTED_BASELINE_DIFFERS'});}
let status='REVIEW_REQUIRED';if(!mismatches.length&&release===manifest.baselineRelease&&states.every(s=>s==='pre'))status='READY_FOR_154_PATCH';else if(!mismatches.length&&release===manifest.release&&states.every(s=>s==='post'))status='ALREADY_154_FILES_MATCH';
console.log(JSON.stringify({phase:manifest.phase,installedRelease:release,targetRelease:manifest.release,status,filesChecked:manifest.updateFiles.length,protectedFilesChecked:manifest.protectedUnchangedFiles.length,mismatches,noFilesWritten:true},null,2));if(status==='REVIEW_REQUIRED')process.exitCode=1;
