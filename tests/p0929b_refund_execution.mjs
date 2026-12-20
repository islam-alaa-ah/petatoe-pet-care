import assert from 'node:assert/strict';
import {createRefundExecutionHandler,prepareRefundPlan,buildRefundBody,verifyRefund} from '../supabase/functions/daftra-execution/refund-execution.mjs';
import {canonicalLinkedRows} from '../supabase/functions/daftra-execution/historical-linked-coverage.mjs';
import {operationCoverage} from '../supabase/functions/daftra-execution/general-execution.mjs';
const issue='11111111-1111-4111-8111-111111111111',actor='22222222-2222-4222-8222-222222222222',claimId='33333333-3333-4333-8333-333333333333',date='2026-12-19',now='2026-12-20',reference='PETATOE-RET-'+claimId,reason='تصحيح الخدمة';
let n=0;const eq=(a,b,l)=>{assert.equal(a,b,l);n++},clone=x=>JSON.parse(JSON.stringify(x));
const audit={status:'REVIEW_REQUIRED',writeAttempts:0,dispatchAllowed:false,retryAllowed:false,invoiceContentMatch:true,paymentContentMatch:true,electronicStatusValid:true,taxDetailMatch:true,journalArithmeticMatch:true,localLinkVerified:true,referenceSearchMatch:true,accountJournalMatch:true,linkedVisibleComplete:true,linkedHistoricalCoverageMatch:false,linkedCandidateCount:0};
const req={action:'refund_send',issueId:issue,revision:6,confirmNoMoneyReturn:true,date:now,expectedGross:'115.00',expectedRetained:'115.00',reason};
const statusReq={action:'refund_status',issueId:issue,revision:6};
function fixture(paid='115.00'){
 const scope={reason:'AUDIT_SCOPE_READY',revision:6,mode:'manual',dispatchAllowed:false,snapshot:{reason:'STORED_PLAN_INTEGRITY_PASS',ledgerState:'complete',remoteId:'401',fingerprint:'a'.repeat(64),plan:{schemaVersion:2,issueRequestId:issue,intent:{branchId:'1',clientId:'901',executionDate:date,invoiceDate:date,storeId:'3',sourceId:'2',gross:'115.00',net:'100.00',vat:'15.00',lines:[{productId:'247',quantity:'1',stock:false,grossUnit:'115.00',taxId:'1'}]},paymentEvents:paid==='0.00'?[]:[{amount:paid,reference:'P',method:'bank',treasuryId:'2',date}]}},finalization:{remoteInvoice:'401',invoiceJournal:'801'}};
 const state={scope,active:true,coverageFresh:true,operation:null},row={id:'401',client_id:'901',branch_id:'1',type:'0',draft:'0',currency_code:'SAR',e_invoice_status:'Valid',date:'19/12/2026',original_date:date,store_id:'3',order_source_id:'2',is_offline:'1',summary_total:'115.00',summary_paid:paid,summary_unpaid:(115-Number(paid)).toFixed(2),summary_refund:'0.00',summary_discount:0,InvoiceItem:[{product_id:'247',quantity:'1',unit_price:'115',tax1:'1',tax2:null,store_id:'3',summary_tax1:'15',unit_factor:null,unit_factor_id:null,discount:null}],InvoicePayment:paid==='0.00'?[]:[{id:'500',invoice_id:'401',status:'1',currency_code:'SAR',branch_id:'1',amount:paid,treasury_id:'2',payment_method:'bank',date:'2026-12-19 00:00:00',transaction_id:'P'}]};
 const refund={...clone(row),id:'402',type:'6',subscription_id:'401',staff_id:'-3',source_type:null,source_id:null,date:now,original_date:now,po_number:reference,notes:reference+' | '+reason,summary_refund:0,summary_paid:0,summary_unpaid:115,InvoicePayment:[]};
 const j=(reverse=false)=>{const id=reverse?'802':'801',ent=reverse?'402':'401';return {id,entity_type:reverse?'refund_receipt':'invoice',entity_id:ent,date:reverse?now:date,branch_id:'1',currency_code:'SAR',currency_rate:'1',draft:'0',is_automatic:'1',total_debit:115,total_credit:115,currency_debit:115,currency_credit:115,JournalTransaction:[['client','11',115,0],['sales','12',0,100],['1-VAT','13',0,15]].map(([subkey,account,debit,credit],i)=>{if(reverse)[debit,credit]=[credit,debit];return {id:String(100+i),journal_id:id,journal_account_id:account,subkey,debit,credit,currency_debit:debit,currency_credit:credit,currency_code:'SAR',currency_rate:'1'};})};};
 const journals={invoice:[j()],refund_receipt:[j(true)]};
 const positive=(id,type)=>({id,client_id:'999',staff_id:'2',branch_id:'1',type,draft:'0',source_type:null,source_id:null,subscription_id:'800'});
 const branch={refunds:[positive('900','6')],credits:[positive('901','5')]},client={refunds:[],credits:[]};
 const t=Date.now(),policy={adminVerified:true,branchId:1,staffId:3,roleId:4,permissions:[24,2109,2118,4,25,131],usernameSha256:'b'.repeat(64),observedAt:new Date(t-1000).toISOString(),expiresAt:new Date(t+600000).toISOString(),refunds:canonicalLinkedRows(branch.refunds,6),credits:canonicalLinkedRows(branch.credits,5)};
 let claims=0,sends=0,finalizes=0;let fault='';
 const ports={authenticate:()=>actor,now:()=>now,coverage:()=>policy,usernameDigest:()=>policy.usernameSha256,auditOriginal:()=>clone(audit),port:(_a,_i,_r,action,payload)=>{
  if(action==='status')return clone(state);
  if(action==='claim'){if(state.operation)throw Error('duplicate');claims++;state.operation={id:claimId,state:'sent_unknown',reference,date:payload.date,gross:payload.gross,retained:payload.retained,reason:payload.reason,plan:clone(payload.plan),remoteRefund:null,refundJournal:null};return {...clone(state.operation),claimed:true};}
  if(action==='finalize'){finalizes++;state.operation={...state.operation,state:'verified',remoteRefund:payload.remoteRefund,refundJournal:payload.refundJournal};return {verified:true};}throw Error('bad action');
 },transportFor:()=>({readWarehouseInvoice:()=>clone(row),readBranchLinkedDocuments:()=>clone(branch),readLinkedDocuments:()=>clone(client),readJournalHeaders:k=>clone(journals[k]),readProductUnitIdentity:id=>({id:String(id),branch_id:'1',type:'2',track_stock:null,unit_template_id:null,tax1:'1',tax2:null}),readRefundReceiptDetail:()=>clone(refund),sendRefundOnce:(_claim,_op,body)=>{sends++;eq(body.Invoice.subscription_id,401);eq(body.Invoice.po_number,reference);eq(Object.hasOwn(body,'Payment'),false);eq(body.Invoice.date,now);branch.refunds.push(refund);client.refunds.push(refund);row.summary_refund=115;if(fault==='timeout')throw Error('lost');return '402';}})};
 return {state,row,refund,journals,branch,client,policy,ports,fail:f=>fault=f,run:(b=req,t='Bearer valid')=>createRefundExecutionHandler({...ports,allowRetainedCredit:true})(b,t),counts:()=>[claims,sends,finalizes].join(',')};
}
for(const paid of ['115.00','50.00','0.00']){
 const f=fixture(paid),preview=(await f.run({...statusReq,action:'refund_prepare'})).data;
 eq(preview.status,'PREVIEW_ONLY');eq(preview.retained,paid);eq(preview.gross,'115.00');eq(preview.canSend,true);eq(f.counts(),'0,0,0');
 const x=(await f.run({...req,expectedRetained:paid})).data;eq(x.status,'COMPLETE');eq(x.verified,true);eq(x.retained,paid);eq(x.remoteRefund,'402');eq(x.writeAttempts,1);eq(x.unlockAllowed,false);eq(f.counts(),'1,1,1');
 const replay=(await f.run({...req,expectedRetained:paid})).data;eq(replay.status,'COMPLETE');eq(replay.writeAttempts,0);eq(f.counts(),'1,1,1');
}
for(const fault of ['timeout','journal','unexpected-payment','wrong-price','wrong-ref','original-collection-change','duplicate-remote','electronic']){
 const f=fixture();
 if(fault==='timeout')f.fail('timeout');
 if(fault==='journal')f.journals.refund_receipt[0].JournalTransaction[0].journal_account_id='99';
 if(fault==='unexpected-payment')f.refund.InvoicePayment=[{id:'501',amount:-115}];
 if(fault==='wrong-price')f.refund.InvoiceItem[0].unit_price='114';
 if(fault==='wrong-ref')f.refund.po_number='other';
 if(fault==='electronic')f.refund.e_invoice_status='Invalid';
 if(fault==='original-collection-change'||fault==='duplicate-remote'){const t=f.ports.transportFor;f.ports.transportFor=()=>{const tr=t(),send=tr.sendRefundOnce;return {...tr,sendRefundOnce:(...a)=>{const id=send(...a);if(fault==='original-collection-change')f.row.InvoicePayment[0].amount='100';else{const r={...f.refund,id:'403'};f.branch.refunds.push(r);f.client.refunds.push(r);}return id;}};};}
 const x=(await f.run()).data;eq(x.status,'HOLD',fault);eq(x.pending,true);eq(x.writeAttempts,1);eq(f.counts(),'1,1,0');
 const r=(await f.run()).data;eq(r.writeAttempts,0);eq(f.counts(),'1,1,0');
 if(fault==='timeout'){const y=(await f.run({...statusReq,action:'refund_recover'})).data;eq(y.status,'COMPLETE');eq(y.writeAttempts,0);eq(f.counts(),'1,1,1');}
}
for(const mut of [f=>f.state.active=false,f=>f.state.coverageFresh=false,f=>f.policy.permissions=[],f=>f.row.date='18/12/2026',f=>f.row.summary_refund=1,f=>f.state.scope.snapshot.plan.intent.lines[0].stock=true,f=>f.row.InvoiceItem[0].discount='1',f=>f.row.InvoiceItem[0].unit_factor='2',f=>f.row.InvoiceItem[0].unit_price='115.12345',f=>f.row.InvoicePayment=[],f=>f.journals.invoice[0].id='999',f=>f.policy.refunds=[]]){
 const f=fixture();mut(f);const x=(await f.run()).data;eq(x.status,'HOLD');eq(x.writeAttempts,0);eq(f.counts(),'0,0,0');
}
{
 const f=fixture();eq((await f.run({...req,confirmNoMoneyReturn:false})).http,400);eq((await f.run({...req,expectedGross:'114.00'})).data.reason,'REFUND_PREVIEW_CHANGED');eq((await f.run(req,'bad')).http,401);eq(f.counts(),'0,0,0');
 const api={...f.refund,staff_id:'-3'};eq(canonicalLinkedRows([api],6)[0][2],'-3');
 const bad={...api,staff_id:'-99'};let rejected=false;try{canonicalLinkedRows([bad],6)}catch{rejected=true}eq(rejected,true);
 f.branch.refunds=[api];f.client.refunds=[api];f.policy.refunds=canonicalLinkedRows(f.branch.refunds,6);
 eq(await operationCoverage({policy:f.policy,branch:f.branch,client:f.client,clientId:'901',usernameDigest:()=>f.policy.usernameSha256,canonical:canonicalLinkedRows}),null);
}
{
 const f=fixture();
 const handler=createRefundExecutionHandler(f.ports);
 const p=(await handler({...statusReq,action:'refund_prepare'},'Bearer valid')).data;
 eq(p.reason,'REFUND_FULL_PAYMENT_REVERSAL_REQUIRED');eq(p.writeAttempts,0);eq(p.canPrepare,false);
 const x=(await handler(req,'Bearer valid')).data;
 eq(x.reason,'REFUND_FULL_PAYMENT_REVERSAL_REQUIRED');eq(x.writeAttempts,0);eq(x.unlockAllowed,false);eq(f.counts(),'0,0,0');
 eq((await handler(statusReq,'Bearer valid')).data.canPrepare,false);
 eq((await handler({...statusReq,action:'refund_recover'},'Bearer valid')).data.reason,'REFUND_NO_OPERATION');
 eq(f.counts(),'0,0,0');
 // Existing uncertain legacy operations remain recoverable without another POST.
 f.fail('timeout');await f.run();const rec=(await handler({...statusReq,action:'refund_recover'},'Bearer valid')).data;
 eq(rec.status,'COMPLETE');eq(rec.writeAttempts,0);eq(f.counts(),'1,1,1');
}
console.log('P0929B full return and owner policy fence '+n+' PASS');
