import assert from 'node:assert/strict';
import {createPaidServiceTransport} from '../supabase/functions/daftra-execution/production-transport.mjs';
import {createLaterCollectionHandler} from '../supabase/functions/daftra-execution/later-collection.mjs';
import {buildDynamicPayload} from '../supabase/functions/daftra-execution/dynamic-dispatch.mjs';
import {collectionContract,verifyCollectionDocuments,verifyCollectionJournals,auditCollectionScope,collectionAccountSpecs} from '../supabase/functions/daftra-execution/collection-v4.mjs';
import {makeOperationEvidence} from '../supabase/functions/daftra-execution/general-execution.mjs';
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
function ports(f,readback=false){return {now:()=>Date.parse(issueDate+'T10:00:00Z'),usernameDigest:()=>hash,catalog:()=>({taxes:resource({id:1,value:15,included:1,is_active:1}),stores:resource({id:2,active:1,name:f.plan.intent.routeName}),sources:resource({id:1,status:1,name:f.plan.intent.routeName}),treasuries:{state:'read_complete',rows:[{branch_id:1,id:1,active:1},{branch_id:1,id:2,active:1}]},gateways:{state:'read_complete',rows:[{branch_id:1,id:1,active:1,treasury_id:1,payment_gateway:'cash'},{branch_id:1,id:3,active:1,treasury_id:2,payment_gateway:'bank'},{branch_id:1,id:20,active:1,treasury_id:2,payment_gateway:'manual_payment_20'}]}}),accounts:()=>[['sales','0',0,69,'100'],['income_tax','1',0,72,'101'],['client','901',1,31,'103'],...[...new Set(f.plan.paymentEvents.map(e=>e.treasuryId))].sort().map(t=>['treasury',t,1,36,accounts.treasuries[t]])].map(([entity_type,entity_id,type,journal_cat_id,id])=>({reason:'ACCOUNT_NATIVE_MATCH',rows:[{id,entity_type,entity_id,type,journal_cat_id,branch_id:1,is_hidden:0}]})),coverage:()=>({adminVerified:true,branchId:1,staffId:3,roleId:4,usernameSha256:hash,observedAt:issueDate+'T09:59:00Z',expiresAt:issueDate+'T10:10:00Z',permissions:[24,2109,2118,4,25,131],refunds:linkedRows,credits:linkedRows}),branch:()=>({refunds:linkedRows,credits:linkedRows}),linked:()=>({refunds:linkedRows,credits:linkedRows}),canonical:x=>x,customer:()=>({id:'901',branch_id:1}),references:()=>readback?{invoices:[{id:'401'}],payments:f.payments}:{invoices:[],payments:[]},documents:()=>readback?{invoices:[f.inv],payments:f.payments}:{invoices:[],payments:[]},productUnit:async id=>{const l=lines.find(x=>x.productId===id);return {id,branch_id:1,type:l.expectedType,status:0,deactivate:0,track_stock:l.stock?1:0,tax1:1,tax2:null,tracking_type:'quantity_only',unit_template_id:null,default_retail_factor_id:null,default_buy_factor_id:null};},reviewCandidate:reviewExpandedCandidate,stockBalances:forbidden,stockPolicy:forbidden,stockScans:forbidden,journals:(k,id)=>k==='invoice'?[f.ij]:f.pjs.filter(x=>String(x.entity_id)===String(id))};}
for(const [label,amounts,discount,cash] of [['deferred',[],0],['partial',[100],0],['split partial',[50,80],0],['split full',[100,187.5],0],['discount full',[100,176],11.5],['discount deferred',[],11.5],['cash plus bank',[50,80],0,true]]){
 const f=fixture(amounts,discount,cash),c=collectionContract(f.plan),payload=buildDynamicPayload(f.snap,issue).body;eq(payload.Payment?.length??0,amounts.length,label);eq(payload.Invoice.discount_amount??0,discount);eq(payload.Invoice.date,issueDate);eq(c.events.length,amounts.length);
 const docs=verifyCollectionDocuments(f.snap,f.inv,f.payments);eq(docs?.payments.length,amounts.length,label+' documents');eq(verifyCollectionJournals(f.plan,docs,accounts,f.ij,f.pjs)?.payments.length,amounts.length,label+' journals');
 eq((await makeOperationEvidence(f.snap,ports(f),{absence:true})).reason,'PRE_SEND_MATCH',label+' preflight');
 const done=await makeOperationEvidence(f.snap,ports(f,true),{remoteId:'401'});eq(done.reason,'REMOTE_PROOF_MATCH',label+' readback');eq(done.proof.payments.length,amounts.length);eq(done.proof.inventoryDispatchPending,true);eq(done.proof.inventoryPostingVerified,false);eq(Object.hasOwn(done.proof,'remotePayment'),false);
}
const f=fixture([50,80],11.5),docs=verifyCollectionDocuments(f.snap,f.inv,f.payments);
for(const modify of [x=>x.intent.collected='131.00',x=>x.paymentEvents[0].amount='0.00',x=>x.paymentEvents[1].eventId=x.paymentEvents[0].eventId,x=>x.paymentEvents[1].reference=x.paymentEvents[0].reference,x=>x.paymentEvents[0].date='2026-12-17',x=>x.intent.issueDate='2027-01-01',x=>x.intent.headerDiscount='12.00',x=>x.paymentEvents[0].method='cash']){const p=clone(f.plan);modify(p);throws(()=>collectionContract(p));}
for(const modify of [x=>x.summary_paid='131.00',x=>x.summary_unpaid='0',x=>x.InvoicePayment.pop(),x=>x.InvoiceItem[0].calculated_discount='9.21',x=>x.InvoiceItem[1].summary_tax1='0',x=>x.e_invoice_status='Invalid',x=>x.issue_date=executionDate]){const inv=clone(f.inv);modify(inv);eq(verifyCollectionDocuments(f.snap,inv,f.payments),null);}
eq(verifyCollectionDocuments(f.snap,f.inv,[...f.payments,f.payments[0]]),null);
eq(verifyCollectionJournals(f.plan,docs,accounts,f.ij,[f.pjs[0]]),null);
eq(verifyCollectionJournals(f.plan,docs,accounts,f.ij,[f.pjs[0],f.pjs[0]]),null);
eq(verifyCollectionJournals(f.plan,docs,accounts,{...f.ij,date:executionDate},f.pjs),null);
const pjs=clone(f.pjs);pjs[1].journal_transaction[0].journal_account_id='999';eq(verifyCollectionJournals(f.plan,docs,accounts,f.ij,pjs),null);
eq((await makeOperationEvidence(f.snap,{...ports(f),references:()=>({invoices:[{id:'401'}],payments:[]})},{absence:true})).reason,'REMOTE_DUPLICATE_OR_SAME_DAY_HOLD');
// A replacement can share the issue date with its proven, reversed predecessor.
{
 const base=ports(f),old={id:'301',summary_total:'276.00',summary_refund:'276.00'};
 const refund=['302','901','3','1','6','0',null,null,'301'];
 const observed={refunds:[...linkedRows,refund],credits:linkedRows};
 const history=[{invoiceId:'301',refundId:'302',gross:'276.00',payments:[['301','311'],['302','312']]}];
 const payments=[{invoice_id:'301',id:'311',date:issueDate},{invoice_id:'302',id:'312',date:issueDate}];
 const prove=overrides=>makeOperationEvidence(f.snap,{...base,coverage:()=>({...base.coverage(),...observed}),branch:()=>observed,linked:()=>observed,replacementHistory:()=>history,documents:()=>({invoices:[old],payments}),...overrides},{absence:true});
 eq((await prove({})).reason,'PRE_SEND_MATCH');
 for(const overrides of [
  {replacementHistory:()=>[]},
  {replacementHistory:()=>[{...history[0],refundId:'399'}]},
  {documents:()=>({invoices:[{...old,summary_refund:'275.00'}],payments})},
  {documents:()=>({invoices:[old],payments:[{...payments[0],invoice_id:'302'}]})},
  {documents:()=>({invoices:[old,{...old,id:'303'}],payments})},
  {references:()=>({invoices:[old],payments:[]})}
 ]) eq((await prove(overrides)).reason,'REMOTE_DUPLICATE_OR_SAME_DAY_HOLD');
}
// Another appointment for this customer can issue beside a known finalized invoice.
{
 const base=ports(f);
 const old={id:'301',po_number:'PETATOE-OLD',notes:'PETATOE-OLD',summary_total:'276.00',summary_refund:'0.00',
  summary_credit_note:'0.00',e_invoice_status:'Valid',date:issueDate,draft:0,type:0};
 const paid={id:'311',invoice_id:'301',transaction_id:'old-payment',payment_method:'bank',treasury_id:2,
  date:issueDate,status:1,currency_code:'SAR',amount:'200.00'};
 const known={invoices:[{id:'301',reference:'PETATOE-OLD',day:issueDate,gross:'276.00'}],
  payments:[{id:'311',invoiceId:'301',reference:'old-payment',method:'bank',treasuryId:'2',day:issueDate,amount:'200.00'}]};
 const prove=patch=>makeOperationEvidence(f.snap,{...base,knownCustomerDocuments:()=>known,
  documents:()=>({invoices:[old],payments:[paid]}),...patch},{absence:true});
 eq((await prove({})).reason,'PRE_SEND_MATCH');
 for(const patch of [
  {knownCustomerDocuments:()=>({invoices:[],payments:[]})},
  {documents:()=>({invoices:[old],payments:[{...paid,amount:'201.00'}]})},
  {documents:()=>({invoices:[{...old,po_number:'unrecognised'}],payments:[paid]})},
  {documents:()=>({invoices:[{...old,summary_refund:'1.00'}],payments:[paid]})},
  {references:()=>({invoices:[old],payments:[]})}
 ])eq((await prove(patch)).reason,'REMOTE_DUPLICATE_OR_SAME_DAY_HOLD');
}
// The reference search checks all pages, including older rows on a second page.
{
 const deferred=fixture([]),seen=[];
 const makeTransport=(repeat=false,drift=false)=>createPaidServiceTransport({apiKey:()=>'fixture-key',readJson:r=>r.json(),fetcher:async url=>{
  const params=new URL(url).searchParams,page=Number(params.get('page'));seen.push(page);
  const data=page===1?Array.from({length:100},(_,n)=>({Invoice:{id:n+1,branch_id:1,client_id:901,po_number:null,notes:null}})):[
   {Invoice:{id:repeat?100:101,branch_id:1,client_id:901,po_number:deferred.plan.intent.reference,notes:null}}
  ];
  return Response.json({result:'successful',code:200,data,pagination:{page,page_count:2,total_results:page===2&&drift?102:101,prev:page===1?null:'previous',next:page===1?'next':null}});
 }});
 const result=await makeTransport().readReferenceDocuments(deferred.plan);
 eq(result.invoices.length,1);
 eq(result.invoices[0].id,101);
 eq(seen.join(','),'1,2');
 await assert.rejects(()=>makeTransport(true).readReferenceDocuments(deferred.plan),/ROW_SCOPE_HOLD/);
 await assert.rejects(()=>makeTransport(false,true).readReferenceDocuments(deferred.plan),/PAGINATION_HOLD/);
}
for(const amounts of [[],[50,80]]){
 const f=fixture(amounts,0,true),v=ports(f,true),proof=verifyCollectionJournals(f.plan,verifyCollectionDocuments(f.snap,f.inv,f.payments),accounts,f.ij,f.pjs);
 const scope={reason:'AUDIT_SCOPE_READY',snapshot:{...f.snap,ledgerState:'complete',remoteId:'401'},finalization:{remoteInvoice:'401',remotePayment:null,paymentJournal:null,invoiceJournal:proof.invoiceJournal,collection:{gross:f.plan.intent.gross,collected:f.plan.intent.collected,outstanding:f.plan.intent.outstanding,paymentCount:amounts.length,payments:proof.payments}}};
 const transport={readDocuments:v.documents,readReferenceDocuments:v.references,readAccountsByEntity:(k,id)=>v.accounts()[collectionAccountSpecs(f.plan).findIndex(([a,b])=>a===k&&b===id)],readLinkedDocuments:()=>({refunds:[],credits:[]}),readJournalHeaders:v.journals};
 eq((await auditCollectionScope(scope,transport)).result.reason,'JOURNAL_STRUCTURE_MATCH','audit');
 eq((await auditCollectionScope({...scope,finalization:{...scope.finalization,invoiceJournal:'999'}},transport)).result.reason,'JOURNAL_BINDING_HOLD','audit mismatch');
}

 // P09.28A: invoice-unit identity is financial evidence, not a stock availability gate.
 for(const mutate of [x=>delete x.unit_factor,x=>delete x.unit_factor_id,x=>x.unit_factor=1,x=>x.unit_factor_id=0,x=>{x.unit_factor=1;x.unit_factor_id=0;}]) {
  const z=fixture([100]), inv=clone(z.inv);mutate(inv.InvoiceItem[0]);eq(verifyCollectionDocuments(z.snap,inv,z.payments),null,'unapproved/missing unit');
 }
 const factorCase=fixture([100]);factorCase.plan.intent.lines=clone(factorCase.plan.intent.lines);
 Object.assign(factorCase.plan.intent.lines[0],{productId:'189',approvedUnitBasis:{templateId:1,baseFactor:1,retailFactorId:0,buyFactorId:0,priceBasis:'crm_quantity_one_base_pack_gross_price_from_appointment'}});
 Object.assign(factorCase.inv.InvoiceItem[0],{product_id:'189',unit_factor:1,unit_factor_id:0});
 eq(verifyCollectionDocuments(factorCase.snap,factorCase.inv,factorCase.payments)?.payments.length,1,'approved base unit');
 for(const mutate of [x=>x.unit_factor=2,x=>x.unit_factor_id=1,x=>x.unit_factor=null,x=>x.unit_factor_id=null]) {
  const inv=clone(factorCase.inv);mutate(inv.InvoiceItem[0]);eq(verifyCollectionDocuments(factorCase.snap,inv,factorCase.payments),null,'wrong approved base unit');
 }
 const mismatch=fixture([100]);mismatch.inv.InvoiceItem[0].unit_factor=2;
 eq((await makeOperationEvidence(mismatch.snap,ports(mismatch,true),{remoteId:'401'})).reason,'DOCUMENT_READBACK_HOLD','financial readback rejects incorrect unit');


 // P09.28C: later payment evidence must not mutate the original frozen plan.
 function laterFixture(deferred=false){
  const a=fixture(deferred?[]:[50]),b=fixture(deferred?[80]:[50,80]);
  if(deferred){b.payments[0].date=issueDate;b.pjs[0].date=issueDate;b.inv.InvoicePayment=b.payments;}
  const proof=verifyCollectionJournals(a.plan,verifyCollectionDocuments(a.snap,a.inv,a.payments),accounts,a.ij,a.pjs);
  const scope={reason:'AUDIT_SCOPE_READY',snapshot:{...a.snap,ledgerState:'complete',remoteId:'401'},finalization:{remoteInvoice:'401',remotePayment:null,paymentJournal:null,invoiceJournal:proof.invoiceJournal,collection:{gross:a.plan.intent.gross,collected:a.plan.intent.collected,outstanding:a.plan.intent.outstanding,paymentCount:a.payments.length,payments:proof.payments}}};
  const groups=ports(b,true).accounts();const lookup=(k,id)=>groups[collectionAccountSpecs(b.plan).findIndex(([a,b])=>a===k&&b===id)];
  const transport={readDocuments:()=>({invoices:[b.inv],payments:b.payments}),readReferenceDocuments:()=>({invoices:[{id:'401'}],payments:a.payments}),readAccountsByEntity:lookup,readLinkedDocuments:()=>({refunds:[],credits:[]}),readJournalHeaders:(k,id)=>k==='invoice'?[b.ij]:b.pjs.filter(x=>String(x.entity_id)===String(id)),readInvoicePaymentDetail:id=>clone(b.payments.find(x=>String(x.id)===String(id)))};
  return {a,b,scope,transport};
 }
 for(const deferred of [false,true]){const z=laterFixture(deferred),before=JSON.stringify(z.scope),r=(await auditCollectionScope(z.scope,z.transport)).result;eq(r.reason,'LATER_COLLECTION_REMOTE_MATCH');eq(r.laterPaymentCount,1);eq(r.laterCollected,'80.00');eq(r.remoteOutstanding,deferred?'207.50':'157.50');eq(r.localReceiptBindingVerified,false);eq(r.paymentContentMatch,false);eq(r.financialPostingVerified,false);eq(JSON.stringify(z.scope),before);}
 for(const mutate of [
  z=>z.b.inv.summary_paid='129.00',
  z=>z.b.inv.summary_unpaid='0.00',
  z=>z.b.payments[1].treasury_id=1,
  z=>z.b.payments[1].status=2,
  z=>z.b.payments[1].date='2026-12-17',
  z=>z.b.payments[1].transaction_id=z.b.payments[0].transaction_id,
  z=>z.b.payments[0].amount='49.00',
  z=>z.b.inv.InvoiceItem[0].unit_factor=2,
  z=>z.b.inv.InvoicePayment=z.b.payments.slice(0,1),
  z=>z.transport.readInvoicePaymentDetail=id=>({...z.b.payments[1],amount:'81.00'}),
  z=>z.b.pjs[1].journal_transaction[0].journal_account_id='999',
  z=>z.b.pjs[1].journal_transaction[0].id=z.b.pjs[0].journal_transaction[0].id,
  z=>z.b.pjs[1].id=z.b.pjs[0].id,
  z=>z.transport.readLinkedDocuments=()=>({refunds:[{source_id:'401'}],credits:[]}),
  z=>z.transport.readLinkedDocuments=()=>({refunds:[]}),
  z=>z.transport.readJournalHeaders=()=>[],
 ]){const z=laterFixture();mutate(z);const r=(await auditCollectionScope(z.scope,z.transport)).result;eq(r.laterCollectionRemoteVerified===true,false);eq(r.dispatchAllowed,false);}


