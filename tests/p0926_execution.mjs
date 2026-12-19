import assert from 'node:assert/strict';
import {executeGeneral} from '../supabase/functions/daftra-execution/general-execution.mjs';
import {canonicalStockCoverage,verifyExpandedCoverage} from '../supabase/functions/daftra-execution/expanded-execution.mjs';
import {canonicalLinkedRows,verifyHistoricalLinkedCoverage} from '../supabase/functions/daftra-execution/historical-linked-coverage.mjs';

// No network or database. Exercise the production orchestrator with an in-memory ledger.
const args={actor:'test',issueId:'test',revision:7,action:'issue'};
function fixture(fault=''){
 let sends=0,reads=0,commits=0;
 const snap={scopeKey:'s',fingerprint:'f',plan:{issueRequestId:'test'},operationId:'op',ledgerRevision:0,ledgerState:'reserved',reason:'STORED_PLAN_INTEGRITY_PASS'};
 const state={mode:'manual',controlledLive:true,revision:7,queueState:'awaiting_issue',ledger:snap};
 const ports={
  status:()=>structuredClone(state),build:()=>({}),pause:()=>{},
  evidence:(l,{absence})=>{
   if(absence)return {reason:'PRE_SEND_MATCH',fingerprint:'f',remoteAbsenceProven:fault!=='duplicate'};
   reads++;
   if(fault==='pending'||(fault==='delay'&&reads<3))return {reason:'ELECTRONIC_STATUS_HOLD'};
   return {proof:{operationId:'op',ledgerRevision:1,fingerprint:fault==='mismatch'?'other':'f',remoteInvoice:'15',invoiceNumber:'200'}};
  },
  reserve:()=>({state:'reserved',operationId:'op',fingerprint:'f'}),
  claim:()=>{
   if(state.ledger.ledgerState!=='reserved')return null;
   state.ledger={...snap,ledgerRevision:1,ledgerState:'sent_unknown'};
   return {state:'sent_unknown',operationId:'op',fingerprint:'f',ticket:'t'};
  },
  consume:()=>{
   if(fault==='stop')state.controlledLive=false;
   if(fault==='edit')state.ledger.plan={...snap.plan,amount:999};
   return {consumed:fault!=='ticket',operationId:'op',fingerprint:'f',plan:snap.plan};
  },
  send:()=>{sends++;if(fault==='timeout')throw Error('lost');return '15';},
  commit:()=>{
   commits++;state.queueState='complete';state.ledger={...state.ledger,ledgerState:'complete',remoteId:'15'};
   return {state:'complete',operationId:'op',remoteId:'15',localLinkVerified:true};
  }
 };
 return {state,run:(action='issue')=>executeGeneral({...args,action},ports),counts:()=>[sends,reads,commits]};
}
for(const fault of ['duplicate','stop','edit','ticket','pending','mismatch','timeout','delay','']){
 const f=fixture(fault),r=await f.run();
 assert.equal(r.status,['delay',''].includes(fault)?'COMPLETE':'HOLD',fault);
 assert.equal(r.retryAllowed,false);
 assert.deepEqual(f.counts(),({pending:[1,3,0],mismatch:[1,1,0],timeout:[1,0,0],delay:[1,3,1],'':[1,1,1]})[fault]??[0,0,0]);
 if(fault==='timeout'){
  assert.equal((await f.run()).reason,'RECOVERY_ONLY');
  assert.equal((await f.run('resume')).status,'COMPLETE');
  assert.deepEqual(f.counts(),[1,1,1]);
 }
}
const race=fixture();
await Promise.all([race.run(),race.run()]);
assert.deepEqual(race.counts(),[1,1,1]);
assert.equal((await race.run()).reason,'ALREADY_COMPLETE');

const now=()=>Date.parse('2026-12-20T10:00:00Z'),usernameDigest=()=> 'a'.repeat(64);
const base={adminVerified:true,branchId:1,staffId:3,roleId:4,usernameSha256:usernameDigest(),
 observedAt:'2026-12-20T09:59:00Z',expiresAt:'2026-12-20T10:10:00Z'};
const row=type=>({id:type,client_id:1,staff_id:2,branch_id:1,type,draft:0,source_type:null,source_id:null,subscription_id:null});
const branch={refunds:[row(6)],credits:[row(5)]};
const linked={now,usernameDigest,readBranch:()=>branch,visible:{linkedVisibleComplete:true,linkedCandidateCount:0,referenceSearchMatch:true},
 scope:{reason:'AUDIT_SCOPE_READY',revision:7,finalization:{remoteInvoice:'15'},snapshot:{ledgerState:'complete',fingerprint:'f',plan:{issueRequestId:'test',intent:{clientId:'1'}}}},
 baseline:{...base,issueId:'test',fingerprint:'f',revision:7,permissions:[24,2109,2118],refunds:canonicalLinkedRows(branch.refunds,6),credits:canonicalLinkedRows(branch.credits,5)},
 documents:{invoices:[{id:'15',client_id:'1',summary_refund:0,summary_credit_note:0}]}};
assert.equal((await verifyHistoricalLinkedCoverage(linked)).linkedHistoricalCoverageMatch,true);
for(const [key,type] of [['refunds',6],['credits',5]]){
 const rows=[{...row(type),subscription_id:15}];
 const result=await verifyHistoricalLinkedCoverage({...linked,readBranch:()=>({...branch,[key]:rows}),baseline:{...linked.baseline,[key]:canonicalLinkedRows(rows,type)}});
 assert.equal(result.linkedCoverageReason,'LINK_CANDIDATE_HOLD');
}
for(const field of ['summary_refund','summary_credit_note']){
 const inv={...linked.documents.invoices[0],[field]:1};
 assert.equal((await verifyHistoricalLinkedCoverage({...linked,documents:{invoices:[inv]}})).linkedHistoricalCoverageMatch,false);
}
const stores=['1','2','3'].map(storeId=>{
 const shared={id:1,branch_id:1,store_id:storeId,order_id:1,status:3,currency_code:'SAR'};
 return {requisitions:{complete:true,storeId,rows:[{...shared,staff_id:2,to_store_id:null,type:2,order_type:3,date:'2026-12-20'}]},
 movements:{complete:true,storeId,rows:[{...shared,added_by:2,product_id:1,ref_id:1,source_type:103,transaction_type:2,ignored:0,quantity:-1,quantity2:null,unit_factor:null,unit_factor_id:null,cost:1,currency_rate:1,received_date:'2026-12-20'}]}};
});
const policy={...base,stores:stores.map(s=>canonicalStockCoverage(s.movements.storeId,s))};
const options={now,usernameDigest,plan:{intent:{storeId:'1',lines:[{stock:false}]}}};
assert.ok(await verifyExpandedCoverage(policy,stores,options));
for(const change of [s=>s.pop(),s=>s[0].movements.complete=false,s=>s[1].movements.rows[0].quantity=-2,s=>s[2].requisitions.rows[0].store_id='1',s=>s[0].movements.rows.push(s[0].movements.rows[0])]){
 const s=structuredClone(stores);change(s);assert.equal(await verifyExpandedCoverage(policy,s,options),null);
}
assert.equal(await verifyExpandedCoverage(policy,stores,{...options,now:()=>now()+900000}),null);
assert.equal(await verifyExpandedCoverage(policy,stores,{...options,usernameDigest:()=> 'wrong'}),null);
console.log('Dispatch, read-only recovery, linked documents and inventory coverage PASS');
