import assert from 'node:assert/strict';
import {buildCollectionPayload,auditCollectionScope} from '../supabase/functions/daftra-execution/collection-v4.mjs';
import {makeOperationEvidence} from '../supabase/functions/daftra-execution/general-execution.mjs';
import {collectionInvoiceNotes} from '../supabase/functions/daftra-execution/p10-document-notes.mjs';
import {reviewExpandedCandidate} from '../supabase/functions/daftra-execution/expanded-candidate.mjs';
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
const resource=r=>({state:'read_complete',rows:[{branch_id:1,...r}]}),linkedRows=[[1,'901','2',null,null,null,null,null,null]];
const forbidden=()=>{throw Error('inventory must not be queried');};
function ports(f,readback=false){return {now:()=>Date.parse(issueDate+'T10:00:00Z'),usernameDigest:()=>hash,catalog:()=>({taxes:resource({id:1,value:15,included:1,is_active:1}),stores:resource({id:2,active:1,name:f.plan.intent.routeName}),sources:resource({id:1,status:1,name:f.plan.intent.routeName}),treasuries:{state:'read_complete',rows:[{branch_id:1,id:1,active:1},{branch_id:1,id:2,active:1}]},gateways:{state:'read_complete',rows:[{branch_id:1,id:1,active:1,treasury_id:1,payment_gateway:'cash'},{branch_id:1,id:3,active:1,treasury_id:2,payment_gateway:'bank'},{branch_id:1,id:20,active:1,treasury_id:2,payment_gateway:'manual_payment_20'}]}}),accounts:()=>[['sales','0',0,69,'100'],['income_tax','1',0,72,'101'],['client','901',1,31,'103'],...[...new Set(f.plan.paymentEvents.map(e=>e.treasuryId))].sort().map(t=>['treasury',t,1,t==='1'?35:36,accounts.treasuries[t]])].map(([entity_type,entity_id,type,journal_cat_id,id])=>({reason:'ACCOUNT_NATIVE_MATCH',rows:[{id,entity_type,entity_id,type,journal_cat_id,branch_id:1,is_hidden:0}]})),coverage:()=>({adminVerified:true,branchId:1,staffId:3,roleId:4,usernameSha256:hash,observedAt:issueDate+'T09:59:00Z',expiresAt:issueDate+'T10:10:00Z',permissions:[24,2109,2118,4,25,131],refunds:linkedRows,credits:linkedRows}),branch:()=>({refunds:linkedRows,credits:linkedRows}),linked:()=>({refunds:linkedRows,credits:linkedRows}),canonical:x=>x,customer:()=>({id:'901',branch_id:1}),references:()=>readback?{invoices:[{id:'401'}],payments:f.payments}:{invoices:[],payments:[]},documents:()=>readback?{invoices:[f.inv],payments:f.payments}:{invoices:[],payments:[]},productUnit:async id=>{const l=lines.find(x=>x.productId===id);return {id,branch_id:1,type:l.expectedType,status:0,deactivate:0,track_stock:l.stock?1:0,tax1:1,tax2:null,tracking_type:'quantity_only',unit_template_id:null,default_retail_factor_id:null,default_buy_factor_id:null};},reviewCandidate:reviewExpandedCandidate,stockBalances:forbidden,stockPolicy:forbidden,stockScans:forbidden,journals:(k,id)=>k==='invoice'?[f.ij]:f.pjs.filter(x=>String(x.entity_id)===String(id))};}

