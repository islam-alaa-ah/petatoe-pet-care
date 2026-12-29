import assert from 'node:assert/strict';
import {collectionContract,buildCollectionPayload,verifyCollectionDocuments,verifyCollectionJournals} from '../supabase/functions/daftra-execution/collection-v4.mjs';
import {collectionInvoiceNotes} from '../supabase/functions/daftra-execution/p10-document-notes.mjs';
import {previewCreditAllocation} from '../supabase/patches/p10_credit_allocation_preview_draft.mjs';
const issue='00000000-0000-4000-8000-000000000027',hash='a'.repeat(64),executionDate='2026-12-18',issueDate='2026-12-20';
const lines=[{productId:'900001',stock:true,expectedType:'1',approvedUnitBasis:null,taxId:'1',quantity:'2',netUnit:'100.00',grossUnit:'115.0000'},{productId:'900002',stock:false,expectedType:'2',approvedUnitBasis:null,taxId:'1',quantity:'1',netUnit:'50.00',grossUnit:'57.5000'}];
const fmt=n=>Number(n).toFixed(2),clone=x=>JSON.parse(JSON.stringify(x));let count=0;const eq=(a,b,label)=>{assert.equal(a,b,label);count++;};const throws=f=>{let bad=false;try{f();}catch{bad=true;}eq(bad,true);};
const accounts={sales:'100',vat:'101',client:'103',treasuries:{'1':'104','2':'102'}};
function fixture(amounts,discount=0,cash=false){
 const gross=287.5-discount,net=gross/1.15,vat=gross-net,paid=amounts.reduce((a,b)=>a+b,0);
 const events=amounts.map((amount,k)=>{const id='00000000-0000-4000-8000-0000000000'+String(28+k);return {eventId:String(900001+k),paymentIntentId:id,reference:'PETATOE-PAY-'+id,date:k?issueDate:executionDate,treasuryId:cash&&!k?'1':'2',method:cash&&!k?'cash':k?'bank':'manual_payment_20',amount:fmt(amount)};});
 const plan={schemaVersion:2,environment:'production',requestId:issue,anchorVisitId:issue,issueRequestId:issue,snapshotSha256:hash,intent:{branchId:'1',clientId:'901',storeId:'2',sourceId:'1',routeName:'VAN A - AXB 2558',executionDate,issueDate,invoiceDate:issueDate,roundingContract:'EXPANDED_COLLECTION_V4',reference:'PETATOE-'+hash,net:fmt(net),vat:fmt(vat),gross:fmt(gross),netBeforeDiscount:'250.00',vatBeforeDiscount:'37.50',grossBeforeDiscount:'287.50',headerDiscount:fmt(discount),discountKind:'fixed_gross_amount',collected:fmt(paid),outstanding:fmt(gross-paid),lines},paymentEvents:events};
 const snap={reason:'STORED_PLAN_INTEGRITY_PASS',scopeKey:'visits:'+hash,fingerprint:hash,plan,operationId:issue,ledgerRevision:1,ledgerState:'sent_unknown',remoteId:'401'};
 const payments=events.map((e,k)=>({id:String(402+k),invoice_id:'401',client_id:'901',branch_id:1,treasury_id:Number(e.treasuryId),payment_method:e.method,transaction_id:e.reference,date:e.date,currency_code:'SAR',status:1,amount:e.amount}));
 const inv={id:'401',client_id:'901',branch_id:1,store_id:'2',order_source_id:1,po_number:plan.intent.reference,notes:plan.intent.reference,no:'900001',date:issueDate,issue_date:issueDate,submission_date:issueDate+' 12:00:00',currency_code:'SAR',draft:0,type:0,deleted_at:null,summary_total:fmt(gross),summary_subtotal:fmt(net+discount),summary_paid:fmt(paid),summary_unpaid:fmt(gross-paid),summary_refund:0,summary_credit_note:0,summary_discount:fmt(discount),discount:0,discount_amount:fmt(discount),adjustment_value:0,retention_value:0,e_invoice_status:'Valid',requisition_delivery_status:3,InvoiceItem:lines.map((l,k)=>{const original=Number(l.grossUnit)*Number(l.quantity),d=discount*(k===0?.8:.2),after=original-d;return {id:String(601+k),invoice_id:'401',store_id:2,product_id:l.productId,tax1:1,tax2:null,quantity:l.quantity,unit_price:l.grossUnit,subtotal:fmt(after),summary_tax1:fmt(after-after/1.15),discount:0,calculated_discount:fmt(d),unit_factor:null,unit_factor_id:null};}),InvoiceTax:[{invoice_id:'401',tax_id:1,included:1,value:15,invoice_value:fmt(vat)}],InvoicePayment:payments};
 const jline=(id,journal_id,subkey,journal_account_id,debit,credit)=>({id,journal_id,subkey,journal_account_id,debit:fmt(debit),credit:fmt(credit),currency_debit:fmt(debit),currency_credit:fmt(credit),currency_code:'SAR',currency_rate:1});
 const jhead=(id,entity_type,entity_id,date,total,journal_transaction)=>({id,entity_type,entity_id,date,branch_id:1,is_automatic:1,draft:0,currency_code:'SAR',currency_rate:1,total_debit:fmt(total),total_credit:fmt(total),currency_debit:fmt(total),currency_credit:fmt(total),journal_transaction});
 const ij=jhead('501','invoice','401',issueDate,gross,[jline('701','501','client','103',gross,0),jline('702','501','sales','100',0,net),jline('703','501','1-VAT','101',0,vat)]);
 const pjs=events.map((e,k)=>{const j=String(502+k),n=Number(e.amount);return jhead(j,'invoice_payment',payments[k].id,e.date,n,[jline(String(704+2*k),j,'treasury',accounts.treasuries[e.treasuryId],n,0),jline(String(705+2*k),j,'client','103',0,n)]);});
 return {plan,snap,inv,payments,ij,pjs};
}

