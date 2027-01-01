const fs=require('node:fs');const assert=require('node:assert/strict');
function verify(src){
 const {collectionInvoiceNotes,collectionReferenceMatches}=new Function(src.replace(/^export /gm,"")+"\nreturn {collectionInvoiceNotes,collectionReferenceMatches};")();
 const reference="PETATOE-"+"a".repeat(64),contractSession={contractNumber:"CTR-2027-OLD",ordinal:1,sessionCount:10},invoiceDisplay={appointmentNumber:"INS-2026-000867",contractDisplayNumber:"CTR-2027-1000002"},ordinary={appointmentNumber:"INS-2026-000888"};
 const checks=[],check=(name,f)=>{try{checks.push([name,!!f()])}catch{checks.push([name,false])}},reject=x=>{try{collectionInvoiceNotes(x);return false}catch{return true}};
 check("new contract",()=>collectionInvoiceNotes({reference,contractSession,invoiceDisplay})==="رقم العقد: CTR-2027-1000002 | رقم الموعد: INS-2026-000867 | جلسة 1 من 10");
 check("ordinary",()=>collectionInvoiceNotes({reference,invoiceDisplay:ordinary})==="رقم الموعد: INS-2026-000888");
 check("legacy contract",()=>collectionInvoiceNotes({reference,contractSession})===reference+" | جلسة 1 من 10 — من العقد رقم CTR-2027-OLD");
 check("legacy ordinary",()=>collectionInvoiceNotes({reference})===reference);
 check("internal discovery",()=>collectionReferenceMatches({po_number:reference,notes:"رقم الموعد: INS-2026-000888"},reference));
 check("invalid appointment",()=>reject({reference,invoiceDisplay:{appointmentNumber:"<script>"}}));
 check("missing display contract",()=>reject({reference,contractSession,invoiceDisplay:ordinary}));
 check("unexpected contract",()=>reject({reference,invoiceDisplay}));
 check("wrong contract display",()=>reject({reference,contractSession,invoiceDisplay:{...invoiceDisplay,contractDisplayNumber:"CTR-2027-OLD"}}));
 check("invalid ordinal",()=>reject({reference,contractSession:{...contractSession,ordinal:11},invoiceDisplay}));
 check("invalid internal reference",()=>reject({reference:"fake",invoiceDisplay:ordinary}));
 return checks;
}
const r=verify(fs.readFileSync('supabase/functions/daftra-execution/p10-document-notes.mjs','utf8'));assert.deepEqual(r.filter(x=>!x[1]),[]);console.log('P10_READABLE_NOTES_PASS '+r.length);