// P09.28D: independent receipt claim, one POST, reconciliation only on uncertainty.
function laterFlow({enabled=true,initialRemote=false,route=true,covered=true,failSend=false,delayed=false,invalidProof=false,conflict=false}={}){
 const z=laterFixture(),state={scope:{...z.scope,revision:6},outstanding:'237.50',count:0,receipts:[],canSend:enabled};
 const receiptId=z.b.plan.paymentEvents[1].paymentIntentId,reference='PETATOE-PAY-'+receiptId;
 const claim={claimed:true,id:receiptId,state:'sent_unknown',remoteInvoice:'401',amount:'80.00',date:issueDate,method:'bank',treasuryId:'2',reference};
 let remote=initialRemote,sends=0,claims=0,finalizes=0;
 const choose=()=>remote?z.b:z.a;
 const tr={...z.transport,readDocuments:()=>({invoices:[choose().inv],payments:choose().payments}),readJournalHeaders:(k,id)=>k==='invoice'?[choose().ij]:choose().pjs.filter(x=>String(x.entity_id)===String(id)),readPaymentReference:ref=>conflict?[{id:'999',invoice_id:'999'}]:choose().payments.filter(x=>x.transaction_id===ref),sendLaterPaymentOnce:async(c,committed,id)=>{sends++;eq(c.id,receiptId);eq(committed.state,'sent_unknown');eq(id,'401');if(!delayed)remote=true;if(failSend)throw Error('TIMEOUT');return '403';}};
 if(invalidProof)z.b.pjs[1].journal_transaction[0].journal_account_id='999';
 const port=async(actor,i,revision,action,payload)=>{
  eq(actor,issue);eq(i,issue);eq(revision,6);
  if(action==='status')return clone(state);
  if(action==='claim'){claims++;if(state.receipts.length)throw Error('CONCURRENT');eq(payload.expectedOutstanding,'237.50');eq(payload.expectedCount,0);eq(payload.receiptReference,'receipt-001');state.receipts=[{id:receiptId,state:'sent_unknown',amount:claim.amount,date:claim.date,method:claim.method,treasuryId:claim.treasuryId,reference,remotePayment:null,paymentJournal:null}];state.count=1;return clone(claim);}
  if(action==='finalize'){finalizes++;eq(payload.reference,reference);eq(payload.remotePayment,'403');eq(payload.paymentJournal,'503');eq(payload.remoteInvoice,'401');state.receipts[0]={...state.receipts[0],state:'complete',remotePayment:'403',paymentJournal:'503'};state.outstanding='157.50';return {complete:true,outstanding:state.outstanding};}
  throw Error('unexpected port');
 };
 const handler=createLaterCollectionHandler({authenticate:()=>issue,port,transportFor:()=>tr,coverage:()=>covered,routeActive:()=>route,now:()=>issueDate});
 const req={action:'later_collect',issueId:issue,revision:6,amount:'80.00',date:issueDate,method:'bank',receiptReference:'receipt-001'};
 return {run:(body=req)=>handler(body,'Bearer token'),recover:()=>handler({action:'later_recover',issueId:issue,revision:6},'Bearer token'),status:()=>handler({action:'later_status',issueId:issue,revision:6},'Bearer token'),req,counts:()=>[claims,sends,finalizes].join(','),setRemote:()=>{remote=true;},state};
}
{
 const z=laterFlow();eq((await z.status()).data.canSend,true);const a=(await z.run()).data;eq(a.status,'COMPLETE');eq(a.outstanding,'157.50');eq(a.writeAttempts,1);eq(z.counts(),'1,1,1');eq((await z.recover()).data.reason,'LATER_NO_PENDING');eq(z.counts(),'1,1,1');
}
for(const opts of [{enabled:false},{initialRemote:true},{route:false},{covered:false}]){
 const z=laterFlow(opts);eq((await z.run()).data.status,'HOLD');eq(z.counts(),'0,0,0');
}
for(const mod of [x=>x.amount='300.00',x=>x.amount='0.00',x=>x.date='2026-12-19',x=>x.method='online',x=>x.receiptReference='',x=>x.extra=true]){
 const z=laterFlow(),req=clone(z.req);mod(req);eq((await z.run(req)).data.status,'HOLD');eq(z.counts(),'0,0,0');
}
{
 const z=laterFlow({failSend:true});const a=(await z.run()).data;eq(a.reason,'LATER_RECONCILE_ONLY');eq(a.writeAttempts,1);eq(a.pending,true);eq(z.counts(),'1,1,0');eq((await z.run()).data.reason,'LATER_DISPATCH_HOLD');eq(z.counts(),'1,1,0');const b=(await z.recover()).data;eq(b.status,'COMPLETE');eq(b.writeAttempts,0);eq(z.counts(),'1,1,1');
}
{
 const z=laterFlow({delayed:true});eq((await z.run()).data.reason,'LATER_RECONCILE_ONLY');eq((await z.recover()).data.reason,'LATER_RECONCILE_ONLY');eq(z.counts(),'1,1,0');z.setRemote();eq((await z.recover()).data.status,'COMPLETE');eq(z.counts(),'1,1,1');
}
{
 const z=laterFlow({invalidProof:true});eq((await z.run()).data.reason,'LATER_RECONCILE_ONLY');eq((await z.recover()).data.status,'HOLD');eq(z.counts(),'1,1,0');
}
{
 const z=laterFlow({conflict:true});eq((await z.run()).data.reason,'LATER_RECONCILE_ONLY');eq(z.counts(),'1,0,0');
}