function creditFixture(credit,embedded=true,ordinary=false){
 const f=fixture([]),i=f.plan.intent;
 i.contractSession={contractNumber:'CTR-FIXTURE',ordinal:2,sessionCount:9};f.inv.notes=collectionInvoiceNotes(i);
 f.inv.summary_paid=fmt(credit);f.inv.summary_unpaid=fmt(Number(i.gross)-credit);
 const rows=credit?[{id:'999',invoice_id:'401',client_id:null,branch_id:1,currency_code:'SAR',status:1,payment_method:'client_credit',treasury_id:1,amount:fmt(credit),date:issueDate+' 00:00:00',transaction_id:null}]:[];
 f.inv.InvoicePayment=embedded?clone(rows):[];f.payments=ordinary?clone(rows):[];
 const port={...ports(f,true),references:()=>({invoices:[{id:'401'}],payments:[]}),creditPayments:async()=>clone(rows),paymentDetail:async id=>clone(rows.find(x=>x.id===String(id))),journals:(k,id)=>k==='invoice'?[f.ij]:[]};
 return {f,rows,port};
}
for(const [amount,embedded,ordinary] of [[0,true,false],[0.01,true,false],[100,false,false],[287.5,true,true],[287.5,false,false]]){
 const {f,port}=creditFixture(amount,embedded,ordinary);
 eq(Object.hasOwn(buildCollectionPayload(f.snap,issue).body,'Payment'),false);
 const r=await makeOperationEvidence(f.snap,port,{remoteId:'401'});
 eq(r.reason,'REMOTE_PROOF_MATCH','contract credit '+amount);eq(r.proof.payments.length,0);eq(r.proof.collected,'0.00');eq(r.proof.outstanding,'287.50');
 if(amount){eq(r.proof.contractCreditObservation?.paid,fmt(amount));eq(r.proof.contractCreditObservation?.unpaid,fmt(287.5-amount));eq(r.proof.contractCreditObservation?.sourceAttributionVerified,false);eq(r.proof.contractCreditObservation?.cashReceiptCreated,false);}
}
for(const mutation of [
 x=>x.rows[0].payment_method='cash',x=>x.rows[0].client_id='9999',x=>x.rows[0].invoice_id='402',x=>x.rows[0].currency_code='USD',x=>x.rows[0].branch_id=2,x=>x.rows[0].status=2,x=>x.rows[0].treasury_id=2,x=>x.rows[0].amount='100.001',x=>x.rows[0].amount='99.00',x=>x.rows.push(x.rows[0]),x=>x.f.inv.summary_unpaid='180.00',x=>x.f.inv.summary_credit_note='1',x=>x.f.inv.notes='wrong',x=>x.f.inv.InvoiceItem[0].unit_price='114',x=>x.f.inv.InvoicePayment=[{...x.rows[0],payment_method:'cash'}],x=>x.f.payments=[{...x.rows[0],payment_method:'bank'}],x=>x.port.paymentDetail=async()=>({...x.rows[0],amount:'99.00'}),x=>x.port.journals=(k)=>k==='invoice'?[x.f.ij]:[{id:1}],x=>x.port.creditPayments=async()=>{throw Error('network')},x=>x.port.creditPayments=async()=>[]
]){
 const x=creditFixture(100);mutation(x);
 const r=await makeOperationEvidence(x.f.snap,x.port,{remoteId:'401'});eq(Boolean(r.proof),false);
}
{const x=creditFixture(100);delete x.f.plan.intent.contractSession;x.f.inv.notes=x.f.plan.intent.reference;eq(Boolean((await makeOperationEvidence(x.f.snap,x.port,{remoteId:'401'})).proof),false);}
for(const [label,amounts,discount,cash] of [['deferred',[],0],['partial',[100],0],['split partial',[50,80],0],['split full',[100,187.5],0],['discount full',[100,176],11.5],['discount deferred',[],11.5],['cash plus bank',[50,80],0,true]]){
 const f=fixture(amounts,discount,cash);const result=await makeOperationEvidence(f.snap,ports(f,true),{remoteId:'401'});
 eq(result.reason,'REMOTE_PROOF_MATCH',label);eq(result.proof.payments.length,amounts.length);eq(Object.hasOwn(result.proof,'contractCreditObservation'),false);
}

function auditFixture(x){
 const f=x.f,p=x.port;
 const scope={reason:'AUDIT_SCOPE_READY',snapshot:{...f.snap,ledgerState:'complete'},finalization:{remoteInvoice:'401',remotePayment:null,paymentJournal:null,invoiceJournal:501,collection:{gross:f.plan.intent.gross,collected:'0.00',outstanding:f.plan.intent.gross,paymentCount:0,payments:[]}}};
 const transport={readDocuments:p.documents,readReferenceDocuments:p.references,readAccountsByEntity:(k,id)=>p.accounts().find(g=>g.rows[0].entity_type===k&&String(g.rows[0].entity_id)===String(id)),readLinkedDocuments:()=>({refunds:[],credits:[]}),readJournalHeaders:p.journals,readClientCreditPayments:p.creditPayments,readInvoicePaymentDetail:p.paymentDetail};
 return {scope,transport};
}
for(const [amount,embedded,ordinary] of [[0,true,false],[100,false,false],[287.5,true,true]]){
 const x=creditFixture(amount,embedded,ordinary),{scope,transport}=auditFixture(x),r=await auditCollectionScope(scope,transport);
 eq(r.result.reason,'JOURNAL_STRUCTURE_MATCH','audit '+amount);
 eq(r.result.writeAttempts,0);eq(r.result.dispatchAllowed,false);
 if(amount){eq(r.result.contractCreditObservation?.paid,fmt(amount));eq(r.result.contractCreditObservation?.unpaid,fmt(287.5-amount));eq(r.result.contractCreditObservation?.sourceAttributionVerified,false);}
}
for(const mutate of [
 x=>x.rows[0].payment_method='cash',x=>x.port.creditPayments=async()=>[],x=>x.port.journals=(k)=>k==='invoice'?[x.f.ij]:[{id:1}],x=>x.f.inv.summary_unpaid='12.00'
]){
 const x=creditFixture(100);mutate(x);const {scope,transport}=auditFixture(x);eq((await auditCollectionScope(scope,transport)).result.invoiceContentMatch,undefined);
}
console.log('P10 native credit invoice readback '+count+' PASS');
