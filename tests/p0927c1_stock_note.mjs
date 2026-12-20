import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const completion=readFileSync(new URL('../assets/js/installation-completion.js',import.meta.url),'utf8');
const workspace=readFileSync(new URL('../assets/js/daftra-invoice-workspace.js',import.meta.url),'utf8');
const source=completion.slice(completion.indexOf('  function expandedPreviewMessage('),completion.indexOf('  async function linkP0925ExistingCustomer('));
const message=new Function(source+';return expandedPreviewMessage;')();
const p={status:'PREVIEW_ONLY',dispatchAllowed:false,financialApproved:false,writeAttempts:0,lineCount:2,serviceLines:1,stockLines:1,missingStock:0,insufficientStock:0,unitReviewPending:0,postingReviewPending:0,net:100,vat:15,gross:115,snapshotFresh:true,routeApproved:true};
let count=0;
for(const [changes,expected] of [[{},false],[{insufficientStock:1},true],[{missingStock:1},true],[{snapshotFresh:false},true],[{stockLines:0,serviceLines:2},false]]){
 for(const lang of ['ar','en']){
  const s=message({expandedPreview:{...p,...changes}},lang);
  assert.equal(s.includes(lang==='ar'?'راجع شاشة الصرف':'review the dispatch screen'),expected);
  assert.ok(s.includes(lang==='ar'?'تستمر فحوصات الفاتورة المالية':'Invoice financial checks'));
  count+=2;
 }
}
assert.equal(message({expandedPreview:{...p,dispatchAllowed:true}},'ar'),'');count++;
assert.ok(completion.includes("['EXPANDED_STOCK_HOLD','EXPANDED_BALANCE_READ_HOLD'].includes(live.reason)"));count++;
assert.ok(workspace.includes("flowPost:['التحقق من القيود المحاسبية للفاتورة والتحصيل','Verify invoice and payment journals']"));count++;
console.log('P0927C1 note '+count+' PASS');
