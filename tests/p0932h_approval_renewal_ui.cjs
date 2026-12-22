const assert=require('node:assert/strict');
const fs=require('node:fs');

async function runFixtures(assert,ui,completion){
 let checks=0;const eq=(a,b)=>{assert.equal(a,b);checks++};
 const start=ui.indexOf('const unsentIssue='),end=ui.indexOf('// One explicitly authorized issue;',start);
 assert(start>=0&&end>start);
 const {unsentIssue,issueReady,renewalPending,canRequestIssue,renewalRetry,awaitIssueAuthorization}=new Function(ui.slice(start,end)+'\nreturn {unsentIssue,issueReady,renewalPending,canRequestIssue,renewalRetry,awaitIssueAuthorization};')();
 const id='00000000-0000-4000-8000-000000000093',base={issueId:id,status:'awaiting_issue',executionState:'none',controlledLive:false};
 const model=(row=base,mode='manual',revision=6)=>({mode,revision,queue:row?[row]:[]});
 const ready={...base,controlledLive:true},reserved={...base,executionState:'reserved'};
 eq(canRequestIssue(model(),base),true);
 eq(canRequestIssue(model(reserved),reserved),true);
 eq(issueReady(model(),base),false);
 eq(renewalPending(model(),base),true);
 eq(canRequestIssue(model(ready),ready),true);
 eq(issueReady(model(ready),ready),true);
 eq(canRequestIssue(model(base,'live'),base),true);
 eq(canRequestIssue(model(base,'simulation'),base),false);
 for(const state of ['sent_unknown','hold','remote_verified','complete','reversed','unknown']){
  const row={...base,executionState:state};
  eq(canRequestIssue(model(row),row),false);
  eq(renewalRetry({status:'HOLD',reason:'LIVE_NOT_AUTHORIZED',writeAttempts:0},model(row),row),false);
 }
 eq(canRequestIssue(model({...base,controlledLive:undefined}),{...base,controlledLive:undefined}),false);
 eq(canRequestIssue(model({...base,status:'complete'}),{...base,status:'complete'}),false);
 const zero={status:'HOLD',reason:'LIVE_NOT_AUTHORIZED',writeAttempts:0};
 eq(renewalRetry(zero,model(),base),true);
 eq(renewalRetry({...zero,writeAttempts:1},model(),base),false);
 eq(renewalRetry({...zero,writeAttempts:undefined},model(),base),false);
 eq(renewalRetry({...zero,reason:'RESULT_UNCONFIRMED'},model(),base),false);
 eq(renewalRetry(null,model(),base),false);
 eq(renewalRetry(zero,model(base,'simulation'),base),false);
 let waits=0,reads=0,notifications=0;
 const fresh=await awaitIssueAuthorization({model:model(),id,revision:6,same:()=>true,wait:async ms=>{eq(ms,10000);waits++},read:async()=>{reads++;return model(reads===2?ready:base)},notify:()=>notifications++});
 eq(waits,2);eq(reads,2);eq(notifications,2);eq(issueReady(fresh,fresh.queue[0]),true);
 let timeoutReads=0;
 const timeout=await awaitIssueAuthorization({model:model(),id,revision:6,same:()=>true,wait:async()=>{},read:async()=>{timeoutReads++;return model()}});
 eq(timeoutReads,24);eq(renewalPending(timeout,timeout.queue[0]),true);eq(issueReady(timeout,timeout.queue[0]),false);
 const disappeared=await awaitIssueAuthorization({model:model(),id,revision:6,same:()=>true,wait:async()=>{},read:async()=>model(null)});
 eq(disappeared.queue.length,0);eq(issueReady(disappeared,undefined),false);
 await assert.rejects(()=>awaitIssueAuthorization({model:model(),id,revision:6,same:()=>true,wait:async()=>{},read:async()=>model(base,'manual',7)}),/P09_AUTHORIZATION_SCOPE_CHANGED/);checks++;
 let active=true;
 await assert.rejects(()=>awaitIssueAuthorization({model:model(),id,revision:6,same:()=>active,wait:async()=>{active=false},read:async()=>{throw Error('must not read changed session')}}),/P09_AUTHORIZATION_SESSION_CHANGED/);checks++;
 eq(ui.includes('const requestIssue=canRequestIssue(model,r),recoverIssue=recoverable(r);'),true);
 eq(ui.includes("if(requestIssue)choices.push(['issue','issueNow']);"),true);
 eq(ui.includes("if(recoverIssue)choices.push(['resume','resumeNow']);"),true);
 eq(ui.includes('if(!uuid(r.issueId)||(!requestIssue&&!recoverIssue))actions.append(locked)'),true);
 eq(ui.includes("op.reason='AUTOMATIC_AUTHORIZATION_PENDING';return;"),true);
 eq(completion.includes("const renewalWaiting=p.state==='hold'&&p.reason==='AUTOMATIC_AUTHORIZATION_PENDING';"),true);
 eq(completion.includes('يمكنك متابعة نفس الطلب دون إعادة إنشائه'),true);
 new Function(ui);new Function(completion);checks+=2;
 return checks;
}

runFixtures(assert,fs.readFileSync('assets/js/daftra-invoice-workspace.js','utf8'),fs.readFileSync('assets/js/installation-completion.js','utf8')).then(n=>console.log('P0932H_APPROVAL_RENEWAL_UI_PASS '+n)).catch(e=>{console.error(e);process.exitCode=1;});
