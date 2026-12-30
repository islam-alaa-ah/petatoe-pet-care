import assert from 'node:assert/strict';
import {verifyCollectionDocuments} from '../supabase/functions/daftra-execution/collection-v4.mjs';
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

// Reproduce a valid four-line discount allocation with 15–16 decimal places.
const f=fixture([287.42],.08);
const gross=307,net=gross/1.15,vat=gross-net,amounts=[['30.43','34.9945','0.0091167122573922','34.985383287743','4.5633108636186'],['30.52','35.0980','0.009143675915071','35.088856324085','4.5768073466198'],['175.65','201.9975','0.052624071903087','201.9448759281','26.340635990621'],['30.43','34.9900','0.0091155399244497','34.980884460076','4.5627240600099']];
const i=f.plan.intent;
Object.assign(i,{gross:'307.00',net:'266.96',vat:'40.04',netBeforeDiscount:'267.03',vatBeforeDiscount:'40.05',grossBeforeDiscount:'307.08',collected:'307.00',outstanding:'0.00',lines:amounts.map(([netUnit,grossUnit],k)=>({productId:String(900001+k),stock:false,expectedType:'2',approvedUnitBasis:null,taxId:'1',quantity:'1',netUnit,grossUnit}))});
f.plan.paymentEvents[0].amount='307.00';f.payments[0].amount='307';
Object.assign(f.inv,{summary_total:'307',summary_paid:'307',summary_unpaid:'0',summary_subtotal:'267.03652173913',summary_discount:'0.08',discount_amount:'0.08',InvoiceItem:amounts.map((x,k)=>({id:String(601+k),invoice_id:'401',store_id:2,product_id:i.lines[k].productId,tax1:1,tax2:null,quantity:'1',unit_price:x[1],calculated_discount:x[2],subtotal:x[3],summary_tax1:x[4],discount:null,unit_factor:null,unit_factor_id:null})),InvoiceTax:[{invoice_id:'401',tax_id:1,included:1,value:15,invoice_value:'40.0435'}]});
eq(verifyCollectionDocuments(f.snap,f.inv,f.payments)?.payments[0]?.remotePayment,402,'fractional allocation');

// Only the derived header aggregate may differ by at most 0.00001 SAR.
// The entered discount, invoice total, line allocations and tax remain exact.
for(const v of ['0.08001','0.07999']){
 const x=clone(f.inv);x.summary_discount=v;
 eq(verifyCollectionDocuments(f.snap,x,f.payments)?.payments[0]?.remotePayment,402,'derived summary precision');
}
for(const v of ['0.08002','0.07998','0.09','0.08001000000001','8e-2']){
 const x=clone(f.inv);x.summary_discount=v;eq(verifyCollectionDocuments(f.snap,x,f.payments),null,'excess or malformed derived discount');
}
const exactDiscount=clone(f.inv);exactDiscount.summary_discount='0.08001';exactDiscount.discount_amount='0.08001';
eq(verifyCollectionDocuments(f.snap,exactDiscount,f.payments),null,'entered discount stays exact');
const badAllocation=clone(f.inv);badAllocation.summary_discount='0.08001';badAllocation.InvoiceItem[0].calculated_discount='0.0191167122573922';
eq(verifyCollectionDocuments(f.snap,badAllocation,f.payments),null,'line allocation remains required');
const zeroDiscount=fixture([287.5],0);zeroDiscount.inv.summary_discount='0.00001';
eq(verifyCollectionDocuments(zeroDiscount.snap,zeroDiscount.inv,zeroDiscount.payments),null,'zero discount stays exact');

for(const change of [x=>x.InvoiceItem[0].calculated_discount='0.0191167122573922',x=>x.InvoiceItem[0].calculated_discount='-0.0091167122573922',x=>x.InvoiceItem[0].calculated_discount='0.0091167122573922000000001',x=>x.InvoiceItem[0].calculated_discount='9e-3',x=>x.InvoiceItem[0].calculated_discount='0.0091167122573922oops',x=>x.InvoiceItem[0].unit_price='34.9945000000000001',x=>x.InvoiceItem[0].summary_tax1='4.57',x=>x.summary_total='307.01',x=>x.summary_discount='0.07',x=>x.InvoicePayment[0].amount='306.99',x=>x.InvoiceTax[0].invoice_value='40.05',x=>x.po_number='OTHER',x=>x.e_invoice_status='Invalid',x=>x.InvoiceItem[0].product_id='999',x=>x.InvoiceItem[0].quantity='2']){const v=clone(f.inv);change(v);eq(verifyCollectionDocuments(f.snap,v,f.payments),null);}
eq(verifyCollectionDocuments(f.snap,f.inv,[...f.payments,f.payments[0]]),null);

console.log('P0933D_ALLOCATED_DISCOUNT_READBACK_PASS '+count);