// Contract invoice descriptions keep the canonical reference and zero receipts.
{
 const z=fixture([]),meta={contractNumber:'CTR-2026-EXAMPLE',ordinal:2,sessionCount:6};
 const oldPayload=buildDynamicPayload(z.snap,issue).body;
 z.plan.intent.contractSession=meta;
 const body=buildDynamicPayload(z.snap,issue).body;
 eq(body.Invoice.notes,z.plan.intent.reference+' | جلسة 2 من 6 — من العقد رقم CTR-2026-EXAMPLE');
 eq(body.Invoice.po_number,oldPayload.Invoice.po_number);
 eq(JSON.stringify(body.InvoiceItem),JSON.stringify(oldPayload.InvoiceItem));
 eq(Object.hasOwn(body,'Payment'),false);
 eq(JSON.stringify({...body.Invoice,notes:oldPayload.Invoice.notes}),JSON.stringify(oldPayload.Invoice));
 eq(verifyCollectionDocuments(z.snap,z.inv,[]),null);
 z.inv.notes=body.Invoice.notes;
 eq(!!verifyCollectionDocuments(z.snap,z.inv,[]),true);
 eq((await makeOperationEvidence(z.snap,ports(z,true),{remoteId:'401'})).reason,'REMOTE_PROOF_MATCH');
 eq(verifyCollectionDocuments(z.snap,{...z.inv,notes:body.Invoice.notes.replace('EXAMPLE','OTHER')},[]),null);
 for(const invalid of [{...meta,ordinal:0},{...meta,sessionCount:1},{...meta,contractNumber:'BAD | REF'},{...meta,extra:1},null]){const q=clone(z.snap);q.plan.intent.contractSession=invalid;throws(()=>buildDynamicPayload(q,issue));}
 const paid=fixture([100]);paid.plan.intent.contractSession=meta;throws(()=>buildDynamicPayload(paid.snap,issue));
 // A prior known contract invoice must match its immutable stored description.
 const prev={...z.inv,id:'399',po_number:'PETATOE-'+'b'.repeat(64),notes:'PETATOE-'+'b'.repeat(64)+' | جلسة 1 من 6 — من العقد رقم CTR-2026-EXAMPLE'};
 const k={id:'399',reference:prev.po_number,day:issueDate,gross:'287.50',contractSession:{...meta,ordinal:1}};
 const pre=patch=>makeOperationEvidence(z.snap,{...ports(z),knownCustomerDocuments:()=>({invoices:[k],payments:[]}),documents:()=>({invoices:[prev],payments:[]}),...patch},{absence:true});
 eq((await pre({})).reason,'PRE_SEND_MATCH');
 eq((await pre({documents:()=>({invoices:[{...prev,notes:prev.po_number}],payments:[]})})).reason,'REMOTE_DUPLICATE_OR_SAME_DAY_HOLD');
 eq((await pre({documents:()=>({invoices:[{...prev,notes:prev.notes.replace('EXAMPLE','OTHER')}],payments:[]})})).reason,'REMOTE_DUPLICATE_OR_SAME_DAY_HOLD');
}
console.log('P10_CONTRACT_DOCUMENT_NOTES_JS_FIXTURE_PASS');
console.log('P0928 collection '+count+' PASS');
