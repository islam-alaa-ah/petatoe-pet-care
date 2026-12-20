import {createCorrectionRefundHandler} from '../supabase/functions/daftra-execution/correction-refund-handler.mjs';
export async function runTests(){
 let n=0;const ok=x=>{if(!x)throw Error('assertion '+(n+1));n++},cp=x=>JSON.parse(JSON.stringify(x));
 const date='2026-12-20',cycle='12345678-1234-4234-8234-123456789abc',issue='22345678-1234-4234-8234-123456789abc',actor='32345678-1234-4234-8234-123456789abc',visit='42345678-1234-4234-8234-123456789abc',reference='PETATOE-RET-'+cycle,hash='a'.repeat(64);
 const intent={branchId:'1',clientId:'10',storeId:'2',sourceId:'1',executionDate:date,lines:[{stock:false}]},p={issueRequestId:issue,intent,paymentEvents:[]};
 const scope={reason:'AUDIT_SCOPE_READY',revision:6,dispatchAllowed:false,queueState:'complete',snapshot:{reason:'STORED_PLAN_INTEGRITY_PASS',ledgerState:'complete',remoteId:'11',fingerprint:hash,plan:p},finalization:{remoteInvoice:'11',invoiceJournal:'31'}};
 const plan={gross:'115.00',reversedTotal:'50.00',uncollected:'65.00',payments:[]};
 const origin={state:'none',origin:{originSha256:hash,gross:plan.gross,collected:plan.reversedTotal,origin:{ledger:{plan:p},issue:{snapshot:{executionDate:date}},visits:[{id:visit}],activeVisitIds:[visit],stockPending:null,stockEvidence:null,warehouseActions:[]}}};
 const send={action:'correction_refund_send',issueId:issue,revision:6,confirmFullReversal:true,date,expectedGross:plan.gross,expectedReversed:plan.reversedTotal,reason:'correction test'},req=action=>({action,issueId:issue,revision:6});
 const mk=(id,type,customer,sub=null)=>({id,client_id:customer,staff_id:'5',branch_id:'1',type,draft:'0',source_type:null,source_id:null,subscription_id:sub});
 const b0={refunds:[mk('91','6','99')],credits:[mk('92','5','99')]},refund=mk('12','6','10','11');
 const policy={adminVerified:true,branchId:1,staffId:3,roleId:4,permissions:[24,2109,2118,4,25,131],observedAt:new Date(Date.now()-1000).toISOString(),expiresAt:new Date(Date.now()+60000).toISOString(),usernameSha256:'digest',refunds:[['91','99','5','1','6','0',null,null,null]],credits:[['92','99','5','1','5','0',null,null,null]]};
 function fixture(fault='',allowDispatch=true){
  let state={state:'none',active:true,coverageFresh:true},claims=0,posts=0,verifies=0,releases=0,exists=false,scans=0;
  const ports={authenticate:async()=>actor,now:()=>date,allowDispatch,
   preview:async()=>({data:{reason:'REFUND_PAYMENT_REVERSAL_PREVIEW',gross:plan.gross,reversedTotal:plan.reversedTotal,uncollected:plan.uncollected,proposedDate:date,paymentCount:1,laterPaymentCount:0,stockReviewRequired:fault==='stock',payments:[]},evidence:{actor,scope,plan,later:[]}}),
   port:async(a,i,r,action,payload)=>{
    if(a!==actor||i!==issue||r!==6)throw Error('denied');
    if(action==='status')return cp(state);
    if(action==='origin')return cp(origin);
    if(action==='reserve_claim'){claims++;if(state.state!=='none')throw Error('duplicate');state={state:'sent_unknown',claimed:false,claimRecorded:true,cycleId:cycle,reference,originSha256:hash,originalPlan:p,reversalPlan:plan,active:true,coverageFresh:true};if(fault==='claim_timeout')throw Error('timeout');return {...cp(state),claimed:true}}
    if(action==='verify_financial'){verifies++;if(fault==='verify_fail')throw Error('proof');state={...state,state:'financial_verified',refund:'12',refundJournal:'32'};return {financialVerified:true}}
    if(action==='release'){releases++;if(fault==='release_fail')throw Error('release');state={...state,state:'released'};return {released:true}}throw Error('unexpected RPC');
   },
   readScope:async()=>scope,coverage:async()=>policy,usernameDigest:async()=> 'digest',
   checkClaim:(a,b)=>{if(a.claimed!==true||b.claimed!==false||b.state!=='sent_unknown'||a.cycleId!==b.cycleId||fault==='claim_mismatch')throw Error('REFUND_CLAIM_HOLD')},
   wireBody:()=>({}),verifyPreparation:async()=>{if(fault==='changed')throw Error('REFUND_CHANGED');return true},rebuildPayments:async()=>fault==='payment_changed'?{...plan,reversedTotal:'49.00'}:plan,
   checkCoverage:async()=>{if(fault==='coverage')throw Error('coverage');return true},
   verifyReadback:async()=>{if(fault==='proof')throw Error('proof');return {cycleId:cycle,reference,refund:'12',refundJournal:'32',reversedTotal:plan.reversedTotal,payments:[]}},
   transportFor:()=>({readWarehouseInvoice:async()=>({}),readBranchLinkedDocuments:async()=>{scans++;return exists||fault==='duplicate_remote'?{refunds:[...b0.refunds,refund],credits:b0.credits}:b0},
    readLinkedDocuments:async()=>({refunds:exists||fault==='duplicate_remote'?[refund]:[],credits:[]}),readJournalHeaders:async()=>[{JournalTransaction:[{subkey:'client',journal_account_id:'101'}]}],readRefundReceiptDetail:async()=>({}),
    sendCorrectionRefundOnce:async()=>{posts++;exists=fault!=='no_remote';if(fault==='timeout')throw Error('network');return fault==='wrong_id'?'13':'12'}})
  };
  const run=(b=send,t='Bearer valid')=>createCorrectionRefundHandler(ports)(b,t);
  return {run,counts:()=>[claims,posts,verifies,releases],setFault:x=>{fault=x},setExists:x=>{exists=x},getState:()=>state};
 }
 let f=fixture();let x=await f.run();ok(x.data.status==='COMPLETE'&&x.data.unlockAllowed===true&&x.data.writeAttempts===1&&x.data.financialVerified===true);ok(f.counts().join()==='1,1,1,1');x=await f.run(req('correction_refund_recover'));ok(x.data.status==='COMPLETE'&&x.data.writeAttempts===0);ok(f.counts().join()==='1,1,1,1');
 f=fixture('',false);x=await f.run();ok(x.data.reason==='REFUND_CORRECTION_DISPATCH_DISABLED'&&f.counts().join()==='0,0,0,0');x=await f.run(req('correction_refund_prepare'));ok(x.data.status==='PREVIEW_ONLY'&&x.data.canSend===false&&!('evidence'in x.data)&&!('body'in x.data));ok(f.counts().join()==='0,0,0,0');
 f=fixture();x=await f.run({...send,expectedReversed:'49.00'});ok(x.data.reason==='REFUND_PREVIEW_CHANGED'&&f.counts().join()==='0,0,0,0');x=await f.run({...send,confirmFullReversal:false});ok(x.http===400);x=await f.run(send,'bad');ok(x.http===401);x=await f.run({...send,extra:true});ok(x.http===400);
 for(const fault of ['stock','claim_timeout','claim_mismatch','changed','payment_changed','duplicate_remote']){f=fixture(fault);x=await f.run();ok(x.data.status==='HOLD'&&x.data.unlockAllowed===false&&f.counts()[1]===0&&f.counts()[2]===0);if(fault!=='stock'){f.setFault('');x=await f.run(req('correction_refund_recover'));ok(x.data.status==='HOLD'&&f.counts()[1]===0)}}
 for(const fault of ['timeout','wrong_id','proof','coverage','verify_fail','release_fail','no_remote']){f=fixture(fault);x=await f.run();ok(x.data.status==='HOLD'&&x.data.unlockAllowed===false&&f.counts()[1]===1);x=await f.run();ok(x.data.status==='HOLD'&&f.counts()[1]===1);f.setFault('');if(fault==='no_remote'){x=await f.run(req('correction_refund_recover'));ok(x.data.status==='HOLD'&&f.counts()[1]===1);f.setExists(true)}x=await f.run(req('correction_refund_recover'));ok(x.data.status==='COMPLETE'&&x.data.writeAttempts===0&&x.data.unlockAllowed===true&&f.counts()[1]===1)}
 f=fixture();x=await f.run(req('correction_refund_status'));ok(x.data.cycleState==='none'&&x.data.canPrepare===true&&!('originalPlan'in x.data));x=await f.run(req('correction_refund_recover'));ok(x.data.status==='HOLD'&&f.counts().join()==='0,0,0,0');
 return n;
}
if(typeof Deno!=='undefined'&&import.meta.main)console.log('P0929D3_ORCHESTRATION_'+await runTests()+'_PASS');
