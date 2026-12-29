import assert from 'node:assert/strict';
import {originalReceiptEvidence,preparePaymentReversals,buildReversalPayments,verifyReversalPayments} from '../supabase/functions/daftra-execution/payment-reversal.mjs';
import {createPaymentReversalPreview} from '../supabase/functions/daftra-execution/refund-reversal-preview.mjs';
import {canonicalLinkedRows} from '../supabase/functions/daftra-execution/historical-linked-coverage.mjs';
const issue='11111111-1111-4111-8111-111111111111',actor='22222222-2222-4222-8222-222222222222',operation='33333333-3333-4333-8333-333333333333',date='2026-12-19',now='2026-12-20';
let n=0;const eq=(a,b,l)=>{assert.equal(a,b,l);n++},clone=x=>JSON.parse(JSON.stringify(x)),hold=async f=>{let rejected=false;try{await f()}catch{rejected=true}eq(rejected,true)};
const request={action:'refund_payment_preview',issueId:issue,revision:6};
const flags={status:'REVIEW_REQUIRED',writeAttempts:0,dispatchAllowed:false,retryAllowed:false,invoiceContentMatch:true,paymentContentMatch:true,electronicStatusValid:true,taxDetailMatch:true,journalArithmeticMatch:true,localLinkVerified:true,referenceSearchMatch:true,accountJournalMatch:true,linkedVisibleComplete:true,linkedCandidateCount:0};
function fixture({amounts=['115.00'],methods=['bank'],legacy=false,laterCount=0}={}){
 const treasury=m=>m==='cash'?'1':'2',account=t=>t==='1'?'501':'502',money=x=>Number(x).toFixed(2);
 const evidence=amounts.map((a,i)=>({remotePayment:String(110+i),paymentJournal:String(210+i),amount:a,method:methods[i],treasuryId:treasury(methods[i]),date,reference:'PETATOE-PAY-'+(i+1)}));
 const total=amounts.reduce((a,b)=>a+Number(b),0),original=evidence.slice(0,evidence.length-laterCount),later=evidence.slice(evidence.length-laterCount).map(x=>({...x,state:'complete'})),initial=original.reduce((a,b)=>a+Number(b.amount),0);
 const scope={reason:'AUDIT_SCOPE_READY',queueState:'complete',revision:6,dispatchAllowed:false,mode:'manual',snapshot:{reason:'STORED_PLAN_INTEGRITY_PASS',ledgerState:'complete',remoteId:'401',fingerprint:'a'.repeat(64),plan:{issueRequestId:issue,schemaVersion:legacy?1:4,intent:{branchId:'1',clientId:'901',gross:'115.00',net:'100.00',vat:'15.00',invoiceDate:date,roundingContract:legacy?null:'EXPANDED_COLLECTION_V4',lines:[{productId:'247',quantity:'1',stock:false}]},paymentEvents:original.map(x=>({amount:x.amount,method:x.method,treasuryId:x.treasuryId,date:x.date,reference:x.reference}))}},finalization:{remoteInvoice:'401',invoiceJournal:'801',remotePayment:legacy?original[0]?.remotePayment:null,paymentJournal:legacy?original[0]?.paymentJournal:null,...(!legacy?{collection:{paymentCount:original.length,payments:original,collected:money(initial),outstanding:money(115-initial),gross:'115.00'}}:{})}};
 function pay(x,refund=false){return {id:x.remotePayment,invoice_id:refund?'402':'401',amount:refund?'-'+x.amount:x.amount,status:'1',branch_id:'1',currency_code:'SAR',payment_method:x.method,treasury_id:x.treasuryId,date:x.date+' 00:00:00',transaction_id:x.reference};}
 function j(x,reverse=false){
  const amt=Number(x.amount),id=x.paymentJournal;
  return {id,entity_type:'invoice_payment',entity_id:x.remotePayment,date:x.date,branch_id:'1',currency_code:'SAR',currency_rate:'1',draft:'0',is_automatic:'1',total_debit:amt,total_credit:amt,currency_debit:amt,currency_credit:amt,JournalTransaction:[['treasury',account(x.treasuryId),amt,0],['client','503',0,amt]].map(([subkey,journal_account_id,d,c],i)=>{if(reverse)[d,c]=[c,d];return {id:String(Number(id)*10+i),journal_id:id,subkey,journal_account_id,debit:d,credit:c,currency_debit:d,currency_credit:c,currency_code:'SAR',currency_rate:'1'}})};
 }
 const row={id:'401',client_id:'901',branch_id:'1',type:'0',e_invoice_status:'Valid',summary_total:'115.00',summary_paid:money(total),summary_unpaid:money(115-total),summary_refund:'0.00',InvoicePayment:evidence.map(x=>pay(x))};
 const details=Object.fromEntries(evidence.map(x=>[x.remotePayment,pay(x)])),journals=Object.fromEntries(evidence.map(x=>[x.remotePayment,[j(x)]]));
 const branch={refunds:[{id:'900',client_id:'999',staff_id:'2',branch_id:'1',type:'6',draft:'0',source_type:null,source_id:null,subscription_id:'800'}],credits:[{id:'901',client_id:'999',staff_id:'2',branch_id:'1',type:'5',draft:'0',source_type:null,source_id:null,subscription_id:'801'}]},client={refunds:[],credits:[]};
 const time=Date.now(),policy={adminVerified:true,branchId:1,staffId:3,roleId:4,permissions:[24,2109,2118,4,25,131],usernameSha256:'b'.repeat(64),observedAt:new Date(time-1000).toISOString(),expiresAt:new Date(time+600000).toISOString(),refunds:canonicalLinkedRows(branch.refunds,6),credits:canonicalLinkedRows(branch.credits,5)};
 const tr={readInvoicePaymentDetail:id=>clone(details[id]),readJournalHeaders:(k,id)=>k==='invoice'?[{id:'801',JournalTransaction:[{subkey:'client',journal_account_id:'503'}]}]:clone(journals[id]),readAccountsByEntity:(k,id)=>({reason:'ACCOUNT_NATIVE_MATCH',rows:[{id:k==='client'?'503':account(id),entity_id:String(id),entity_type:k,branch_id:'1',type:'1',journal_cat_id:k==='client'?'31':String(id)==='1'?'35':'36',is_hidden:'0'}]}),readWarehouseInvoice:()=>clone(row),readBranchLinkedDocuments:()=>clone(branch),readLinkedDocuments:()=>clone(client)};
 const state={scope,coverageFresh:true,operation:null},laterState={scope,receipts:later,count:later.length,outstanding:money(115-total),canSend:true};
 const ports={authenticate:()=>actor,readStatus:()=>clone(state),readLater:()=>clone(laterState),transportFor:()=>tr,auditOriginal:()=>clone(flags),coverage:()=>policy,usernameDigest:()=>policy.usernameSha256,now:()=>now,collectionAudit:()=>({result:{...flags,reason:later.length?'LATER_COLLECTION_REMOTE_MATCH':'JOURNAL_STRUCTURE_MATCH',laterCollectionRemoteVerified:later.length>0,paymentContentMatch:later.length===0},laterProofs:later})};
 const prepare=()=>preparePaymentReversals({scope,row,originalClientAccount:'503',later,transport:tr});
 function refund(plan){
  const wants=buildReversalPayments(plan,operation,now),reverse=wants.map((w,i)=>({remotePayment:String(310+i),paymentJournal:String(410+i),amount:money(w.amount),method:w.payment_method,treasuryId:String(w.treasury_id),date:now,reference:w.transaction_id}));
  for(const x of reverse){details[x.remotePayment]=pay(x,true);journals[x.remotePayment]=[j(x,true)];}
  return {id:'402',subscription_id:'401',client_id:'901',type:'6',branch_id:'1',draft:'0',currency_code:'SAR',e_invoice_status:'Valid',date:now,summary_total:'115.00',summary_paid:plan.reversedTotal,summary_unpaid:plan.uncollected,payment:reverse.map(x=>pay(x,true))};
 }
 return {scope,row,evidence,later,details,journals,tr,state,laterState,ports,branch,client,policy,prepare,refund,run:(b=request,t='Bearer valid')=>createPaymentReversalPreview(ports)(b,t)};
}
for(const options of [{legacy:true},{amounts:['25.00','90.00'],methods:['cash','manual_payment_20']},{amounts:['30.00','20.00'],methods:['bank','cash']},{amounts:[],methods:[]},{amounts:['30.00','20.00'],methods:['cash','bank'],laterCount:1},{amounts:['25.00','30.00','60.00'],methods:['bank','bank','manual_payment_20'],laterCount:2}]){
 const f=fixture(options),plan=await f.prepare(),sum=f.evidence.reduce((a,b)=>a+Number(b.amount),0);
 eq(plan.reversedTotal,sum.toFixed(2));eq(plan.uncollected,(115-sum).toFixed(2));eq(plan.payments.length,f.evidence.length);
 const w=buildReversalPayments(plan,operation,now);eq(w.length,f.evidence.length);
 for(let i=0;i<w.length;i++){eq(w[i].amount,Number(f.evidence[i].amount));eq(w[i].payment_method,f.evidence[i].method);eq(String(w[i].treasury_id),f.evidence[i].treasuryId);eq(w[i].date,now);eq(w[i].transaction_id,'PETATOE-REV-'+operation+'-'+f.evidence[i].remotePayment);}
 const remote=f.refund(plan),proof=await verifyReversalPayments({plan,operationId:operation,issueDate:now,refund:remote,transport:f.tr});eq(proof.paymentReversalVerified,true);eq(proof.reversedTotal,sum.toFixed(2));eq(proof.payments.length,w.length);
 const x=(await f.run()).data;eq(x.status,'PREVIEW_ONLY');eq(x.reversedTotal,sum.toFixed(2));eq(x.paymentCount,w.length);eq(x.laterPaymentCount,f.later.length);eq(x.canSend,false);eq(x.writeAttempts,0);eq(x.unlockAllowed,false);
}
for(const mutate of [f=>f.row.summary_paid='114.00',f=>f.row.InvoicePayment[0].treasury_id='1',f=>f.row.InvoicePayment[0].amount='-115',f=>f.row.InvoicePayment[0].transaction_id='other',f=>f.row.InvoicePayment.push(clone(f.row.InvoicePayment[0])),f=>f.details['110'].amount='114',f=>f.journals['110'][0].id='999',f=>f.journals['110'][0].JournalTransaction[0].debit='114',f=>f.journals['110'][0].JournalTransaction[0].journal_account_id='999',f=>f.journals['110'][0].JournalTransaction[1].journal_account_id='999',f=>f.journals['110'][0].JournalTransaction[1].credit='0',f=>f.scope.finalization.collection.payments[0].reference='wrong',f=>f.scope.finalization.collection.payments[0].paymentJournal='801',f=>f.row.summary_refund='1',f=>f.row.summary_total='116']){
 const f=fixture();mutate(f);await hold(f.prepare);
}
for(const mutate of [(f,r)=>r.payment[0].amount='115.00',(f,r)=>r.payment[0].amount='-114.00',(f,r)=>r.payment[0].treasury_id='1',(f,r)=>r.payment[0].transaction_id='wrong',(f,r)=>r.payment.push(clone(r.payment[0])),(f,r)=>r.subscription_id='404',(f,r)=>r.client_id='999',(f,r)=>r.e_invoice_status='Invalid',(f,r)=>r.summary_unpaid='1.00',(f,r)=>f.journals['310'][0].JournalTransaction[0].credit='0',(f,r)=>f.journals['310'][0].JournalTransaction[0].journal_account_id='999',(f,r)=>f.details['310'].amount='-114.00',(f,r)=>f.journals['310'][0].id='210']){
 const f=fixture(),plan=await f.prepare(),remote=f.refund(plan);mutate(f,remote);await hold(()=>verifyReversalPayments({plan,operationId:operation,issueDate:now,refund:remote,transport:f.tr}));
}
for(const mutate of [f=>f.state.coverageFresh=false,f=>f.state.operation={state:'sent_unknown'},f=>f.scope.queueState='awaiting_issue',f=>f.policy.permissions=[],f=>f.ports.collectionAudit=()=>({result:{...flags,paymentContentMatch:false}}),f=>f.ports.collectionAudit=()=>({result:{...flags,reason:'JOURNAL_STRUCTURE_MATCH',linkedCandidateCount:1}}),f=>f.ports.readStatus=()=>({...f.state,scope:{...f.scope,revision:7}}),f=>f.laterState.count=1]){
 const f=fixture();mutate(f);const x=(await f.run()).data;eq(x.status,'HOLD');eq(x.writeAttempts,0);eq(x.canSend,false);eq(x.unlockAllowed,false);
}
{
 const f=fixture({amounts:['30.00','20.00'],methods:['cash','bank'],laterCount:1});f.later[0].state='sent_unknown';eq((await f.run()).data.status,'HOLD');await hold(f.prepare);
 const g=fixture({amounts:['30.00','20.00'],methods:['cash','bank'],laterCount:1});g.ports.collectionAudit=()=>({result:{...flags,reason:'LATER_COLLECTION_REMOTE_MATCH',laterCollectionRemoteVerified:true},laterProofs:[]});eq((await g.run()).data.status,'HOLD');
 eq((await g.run({...request,extra:1})).http,400);eq((await g.run(request,'bad')).http,401);
}
console.log('P0929 full receipt reversal '+n+' PASS');
