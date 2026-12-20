import assert from 'node:assert/strict';
import {createRefundReviewHandler,makeFullRefundReview} from '../supabase/functions/daftra-execution/refund-review.mjs';
import {createPaidServiceTransport} from '../supabase/functions/daftra-execution/production-transport.mjs';
const issue='11111111-1111-4111-8111-111111111111',actor='22222222-2222-4222-8222-222222222222',date='2026-12-19',now='2026-12-20';
let count=0;const eq=(a,b,l)=>{assert.equal(a,b,l);count++;},clone=x=>JSON.parse(JSON.stringify(x));
const req={action:'refund_review',issueId:issue,revision:6};
const pass={status:'REVIEW_REQUIRED',writeAttempts:0,dispatchAllowed:false,retryAllowed:false,invoiceContentMatch:true,paymentContentMatch:true,electronicStatusValid:true,taxDetailMatch:true,journalArithmeticMatch:true,localLinkVerified:true,referenceSearchMatch:true,accountJournalMatch:true,linkedVisibleComplete:true,linkedHistoricalCoverageMatch:true,linkedCandidateCount:0};
function fixture({paid='115.00',stock=false,legacy=false}={}){
 const scope={reason:'AUDIT_SCOPE_READY',revision:6,mode:'manual',dispatchAllowed:false,snapshot:{reason:'STORED_PLAN_INTEGRITY_PASS',ledgerState:'complete',remoteId:'401',fingerprint:'a'.repeat(64),plan:{schemaVersion:legacy?1:2,issueRequestId:issue,intent:{branchId:'1',clientId:'901',executionDate:date,...(!legacy?{invoiceDate:date}:{}),gross:'115.00',net:'100.00',vat:'15.00',lines:[{productId:'247',quantity:'1',...(!legacy?{stock}:{} )}]},paymentEvents:paid==='0.00'?[]:[{amount:paid}]}},finalization:{remoteInvoice:'401'}};
 const row={id:'401',client_id:'901',branch_id:'1',type:'0',draft:'0',currency_code:'SAR',e_invoice_status:'Valid',date,summary_total:'115.00',summary_paid:paid,summary_unpaid:(115-Number(paid)).toFixed(2),summary_refund:'0.00',summary_credit_note:'0.00',InvoiceItem:[{product_id:'247',quantity:'1'}]};
 const branch={refunds:[],credits:[]},client={refunds:[],credits:[]};
 const refund={id:'402',client_id:'901',staff_id:'3',branch_id:'1',type:'6',draft:'0',source_type:null,source_id:null,subscription_id:'401',date:now,currency_code:'SAR',summary_total:'50.00',e_invoice_status:'Valid',InvoiceItem:[{product_id:'247',quantity:'1'}]};
 const credit={...refund,id:'403',type:'5'};
 let reads=0,audits=0,details=0;
 const opts={authenticate:()=>actor,readScope:()=>{reads++;return clone(scope);},transportFor:()=>({readWarehouseInvoice:()=>clone(row),readBranchLinkedDocuments:()=>clone(branch),readLinkedDocuments:()=>clone(client),readRefundReceiptDetail:()=>{details++;return clone(refund);}}),auditOriginal:()=>{audits++;return clone(pass);},now:()=>now};
 return {scope,row,branch,client,refund,credit,opts,run:(body=req,token='Bearer valid')=>createRefundReviewHandler(opts)(body,token),counts:()=>[reads,audits,details].join(',')};
}
for(const [paid,stock,legacy] of [['115.00',false,false],['50.00',true,false],['0.00',true,false],['115.00',false,true]]){
 const z=fixture({paid,stock,legacy});if(legacy)delete z.row.summary_credit_note;
 const x=(await z.run()).data;eq(x.status,'PREVIEW_ONLY');eq(x.reason,'REFUND_FULL_PREVIEW_READY');eq(x.gross,'115.00');eq(x.collected,paid);eq(x.maximumCashReturn,paid);eq(x.outstanding,(115-Number(paid)).toFixed(2));eq(x.proposedRefundDate,now);eq(x.invoiceDate,date);eq(x.stockReviewRequired,stock);eq(x.refundPaymentDecisionRequired,paid!=='0.00');eq(x.writeAttempts,0);eq(x.dispatchAllowed,false);eq(x.unlockAllowed,false);eq(z.counts(),'2,1,0');
}
for(const mut of [z=>z.scope.snapshot.ledgerState='sent_unknown',z=>z.scope.revision=7,z=>z.scope.snapshot.remoteId='999',z=>z.row.type='6',z=>z.row.client_id='902',z=>z.row.e_invoice_status='Invalid',z=>z.row.date='2026-12-18',z=>z.row.summary_total='115.01',z=>z.row.summary_paid='116.00',z=>z.row.summary_unpaid='1.00',z=>z.row.summary_refund='1.00',z=>z.row.summary_credit_note='1.00',z=>z.row.summary_total='115.001',z=>z.scope.snapshot.plan.intent.lines[0].stock='false',z=>z.scope.snapshot.plan.intent.lines[0].quantity='1.5']){
 const z=fixture();mut(z);const x=(await z.run()).data;eq(x.status,'HOLD');eq(x.writeAttempts,0);eq(x.unlockAllowed,false);
}
for(const flag of ['invoiceContentMatch','paymentContentMatch','localLinkVerified','electronicStatusValid','taxDetailMatch','journalArithmeticMatch','referenceSearchMatch','accountJournalMatch','linkedVisibleComplete','linkedHistoricalCoverageMatch']){
 const z=fixture();z.opts.auditOriginal=()=>({...pass,[flag]:false});eq((await z.run()).data.status,'HOLD');
}
for(const [r,c] of [[true,false],[false,true],[true,true]]){
 const z=fixture();if(r){z.branch.refunds.push(z.refund);z.client.refunds.push(z.refund);}if(c){z.branch.credits.push(z.credit);z.client.credits.push(z.credit);}
 const x=(await z.run()).data;eq(x.status,'REVIEW_REQUIRED');eq(x.refundCount,Number(r));eq(x.creditCount,Number(c));eq(x.observedRefundTotal,r?'50.00':'0.00');eq(x.refundPostingVerified,false);eq(x.originalFinancialReviewMatched,false);eq(x.dispatchAllowed,false);eq(z.counts(),'2,0,'+Number(r));
}
for(const mut of [z=>z.client.refunds=[],z=>z.refund.subscription_id='999',z=>z.refund.client_id='999',z=>z.refund.summary_total='116.00',z=>z.refund.InvoiceItem=[],z=>z.branch.refunds.push(z.refund)]){
 const z=fixture();z.branch.refunds.push(z.refund);z.client.refunds.push(z.refund);mut(z);
 // A link changed away from the invoice in both scans is not a candidate; direct audit must not claim otherwise.
 if(z.refund.subscription_id==='999'){z.refund.source_id='401';}
 eq((await z.run()).data.status,'HOLD');
}
{
 const z=fixture();let n=0;z.opts.readScope=()=>{n++;const s=clone(z.scope);if(n>1)s.snapshot.fingerprint='b'.repeat(64);return s;};eq((await z.run()).data.reason,'REFUND_SCOPE_CHANGED');
 eq((await z.run({...req,extra:true})).http,400);eq((await z.run(req,'bad')).http,401);
}
{
 const z=fixture();z.row.summary_total=114.999999999;eq(makeFullRefundReview(z.scope,z.row,pass,now).gross,'115.00');
 const calls=[],makeURL=(path,origin)=>{const pairs={};return {origin,searchParams:{set:(k,v)=>pairs[k]=v},get href(){return origin+path+'?'+Object.entries(pairs).map(([k,v])=>k+'='+v).join('&');}}};
 const tr=createPaidServiceTransport({apiKey:()=> 'key',getToken:()=>({ok:true,token:'fake'}),readJson:r=>r.bodyValue,fetcher:async(url,opts)=>{calls.push({url,opts});return {status:200,headers:{get:()=> 'application/json'},bodyValue:{result:'successful',code:200,data:{RefundReceipt:z.refund}}};},makeURL,timeoutSignal:()=>({})});
 eq((await tr.readRefundReceiptDetail('402')).id,'402');eq(calls.length,1);eq(calls[0].opts.method,'GET');eq(calls[0].opts.headers.Authorization,'Bearer fake');eq(calls[0].url,'https://petatoecare.daftra.com/api2/refund_receipts/402.json?request_branch_id=1');
}
console.log('P0929A refund review '+count+' PASS');
