const fs=require('node:fs'),assert=require('node:assert/strict');
const u=fs.readFileSync('assets/js/installation-completion.js','utf8');
const part=(a,b)=>u.slice(u.indexOf('  function '+a+'('),u.indexOf('  function '+b+'(',u.indexOf('  function '+a+'(')));
const validate=part('p0931ValidateReceiptRead','p09ReplacementDraftAllowed').split('\n  function ')[0];
const {draft,read,valid}=new Function('moneyCents','normalizePaymentMethod',validate+part('p09CorrectionDraft','p09CorrectionAvailable')+';return {draft:p09CorrectionDraft,read:p09CorrectionReadback,valid:p0931ValidateReceiptRead}')(x=>Math.round(Number(x)*100),x=>x);
const first={method:'دفع إلكتروني',amount:'237.00',eventId:'266',reference:null,collectedAt:'2026-12-29T15:47:21Z'};
const proof={state:'method_required',code:'P0931_CONFIRMATION_RECEIPTS',dispatchAllowed:false,rows:[first],total:'237.00'};
assert(valid(proof));
for(const method of ['نقدي','تحويل بنكي','بطاقة / شبكة']){
 const d=draft(proof,'266','237','تعديل طريقة الدفع',237,237,method);
 assert.equal(d.expected[0].method,method);assert.equal(d.total,23700);
 const result={...proof,state:'verified',rows:[{...first,eventId:'267',method}],batchId:'a',replay:false};
 assert(read(result,d,'a'));assert(read({...result,replay:true},d,'a'));assert(!read({...result,rows:[first]},d,'a'));
}
for(const m of ['دفع إلكتروني','invalid',''])assert.throws(()=>draft(proof,'266','237','تعديل الدفع',237,237,m));
const split={...proof,state:'verified',total:'247.00',rows:[{...first,method:'نقدي'},{...first,eventId:'267',amount:'10.00',method:'تحويل بنكي'}]};
assert.equal(draft(split,'266','237','تصحيح',247,247,'بطاقة / شبكة').expected[1].method,'تحويل بنكي');
assert.equal(draft(split,'266','230','تصحيح',247,247).total,24000);
assert.throws(()=>draft(split,'266','238','تصحيح',247,247));
assert.throws(()=>draft(split,'266','237','تصحيح',247,247,'نقدي'));
assert(!valid({...proof,dispatchAllowed:true}));
console.log('method correction checks passed');
const addressHint=u.includes("updated?.reason==='CUSTOMER_NATIONAL_ADDRESS_REVIEW'")&&u.includes("p.reason==='CUSTOMER_NATIONAL_ADDRESS_REVIEW'");
assert(addressHint,'address review must be distinguishable from an ambiguous write');
assert(u.includes('updated.remoteWrites===0'));
