import {approvedTreasuryCategory} from './treasury-account-category.mjs';
import {collectionInvoiceNotes,collectionReferenceMatches} from './p10-document-notes.mjs';
import {multiMarker,isMultiServiceV2,verifyMultiMath,verifyMultiIssueDate,verifyMultiTax,verifyMultiArithmetic,verifyMultiJournals} from './multi-service-v2.mjs';
import {isSingleServiceV2Precision,verifySingleServiceV2Tax,verifySingleServiceV2Journals} from './service-precision-v2.mjs';
import {buildFixedDiscountPayload,exactDiscountCents,verifyFixedDiscountJournals} from './fixed-discount-v3.mjs';
import {expandedCatalogMatches,verifyExpandedInputs,verifyExpandedCoverage,unitMatchesPlan} from './expanded-execution.mjs';
import {collectionMarker,collectionContract,collectionBase,collectionAccountIdentities,verifyCollectionDocuments,verifyCollectionJournals,verifyContractCreditReadback} from './collection-v4.mjs';
// Scoped production execution. No client-supplied payload, proof, mapping, or remote IDs.
function scopedCatalog(plan,resources){
 const i=plan?.intent,e=plan?.paymentEvents?.[0],l=i?.lines?.[0],eq=(a,b)=>String(a)===String(b);
 // Initial controlled production contract: one verified service and one full card receipt.
 if(i?.branchId!=="1"||i.storeId!=="3"||i.sourceId!=="2"||i.lines?.length!==1||l?.productId!=="247"||l.quantity!=="1"||l.grossUnit!=="345.00"||i.net!=="300.00"||i.vat!=="45.00"||i.gross!=="345.00"||l.taxId!=="1"||plan.paymentEvents?.length!==1||e?.treasuryId!=="2"||e.method!=="manual_payment_20")return false;
 const one=(k,id)=>{const a=resources?.[k];if(a?.state!=="read_complete")return null;const r=a.rows.filter(x=>eq(x.id,id));return r.length===1&&eq(r[0].branch_id,1)?r[0]:null;};
 const pr=one("catalog",l.productId),tax=one("taxes",1),store=one("stores",i.storeId),source=one("sources",i.sourceId),treasury=one("treasuries",e.treasuryId),gateway=one("gateways",20);
 return !!(pr&&eq(pr.type,2)&&eq(pr.status,0)&&eq(pr.deactivate,0)&&eq(pr.tax1,1)&&pr.tax2===null&&(pr.track_stock===null||eq(pr.track_stock,0))&&pr.tracking_type==="quantity_only"&&pr.unit_template_id==null&&pr.default_retail_factor_id==null&&Number(pr.unit_price)===345&&tax&&Number(tax.value)===15&&eq(tax.included,1)&&eq(tax.is_active,1)&&store&&eq(store.active,1)&&source&&eq(source.status,1)&&treasury&&eq(treasury.active,1)&&gateway&&eq(gateway.active,1)&&eq(gateway.treasury_id,e.treasuryId)&&gateway.payment_gateway===e.method);
}
function accountIdentities(plan,groups){
 const e=plan.paymentEvents[0]??{treasuryId:'2'},i=plan.intent;
 const rules=[["sales","0",0,69],["income_tax","1",0,72],["treasury",e.treasuryId,1,approvedTreasuryCategory(e.treasuryId)],["client",i.clientId,1,31]];
 const out={},id=x=>/^[1-9]\d{0,14}$/.test(String(x));
 if(!Array.isArray(groups)||groups.length!==4)return null;
 for(let k=0;k<4;k++){const [entity,entityId,type,cat]=rules[k],r=groups[k];if(r?.reason!=="ACCOUNT_NATIVE_MATCH"||!Array.isArray(r.rows)||r.rows.length!==1)return null;const x=r.rows[0];if(!id(x.id)||x.entity_type!==entity||String(x.entity_id)!==String(entityId)||String(x.type)!==String(type)||String(x.journal_cat_id)!==String(cat)||String(x.branch_id)!=="1"||String(x.is_hidden)!=="0"||(x.disabled!=null&&String(x.disabled)!=="0"))return null;out[["sales","vat","treasury","client"][k]]=String(x.id);}
 return new Set(Object.values(out)).size===4?out:null;
}
export async function operationCoverage({policy,branch,client,clientId,usernameDigest,canonical,now=()=>Date.now()}){
 try{
  const observed=Date.parse(policy?.observedAt),expires=Date.parse(policy?.expiresAt),t=now();
  if(policy?.adminVerified!==true||policy.branchId!==1||policy.staffId!==3||policy.roleId!==4||!Array.isArray(policy.permissions)||![24,2109,2118,4,25,131].every(x=>policy.permissions.includes(x))||!Number.isFinite(observed)||!Number.isFinite(expires)||observed>t+60000||t>=expires||expires-observed>900000||await usernameDigest()!==policy.usernameSha256)return null;
  const refunds=canonical(branch.refunds,6),credits=canonical(branch.credits,5),cr=canonical(client.refunds,6),cc=canonical(client.credits,5);
  if(!refunds.some(x=>/^[1-9]\d{0,14}$/.test(x[2])&&x[2]!==String(policy.staffId))||!credits.some(x=>/^[1-9]\d{0,14}$/.test(x[2])&&x[2]!==String(policy.staffId))||JSON.stringify(refunds)!==JSON.stringify(policy.refunds)||JSON.stringify(credits)!==JSON.stringify(policy.credits)||JSON.stringify(refunds.filter(x=>x[1]===String(clientId)))!==JSON.stringify(cr)||JSON.stringify(credits.filter(x=>x[1]===String(clientId)))!==JSON.stringify(cc))return null;
  return [...refunds,...credits];
 }catch{return null;}
}
export async function makeOperationEvidence(snapshot,ports,{absence=false,remoteId=null,progress=async()=>{}}={}){
 try{
  const plan=snapshot.plan,i=plan.intent,e=plan.paymentEvents[0],collection=collectionMarker(i),same=(a,b)=>/^[1-9]\d{0,14}$/.test(String(a))&&String(a)===String(b);
  const [resources,groups,policy,branch,client,references,documents,customer]=await Promise.all([ports.catalog(),ports.accounts(plan),ports.coverage(),ports.branch(),ports.linked(i),ports.references(plan),ports.documents(i,collection?plan.paymentEvents:undefined),ports.customer(i.clientId)]);
  const expanded=plan.schemaVersion===2,fixed=plan.schemaVersion===3,precise=isSingleServiceV2Precision(plan),multi=isMultiServiceV2(plan);if(multiMarker(i)&&!multi)return {reason:"MULTI_CONTRACT_HOLD"};
  let mappingPlan=plan;if(collection){collectionContract(plan);mappingPlan=collectionBase(plan);}
  if(fixed){
   buildFixedDiscountPayload(snapshot,plan.issueRequestId);
   const l=i.lines[0],before=exactDiscountCents(i.grossBeforeDiscount),net=exactDiscountCents(l.netUnit)*BigInt(l.quantity),fmt=v=>`${v/100n}.${String(v%100n).padStart(2,"0")}`;
   mappingPlan={...plan,schemaVersion:2,intent:{...i,gross:fmt(before),net:fmt(net),vat:fmt(before-net)}};
  }
  if(!(expanded||fixed?expandedCatalogMatches(collection?plan:mappingPlan,resources):scopedCatalog(plan,resources))||!customer||!same(customer.id,i.clientId)||String(customer.branch_id)!=="1")return {reason:"CURRENT_MAPPING_HOLD"};
  const accounts=collection?collectionAccountIdentities(plan,groups):accountIdentities(plan,groups);if(!accounts)return {reason:"CURRENT_ACCOUNTS_HOLD"};
  const linked=await operationCoverage({policy,branch,client,clientId:i.clientId,usernameDigest:ports.usernameDigest,canonical:ports.canonical,now:ports.now});
  if(!linked)return {reason:"FRESH_LINK_COVERAGE_HOLD"};
  // Invoice identity/unit checks stay mandatory. Stock availability and dispatch evidence
  // belong to the warehouse workflow, never to issuing or recovering a stock invoice.
  const inventoryDeferred=expanded&&i.lines.some(l=>l.stock===true),generalPaid=collection||i.roundingContract==='EXPANDED_PAID_EXACT_4DP'&&multi;
  if((expanded||fixed)&&!(await verifyExpandedInputs(mappingPlan,ports,{absence:absence&&!inventoryDeferred&&!generalPaid})))return {reason:"EXPANDED_DIRECT_MAPPING_OR_BALANCE_HOLD"};
  if(collection){
   const days=new Set([i.invoiceDate,...plan.paymentEvents.map(x=>x.date)]);
   if(absence){
    if(references.invoices.length||references.payments.length)return {reason:'REMOTE_DUPLICATE_OR_SAME_DAY_HOLD'};
    const sameDayPayments=documents.payments.filter(x=>days.has(String(x.date).slice(0,10)));
    if(documents.invoices.length||sameDayPayments.length){
     const [history,known]=await Promise.all([ports.replacementHistory?.(),ports.knownCustomerDocuments?.()]);
     const isLinkedRefund=h=>linked.some(r=>same(r[0],h.refundId)&&String(r[4])==='6'&&String(r[5])==='0'&&same(r[8],h.invoiceId));
     const verifiedPredecessor=x=>history?.some(h=>same(h.invoiceId,x.id)&&Number(h.gross)>0&&Number(x.summary_total)===Number(h.gross)&&Number(x.summary_refund)===Number(h.gross)&&isLinkedRefund(h));
     const verifiedPayment=x=>history?.some(h=>h.payments.some(([invoiceId,paymentId])=>same(invoiceId,x.invoice_id)&&same(paymentId,x.id))&&isLinkedRefund(h));
     const sameMoney=(a,b)=>Number(b)>0&&Number(a)===Number(b);
     const knownInvoice=x=>known?.invoices?.some(k=>same(k.id,x.id)&&k.reference!==i.reference&&x.po_number===k.reference&&x.notes===collectionInvoiceNotes(k)&&String(x.date).slice(0,10)===k.day&&sameMoney(x.summary_total,k.gross)&&Number(x.summary_refund)===0&&Number(x.summary_credit_note)===0&&x.e_invoice_status==='Valid'&&String(x.draft)==='0'&&String(x.type)==='0');
     const knownPayment=x=>known?.payments?.some(k=>same(k.invoiceId,x.invoice_id)&&same(k.id,x.id)&&k.reference&&x.transaction_id===k.reference&&x.payment_method===k.method&&same(k.treasuryId,x.treasury_id)&&String(x.date).slice(0,10)===k.day&&sameMoney(x.amount,k.amount)&&String(x.status)==='1'&&x.currency_code==='SAR');
     if(!documents.invoices.every(x=>verifiedPredecessor(x)||knownInvoice(x))||!sameDayPayments.every(x=>verifiedPayment(x)||knownPayment(x)))return {reason:'REMOTE_DUPLICATE_OR_SAME_DAY_HOLD'};
    }
    return {reason:'PRE_SEND_MATCH',fingerprint:snapshot.fingerprint,remoteAbsenceProven:true};
   }
   const invs=documents.invoices.filter(x=>collectionReferenceMatches(x,i.reference));
   if(invs.length!==1||references.invoices.length!==1||!same(invs[0].id,references.invoices[0].id)||remoteId!==null&&!same(remoteId,invs[0].id)||snapshot.remoteId!=null&&!same(snapshot.remoteId,invs[0].id))return {reason:'REMOTE_DOCUMENT_COUNT_HOLD'};
   const inv=invs[0],pays=documents.payments.filter(x=>same(x.invoice_id,inv.id));
   const nativeCredit=Boolean(i.contractSession)&&Number(inv.summary_paid)>0;
   if(linked.some(r=>r[7]===String(inv.id)||r[8]===String(inv.id))||(nativeCredit?references.payments.length!==0:references.payments.length!==pays.length||!pays.every(p=>references.payments.some(r=>same(r.id,p.id))))||!Array.isArray(inv.InvoiceItem)||inv.InvoiceItem.some(x=>!unitMatchesPlan(x,i.lines.find(l=>same(l.productId,x.product_id)))))return {reason:'DOCUMENT_READBACK_HOLD'};
   if(inv.e_invoice_status!=='Valid')return {reason:'ELECTRONIC_STATUS_HOLD'};
   const target={...snapshot,remoteId:String(inv.id)};
   const doc=nativeCredit?await verifyContractCreditReadback(target,inv,pays,ports):verifyCollectionDocuments(target,inv,pays);if(!doc)return {reason:'DOCUMENT_READBACK_HOLD'};
   await progress(4);const [ijs,...pjs]=await Promise.all([ports.journals('invoice',inv.id),...doc.payments.map(x=>ports.journals('invoice_payment',x.remotePayment))]);
   if(ijs.length!==1||pjs.some(x=>x.length!==1))return {reason:'JOURNAL_COUNT_HOLD'};
   await progress(5);const journals=verifyCollectionJournals(plan,doc,accounts,ijs[0],pjs.map(x=>x[0]));if(!journals)return {reason:'JOURNAL_ACCOUNT_HOLD'};
   const raw=inv.requisition_delivery_status,inventory=inventoryDeferred?{stockNotRequired:false,inventoryDispatchPending:true,inventoryPostingVerified:false,inventoryStoreId:i.storeId,remoteDeliveryStatus:['string','number'].includes(typeof raw)&&['1','2','3','4','5'].includes(String(raw))?String(raw):null}:{stockNotRequired:true,inventoryClassificationVerified:true};
   return {reason:'REMOTE_PROOF_MATCH',proof:{operationId:snapshot.operationId,fingerprint:snapshot.fingerprint,ledgerRevision:snapshot.ledgerRevision,remoteInvoice:Number(inv.id),invoiceNumber:String(inv.no),invoiceJournal:journals.invoiceJournal,payments:journals.payments,collected:i.collected,outstanding:i.outstanding,...(doc.contractCreditObservation?{contractCreditObservation:doc.contractCreditObservation}:{}),remoteReadComplete:true,contentMatch:true,paymentEvidenceVerified:true,financialPostingVerified:true,...inventory,electronicStatus:'Valid',issueDateVerified:true,issueDate:i.issueDate,invoiceDate:i.invoiceDate,linkedDocumentsVerified:true,accountMappingVerified:true,taxDetailMatch:true}};
  }
  if(absence){
   if(expanded&&!inventoryDeferred&&!generalPaid){
    const stockPolicy=await ports.stockPolicy();if(stockPolicy?.adminVerified!==true)return {reason:"STOCK_ADMIN_EVIDENCE_HOLD"};
    const scan=await ports.stockScans(i);
    const proof=await verifyExpandedCoverage(stockPolicy,scan.stores,{plan,usernameDigest:ports.usernameDigest,now:ports.now});
    if(!proof?.independentCoverageVerified)return {reason:"STOCK_ADMIN_COVERAGE_HOLD"};
   }
   // Same-day existing invoice/payment is a manual-review blocker in the initial scope.
   if(references.invoices.length||references.payments.length||documents.invoices.length||documents.payments.length)return {reason:"REMOTE_DUPLICATE_OR_SAME_DAY_HOLD"};
   return {reason:"PRE_SEND_MATCH",fingerprint:snapshot.fingerprint,remoteAbsenceProven:true};
  }
  const invs=documents.invoices.filter(x=>x.po_number===i.reference||x.notes===i.reference);
  const pays=documents.payments.filter(x=>x.transaction_id===e.reference);
  if(invs.length!==1||pays.length!==1||references.invoices.length!==1||references.payments.length!==1)return {reason:"REMOTE_DOCUMENT_COUNT_HOLD"};
  const inv=invs[0],pay=pays[0];
  if(!same(references.invoices[0].id,inv.id)||!same(references.payments[0].id,pay.id)||!same(pay.invoice_id,inv.id)||(remoteId!==null&&!same(remoteId,inv.id))||(snapshot.remoteId!=null&&!same(snapshot.remoteId,inv.id))||documents.payments.filter(x=>same(x.invoice_id,inv.id)).length!==1)return {reason:"REMOTE_DOCUMENT_ID_HOLD"};
  if(linked.some(r=>r[7]===String(inv.id)||r[8]===String(inv.id)))return {reason:"LINKED_DOCUMENT_PRESENT"};
  const zero=x=>["number","string"].includes(typeof x)&&/^0+(?:\.0+)?$/.test(String(x));
  if(!zero(inv.summary_refund)||!zero(inv.summary_credit_note)||!Array.isArray(inv.InvoiceItem)||inv.InvoiceItem.some(x=>expanded||fixed?!unitMatchesPlan(x,i.lines.find(l=>same(l.productId,x.product_id))):x.unit_factor!=null||x.unit_factor_id!=null)||!Array.isArray(inv.InvoiceTax)||inv.InvoiceTax.length!==1||Number(inv.InvoiceTax[0].value)!==15||(!fixed&&(multi?!verifyMultiTax(plan,inv,inv.InvoiceTax):precise?!verifySingleServiceV2Tax(plan,inv,inv.InvoiceTax):Number(inv.InvoiceTax[0].invoice_value)!==Number(i.vat))))return {reason:"TAX_OR_LINK_SUMMARY_HOLD"};
  await progress(4);
  const scope={reason:"DISPATCH_READBACK_CANDIDATE",dispatchAllowed:false,snapshot:{...snapshot,remoteId:String(inv.id)}};
  const env=(k,x)=>({result:"successful",code:200,data:{[k]:x}});
  const d=ports.verifyDocuments(scope,env("Invoice",inv),env("InvoicePayment",pay));
  if(!d.invoiceContentMatch||!d.paymentContentMatch||!d.taxDetailMatch)return {reason:"DOCUMENT_READBACK_HOLD"};
  if(!d.electronicStatusValid)return {reason:"ELECTRONIC_STATUS_HOLD"};
  if(multi&&!verifyMultiIssueDate(plan,inv))return {reason:"MULTI_ISSUE_DATE_HOLD"};
  await progress(5);
  const [ijs,pjs]=await Promise.all([ports.journals("invoice",inv.id),ports.journals("invoice_payment",pay.id)]);
  if(ijs.length!==1||pjs.length!==1)return {reason:"JOURNAL_COUNT_HOLD"};
  const normalize=j=>{if(Array.isArray(j.JournalTransaction)&&Array.isArray(j.journal_transaction))throw Error("JOURNAL");return {...j,journal_transaction:j.JournalTransaction??j.journal_transaction};};
  const ij=normalize(ijs[0]),pj=normalize(pjs[0]);
  const j=(fixed?verifyFixedDiscountJournals:multi?(expected,ij,pj)=>verifyMultiJournals(plan,expected,ij,pj):precise?(expected,ij,pj)=>verifySingleServiceV2Journals(plan,expected,ij,pj):ports.verifyJournals)({accountMappingVerified:true,branchId:"1",currency:"SAR",executionDate:i.executionDate,net:i.net,vat:i.vat,gross:i.gross,accounts,invoiceId:String(inv.id),paymentId:String(pay.id)},ij,pj);
  if(j.financialPostingVerified!==true)return {reason:"JOURNAL_ACCOUNT_HOLD"};
  let inventory={stockNotRequired:true,...(fixed?{fixedDiscountVerified:true}:{})};
  if(inventoryDeferred){
   const raw=inv.requisition_delivery_status;
   const remoteDeliveryStatus=["string","number"].includes(typeof raw)&&["1","2","3","4","5"].includes(String(raw))?String(raw):null;
   // No claim that stock posted. Store the observed delivery status for independent review.
   inventory={stockNotRequired:false,inventoryDispatchPending:true,inventoryPostingVerified:false,inventoryStoreId:i.storeId,remoteDeliveryStatus};
  }else if(generalPaid){
   inventory={stockNotRequired:true,inventoryClassificationVerified:true};
  }else if(expanded){
   const policy=await ports.stockPolicy();if(policy?.adminVerified!==true||!/^[a-f0-9]{64}$/.test(policy.evidenceSha256??""))return {reason:"STOCK_ADMIN_EVIDENCE_HOLD"};
   const scan=await ports.stockScans(i,inv),proof=await verifyExpandedCoverage(policy,scan.stores,{plan,usernameDigest:ports.usernameDigest,now:ports.now,invoice:inv,chain:scan.chain});
   if(!proof?.independentCoverageVerified)return {reason:"STOCK_READBACK_COVERAGE_HOLD"};
   const needed=i.lines.some(l=>l.stock===true);
   if(needed&&!proof.inventoryEvidence)return {reason:"STOCK_READBACK_HOLD"};
   inventory={stockNotRequired:!needed,expandedCoverageVerified:true,expandedCoverageSha256:policy.evidenceSha256,...(needed?{inventoryPostingVerified:true,inventoryEvidence:proof.inventoryEvidence}:{})};
  }
  return {reason:"REMOTE_PROOF_MATCH",proof:{operationId:snapshot.operationId,fingerprint:snapshot.fingerprint,ledgerRevision:snapshot.ledgerRevision,remoteInvoice:Number(inv.id),invoiceNumber:String(inv.no),remotePayment:Number(pay.id),invoiceJournal:Number(ij.id),paymentJournal:Number(pj.id),remoteReadComplete:true,contentMatch:true,paymentEvidenceVerified:true,financialPostingVerified:true,...inventory,electronicStatus:"Valid",...(multi?{issueDateVerified:true,issueDate:i.issueDate,invoiceDate:i.invoiceDate}:{}),linkedDocumentsVerified:true,accountMappingVerified:true,taxDetailMatch:true}};
 }catch{return {reason:"OPERATION_EVIDENCE_HOLD"};}
}
export async function executeGeneral({actor,issueId,revision,action},ports){
 let stage=0;
 const progress=async(n,state="running",reason=null)=>{if(n<stage)return;stage=n;try{await ports.progress?.(n,state,reason);}catch{}};
 const hold=async(reason,attempts=0)=>{if(stage>0&&stage<7)await progress(stage,"hold",/^[A-Z0-9_]{1,90}$/.test(reason??"")?reason:"EXECUTION_HOLD");return {status:"HOLD",reason,writeAttempts:attempts,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false};};
 let attempts=0,claimed=false;
 const readback=async(l,remoteId)=>{
  const retryable=new Set(["DOCUMENT_READBACK_HOLD","ELECTRONIC_STATUS_HOLD","REMOTE_DOCUMENT_COUNT_HOLD","JOURNAL_COUNT_HOLD"]);
  let result;
  for(let n=0;n<3;n++){
   if(n){await (ports.pause?ports.pause(n*1500):new Promise(resolve=>setTimeout(resolve,n*1500)));}
   result=await ports.evidence(l,{remoteId,progress});
   if(result.proof||!retryable.has(result.reason))return result;
  }
  return result;
 };
 const gate=s=>((s?.mode==="live"&&s.enabled===true)||(s?.mode==="manual"&&s.controlledLive===true))&&s.revision===revision&&s.queueState==="awaiting_issue";
 const same=(a,b)=>a?.scopeKey===b?.scopeKey&&a?.fingerprint===b?.fingerprint&&JSON.stringify(a?.plan)===JSON.stringify(b?.plan);
 const args={actor,issueId,revision};
 try{
  let s=await ports.status(args),l=s?.ledger;
  if(l?.ledgerState==="complete"&&s.queueState==="complete")return hold("ALREADY_COMPLETE");
  if(s?.revision!==revision||s.queueState!=="awaiting_issue")return hold("SCOPE_HOLD");
  if(action==="resume"){
   if(!["sent_unknown","hold","remote_verified"].includes(l?.ledgerState)||l.reason!=="STORED_PLAN_INTEGRITY_PASS"||l.plan?.issueRequestId!==issueId)return hold("RECOVERY_SCOPE_HOLD");
  await progress(3);
  }else{
   if(!gate(s))return hold("LIVE_NOT_AUTHORIZED");
   if(["sent_unknown","hold","remote_verified"].includes(l?.ledgerState))return hold("RECOVERY_ONLY");
   await progress(1);
   let snap;
   if(l?.ledgerState==="reserved"&&l.reason==="STORED_PLAN_INTEGRITY_PASS"&&l.ledgerRevision===0){snap=l;}
   else{
    if(l?.reason!=="NO_EXISTING_OPERATION")return hold("LEDGER_HOLD");
    const pre=await ports.preview(args);
    if(!gate(pre)||pre.reason!=="LOCAL_PLAN_PREVIEW"||pre.snapshot?.reason!=="UNRESERVED_PLAN_PREVIEW")return hold("PLAN_PREVIEW_HOLD");
    snap=pre.snapshot;
   }
   const candidate=ports.build(snap,issueId);
   let proof=await ports.evidence(snap,{absence:true});
   if(proof.reason!=="PRE_SEND_MATCH"||proof.fingerprint!==snap.fingerprint||proof.remoteAbsenceProven!==true)return hold(proof.reason);
   await progress(2);
   const r=await ports.reserve(args);
   if(r?.state!=="reserved"||r.fingerprint!==snap.fingerprint||!r.operationId)return hold("RESERVATION_HOLD");
   s=await ports.status(args);l=s.ledger;
   if(!gate(s)||l.ledgerState!=="reserved"||l.ledgerRevision!==0||l.operationId!==r.operationId||!same(snap,l))return hold("RESERVATION_READBACK_HOLD");
   proof=await ports.evidence(l,{absence:true});
   if(proof.reason!=="PRE_SEND_MATCH"||proof.fingerprint!==l.fingerprint||proof.remoteAbsenceProven!==true)return hold(proof.reason);
   const c=await ports.claim({...args,operationId:l.operationId,fingerprint:l.fingerprint});claimed=true;
   if(c?.state!=="sent_unknown"||c.operationId!==l.operationId||c.fingerprint!==l.fingerprint||!c.ticket)return hold("CLAIM_UNKNOWN");
   const t=await ports.consume({...args,operationId:l.operationId,fingerprint:l.fingerprint,ticket:c.ticket});
   s=await ports.status(args);l=s.ledger;
   if(!gate(s)||l.ledgerState!=="sent_unknown"||l.ledgerRevision!==1||l.operationId!==r.operationId||!same(snap,l)||t?.consumed!==true||t.operationId!==l.operationId||t.fingerprint!==l.fingerprint||JSON.stringify(t.plan)!==JSON.stringify(l.plan))return hold("CONSUMED_SCOPE_HOLD");
   await progress(3);
   attempts=1;
   let remoteId;try{remoteId=await ports.send(candidate,t,l,issueId,ports.build);}catch{return hold("SEND_UNKNOWN_RECOVERY_ONLY",attempts);}
   if(!/^[1-9]\d{0,14}$/.test(String(remoteId)))return hold("SEND_UNKNOWN_RECOVERY_ONLY",attempts);
   const result=await readback(l,remoteId);
   if(!result.proof)return hold(result.reason,attempts);
   return await complete(result.proof);
  }
  ports.build(l,issueId);
  const result=await readback(l,l.remoteId??null);
  if(!result.proof)return hold(result.reason);
  return await complete(result.proof);
  async function complete(proof){
   if(proof.operationId!==l.operationId||proof.fingerprint!==l.fingerprint||proof.ledgerRevision!==l.ledgerRevision)return hold("PROOF_SCOPE_HOLD",attempts);
   const before=await ports.status(args);
   if(before?.revision!==revision||before.queueState!=="awaiting_issue"||before.ledger?.operationId!==l.operationId||before.ledger?.ledgerRevision!==l.ledgerRevision||before.ledger?.ledgerState!==l.ledgerState||!same(l,before.ledger))return hold("COMMIT_SCOPE_CHANGED",attempts);
   await progress(6);
   const result=await ports.commit(args,l,proof);
   const after=await ports.status(args);
   if(result?.state!=="complete"||result.operationId!==l.operationId||result.localLinkVerified!==true||String(result.remoteId)!==String(proof.remoteInvoice)||after?.queueState!=="complete"||after.ledger?.ledgerState!=="complete"||after.ledger.operationId!==l.operationId||String(after.ledger.remoteId)!==String(proof.remoteInvoice))return hold("LOCAL_COMMIT_UNKNOWN",attempts);
   await progress(7,"complete");
   return {status:"COMPLETE",reason:"LOCAL_COMMIT_VERIFIED",writeAttempts:attempts,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false,invoiceNumber:proof.invoiceNumber};
  }
 }catch{return hold(claimed||attempts?"RECOVERY_ONLY":"EXECUTION_HOLD",attempts);}
}
export async function generalHandler(body,token,{authenticate,portsFor}){
 const stop=(reason,http=409)=>({http,data:{buildTag:"P0915_GENERAL_EXECUTION",status:"HOLD",reason,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false}});
 if(typeof token!=="string"||!/^Bearer [^\s]+$/.test(token))return stop("AUTH_REQUIRED",401);
 const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 if(!body||Object.keys(body).sort().join(",")!=="action,issueId,revision"||!["issue","resume"].includes(body.action)||!uuid(body.issueId)||!Number.isSafeInteger(body.revision)||body.revision<0)return stop("INPUT_HOLD",400);
 try{
  const actor=await authenticate(token);if(!uuid(actor))return stop("DENIED",403);
  const args={actor,issueId:body.issueId,revision:body.revision,action:body.action};
  const r=await executeGeneral(args,portsFor(args));
  return {http:r.status==="COMPLETE"?200:409,data:{buildTag:"P0915_GENERAL_EXECUTION",...r}};
 }catch{return stop("EXECUTION_AUTH_OR_CONFIG_HOLD",403);}
}
