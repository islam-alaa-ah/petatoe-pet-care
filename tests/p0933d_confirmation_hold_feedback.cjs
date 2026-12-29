const assert=require('node:assert/strict'),fs=require('node:fs');
(async()=>{
 const source=fs.readFileSync('assets/js/installations-service.js','utf8');
 const start=source.indexOf('  function readinessMayWait('),end=source.indexOf('  async function prepareDaftraIssuePilot(',start);
 assert(start>=0&&end>start);
 const make=new Function('currentAppointmentUserId','invoiceHandoffActorAllowed','reviewDaftraIssueHandoff',source.slice(start,end)+'\nreturn waitDaftraIssueReadiness;');
 const base={revision:6,mode:'manual',scopeReady:true,controlledEnabled:true,controlledCandidate:true,generalEligible:false,scopeSha256:'a'.repeat(64),coverageFresh:false,evidenceRefresh:'hold'};
 async function exercise(rows,{current=()=>true,expectedHash}={}){
  let reads=0,waits=0,checks=0;
  const f=make(()=>1,()=>true,async()=>rows[Math.min(reads++,rows.length-1)]);
  const result=await f({}, {revision:6,expectedHash,isCurrent:current,checkMode:async()=>{checks++},wait:async ms=>{assert.equal(ms,10000);waits++}});
  return {result,reads,waits,checks};
 }
 const held=await exercise([base]);assert.equal(held.waits,0);assert.equal(held.reads,1);assert.equal(held.result.generalEligible,false);
 const pending={...base,evidenceRefresh:'pending'},ready={...pending,generalEligible:true,coverageFresh:true,evidenceRefresh:'idle'};
 const renewed=await exercise([pending,pending,ready]);assert.equal(renewed.waits,2);assert.equal(renewed.result.generalEligible,true);
 const failed=await exercise([pending,base]);assert.equal(failed.waits,1);assert.equal(failed.result.generalEligible,false);
 const idle=await exercise([{...base,evidenceRefresh:'idle'},ready]);assert.equal(idle.waits,1);
 const timeout=await exercise([pending]);assert.equal(timeout.waits,24);assert.equal(timeout.result.generalEligible,false);
 const notCandidate=await exercise([{...base,controlledCandidate:false}]);assert.equal(notCandidate.waits,0);
 await assert.rejects(()=>exercise([pending,{...ready,scopeSha256:'b'.repeat(64)}]),/P09_AUTHORIZATION_SCOPE_CHANGED/);
 await assert.rejects(()=>exercise([pending],{current:()=>false}),/P09_AUTHORIZATION_SESSION_CHANGED/);
 const ui=fs.readFileSync('assets/js/installation-completion.js','utf8');
 assert(ui.includes('P09_AUTHORIZATION_EVIDENCE_HOLD'));
 assert(ui.includes('تعذر تجديد دليل الفوترة'));
 new Function(source);new Function(ui);
 console.log('P0933D_CONFIRMATION_HOLD_FEEDBACK_PASS');
})().catch(e=>{console.error(e);process.exitCode=1});