for(const [label,amounts,discount,cash] of [['deferred',[],0],['partial',[100],0],['split partial',[50,80],0],['split full',[100,187.5],0],['discount full',[100,176],11.5],['discount deferred',[],11.5],['cash plus bank',[50,80],0,true]]){
 const f=fixture(amounts,discount,cash),c=collectionContract(f.plan),body=buildCollectionPayload(f.snap,issue).body;
 eq(body.Payment?.length??0,amounts.length,label+' payload');
 eq(Object.hasOwn(body,'Payment'),amounts.length>0,label+' payment omission');
 eq(body.Invoice.discount_amount??0,discount);
 const doc=verifyCollectionDocuments(f.snap,f.inv,f.payments);
 eq(doc?.payments.length,amounts.length,label+' documents');
 eq(verifyCollectionJournals(f.plan,doc,accounts,f.ij,f.pjs)?.payments.length,amounts.length,label+' journals');
 eq(c.events.length,amounts.length);
}
const contract=f=>{f.plan.intent.contractSession={contractNumber:'CTR-FIXTURE',ordinal:2,sessionCount:9};f.inv.notes=collectionInvoiceNotes(f.plan.intent);return f};
for(const discount of [0,11.5]){
 const f=contract(fixture([],discount)),body=buildCollectionPayload(f.snap,issue).body;
 eq(Object.hasOwn(body,'Payment'),false);eq(body.Invoice.notes,f.inv.notes);eq(f.plan.intent.collected,'0.00');eq(f.plan.intent.outstanding,f.plan.intent.gross);
 const doc=verifyCollectionDocuments(f.snap,f.inv,[]);eq(doc?.payments.length,0);
 eq(verifyCollectionJournals(f.plan,doc,accounts,f.ij,[])?.payments.length,0);
 for(const change of [x=>x.client_id='999',x=>x.branch_id=2,x=>x.currency_code='USD',x=>x.summary_paid='1.00',x=>x.summary_unpaid='1.00',x=>x.e_invoice_status='Invalid',x=>x.InvoicePayment=null,x=>x.notes='wrong',x=>x.summary_refund='1.00']){
  const v=clone(f.inv);change(v);eq(verifyCollectionDocuments(f.snap,v,[]),null);
 }
 const paid={...f.inv,summary_paid:'100.00',summary_unpaid:fmt(Number(f.plan.intent.gross)-100),InvoicePayment:[{id:'402',invoice_id:'401',client_id:'901',branch_id:1,currency_code:'SAR',payment_method:'client_credit',treasury_id:null,status:1,amount:'100.00'}]};
 // Existing issuance verifier must HOLD auto-credit until a separate, durable allocation proof is implemented.
 eq(verifyCollectionDocuments(f.snap,paid,paid.InvoicePayment),null);
}
throws(()=>collectionContract(contract(fixture([100])).plan));
throws(()=>collectionContract(contract(fixture([287.5])).plan));
const f=contract(fixture([]));
const scope={verified:true,invoiceJournalVerified:true,sessionLinkVerified:true,pendingReceipt:false,refundPending:false,clientId:'901',invoiceId:'401',branchId:'1',currency:'SAR',reference:'PETATOE-'+hash,gross:'690.00'};
const invoice={id:'401',clientId:'901',branchId:'1',currency:'SAR',reference:scope.reference,valid:true,finalized:true,refundFree:true,gross:'690.00',paid:'0.00',unpaid:'690.00',paymentEvidenceVerified:true,verifiedClientCredit:'0.00'};
const balance={source:'native_available_credit',coverageVerified:true,fresh:true,clientId:'901',currency:'SAR',branchId:'1',automaticPayment:false,otherOutstanding:'0.00',availableCredit:'0.00'};
const preview=(patch={})=>previewCreditAllocation({scope,invoice,balance,operation:'new',...patch});
for(const [credit,allocated,unpaid,remaining] of [['0.00','0.00','690.00','0.00'],['300.00','300.00','390.00','0.00'],['690.00','690.00','0.00','0.00'],['4140.00','690.00','0.00','3450.00'],['0.01','0.01','689.99','0.00']]){
 const r=preview({balance:{...balance,availableCredit:credit}});eq(r.amount,allocated);eq(r.unpaidAfter,unpaid);eq(r.availableAfter,remaining);eq(r.dispatchAllowed,false);eq(r.writeAttempts,0);
}
const partial=preview({invoice:{...invoice,paid:'200.00',unpaid:'490.00',verifiedClientCredit:'200.00'},balance:{...balance,availableCredit:'100.00'}});eq(partial.amount,'100.00');eq(partial.unpaidAfter,'390.00');
eq(preview({invoice:{...invoice,paid:'690.00',unpaid:'0.00',verifiedClientCredit:'690.00'}}).reason,'P10_ALLOCATION_ALREADY_PAID');
for(const patch of [
 {operation:'sent_unknown'},{operation:'verified'},{operation:'reserved'},
 {scope:{...scope,pendingReceipt:true}},{scope:{...scope,refundPending:true}},{scope:{...scope,invoiceJournalVerified:false}},{scope:{...scope,sessionLinkVerified:false}},
 {invoice:{...invoice,clientId:'999'}},{invoice:{...invoice,currency:'USD'}},{invoice:{...invoice,reference:'other'}},{invoice:{...invoice,unpaid:'689.999'}},{invoice:{...invoice,paid:'1.00',unpaid:'689.00'}},{invoice:{...invoice,refundFree:false}},{invoice:{...invoice,paymentEvidenceVerified:false}},
 {balance:{...balance,source:'ledger_net'}},{balance:{...balance,source:'receipt_total'}},{balance:{...balance,fresh:false}},{balance:{...balance,coverageVerified:false}},{balance:{...balance,clientId:'999'}},{balance:{...balance,automaticPayment:true}},{balance:{...balance,otherOutstanding:'100.00'}},{balance:{...balance,availableCredit:'230.138'}},{balance:{...balance,availableCredit:'-1.00'}}
]){const r=preview(patch);eq(r.state,'hold');eq(r.dispatchAllowed,false);eq(r.amount,null)}
console.log('P10 deferred regression and allocation preview '+count+' PASS');
