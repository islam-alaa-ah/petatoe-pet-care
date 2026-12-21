import {approvedTreasuryCategory} from './treasury-account-category.mjs';
import {multiMarker,isMultiServiceV2,verifyMultiMath,verifyMultiIssueDate,verifyMultiTax,verifyMultiArithmetic,verifyMultiJournals} from './multi-service-v2.mjs';
import {isSingleServiceV2Precision,verifySingleServiceV2Tax} from './service-precision-v2.mjs';
import {verifyFixedDiscountArithmetic} from './fixed-discount-v3.mjs';
// P09.15 independent reference, tax, account and linked-document evidence. Not a financial authorization.
function verifyExtendedEvidence({scope,documents,references,linked,accountCategories,invoiceJournal,paymentJournal},verifyJournals){
 const base={taxDetailMatch:false,referenceSearchMatch:false,linkedVisibleComplete:false,linkedCandidateCount:null,accountMappingVerified:false,financialPostingVerified:false,linkedDocumentsVerified:false,remoteAbsenceProven:false,dispatchAllowed:false,writeAttempts:0};
 const stop=(reason,x={})=>({...base,...x,reason});
 const id=x=>/^[1-9]\d{0,14}$/.test(String(x));
 const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
 const m=x=>{if(!["string","number"].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,6})?$/.test(String(x)))throw Error("AMOUNT");const [a,b=""]=String(x).split(".");return BigInt(a)*1000000n+BigInt(b.padEnd(6,"0"));};
 const zero=x=>x===null||m(x)===0n;
 try{
  const s=scope?.snapshot,i=s?.plan?.intent,p=s?.plan?.paymentEvents?.[0],f=scope?.finalization;
  if(scope?.reason!=="AUDIT_SCOPE_READY"||s?.reason!=="STORED_PLAN_INTEGRITY_PASS"||s.ledgerState!=="complete"||!f||!same(f.remoteInvoice,s.remoteId)||!i||!p||i.branchId!=="1")return stop("EXTENDED_SCOPE_HOLD");
  const matches=documents.invoices.filter(x=>same(x.id,s.remoteId)&&x.po_number===i.reference&&x.notes===i.reference);
  if(matches.length!==1)return stop("EXTENDED_DOCUMENT_HOLD");
  const inv=matches[0],ref=references?.invoices,refPay=references?.payments;
  const referenceSearchMatch=Array.isArray(ref)&&ref.length===1&&same(ref[0].id,inv.id)&&ref[0].po_number===i.reference&&Array.isArray(refPay)&&refPay.length===1&&same(refPay[0].id,f.remotePayment)&&same(refPay[0].invoice_id,inv.id)&&refPay[0].transaction_id===p.reference;
  const tx=inv.InvoiceTax;
  const taxDetailMatch=s.plan.schemaVersion===3?verifyFixedDiscountArithmetic({...i,...i.lines[0]},inv,inv.InvoiceItem,tx).taxDetailMatch===true:isMultiServiceV2(s.plan)?verifyMultiTax(s.plan,inv,tx):isSingleServiceV2Precision(s.plan)?verifySingleServiceV2Tax(s.plan,inv,tx):Array.isArray(tx)&&tx.length===1&&same(tx[0].invoice_id,inv.id)&&same(tx[0].tax_id,1)&&String(tx[0].included)==="1"&&m(tx[0].value)===15000000n&&m(tx[0].invoice_value)===m(i.vat);
  let linkedVisibleComplete=false,linkedCandidateCount=null;
  if(Array.isArray(linked?.refunds)&&Array.isArray(linked?.credits)){
   const all=[...linked.refunds,...linked.credits];
   if(all.every(x=>id(x.id)&&same(x.client_id,i.clientId)&&same(x.branch_id,1)&&Object.hasOwn(x,"source_type")&&Object.hasOwn(x,"source_id")&&Object.hasOwn(x,"subscription_id")&&[x.source_id,x.subscription_id].every(v=>v===null||v===0||v==="0"||id(v)))){
    linkedVisibleComplete=true;linkedCandidateCount=all.filter(x=>[x.source_id,x.subscription_id].some(v=>same(v,inv.id))).length;
    if(!zero(inv.summary_refund)||!zero(inv.summary_credit_note))linkedCandidateCount=Math.max(1,linkedCandidateCount);
   }
  }
  const partial={taxDetailMatch,referenceSearchMatch,linkedVisibleComplete,linkedCandidateCount};
  if(!taxDetailMatch||!referenceSearchMatch)return stop("EXTENDED_TAX_OR_REFERENCE_HOLD",partial);
  if(!Array.isArray(accountCategories)||accountCategories.length!==4||accountCategories.some(x=>!Array.isArray(x)))return stop("ACCOUNT_READ_HOLD",partial);
  const rules=[["sales","0",0,69],["income_tax","1",0,72],["treasury",String(p.treasuryId),1,approvedTreasuryCategory(p.treasuryId)],["client",String(i.clientId),1,31]];
  const accounts={};
  for(let k=0;k<rules.length;k++){const [entity,eid,type,cat]=rules[k];const rows=accountCategories[k].filter(x=>x.entity_type===entity&&String(x.entity_id)===eid&&String(x.type)===String(type)&&same(x.journal_cat_id,cat)&&same(x.branch_id,1)&&String(x.is_hidden)==="0"&&(x.disabled===undefined||String(x.disabled)==="0"));
   if(rows.length!==1||!id(rows[0].id))return stop("ACCOUNT_IDENTITY_HOLD",partial);
   accounts[["sales","vat","treasury","client"][k]]=String(rows[0].id);
  }
  if(!same(invoiceJournal?.id,f.invoiceJournal)||!same(paymentJournal?.id,f.paymentJournal))return stop("JOURNAL_BINDING_HOLD",partial);
  const j=verifyJournals({accountMappingVerified:true,branchId:"1",currency:"SAR",executionDate:i.executionDate,net:i.net,vat:i.vat,gross:i.gross,accounts,invoiceId:String(inv.id),paymentId:String(f.remotePayment)},invoiceJournal,paymentJournal);
  // Matched accounts and journal structure do NOT establish runtime permission coverage.
  return stop(j.financialPostingVerified===true?"ACCOUNT_JOURNAL_MATCH":"ACCOUNT_JOURNAL_HOLD",{...partial,accountMappingVerified:true,accountJournalMatch:j.financialPostingVerified===true});
 }catch{return stop("EXTENDED_SCHEMA_HOLD");}
}
export async function runExtendedAudit(scope,transport,reader,verifyJournals,shared=null){
 const read=async f=>{try{return await f();}catch{return null;}};
 if(scope?.snapshot?.ledgerState!=="complete"||!scope.finalization)return {reason:"EXTENDED_SCOPE_HOLD",dispatchAllowed:false,writeAttempts:0};
 const i=scope.snapshot.plan.intent,f=scope.finalization;
 const [documents,references,linked,accountCategories,invoiceJournal,paymentJournal]=await Promise.all([
  shared?.documents??read(()=>transport.readDocuments(i)),read(()=>transport.readReferenceDocuments(scope.snapshot.plan)),read(()=>transport.readLinkedDocuments(i)),
  read(()=>Promise.all([["sales","0"],["income_tax","1"],["treasury",scope.snapshot.plan.paymentEvents[0].treasuryId],["client",i.clientId]].map(([kind,id])=>transport.readAccountsByEntity(kind,id)))),
  shared?.journals?.[0]??read(()=>reader.readJournal(f.invoiceJournal)),shared?.journals?.[1]??read(()=>reader.readJournal(f.paymentJournal))
 ]);
 const nativeRows=Array.isArray(accountCategories)&&accountCategories.length===4&&accountCategories.every(x=>Array.isArray(x?.rows))?accountCategories.map(x=>x.rows):null;
 const nativeReasons=Array.isArray(accountCategories)?accountCategories.map(x=>x?.reason):[];
 const nativeReason=nativeRows?"ACCOUNT_NATIVE_MATCH":nativeReasons.includes("ACCOUNT_NATIVE_PERMISSION_HOLD")?"ACCOUNT_NATIVE_PERMISSION_HOLD":nativeReasons.includes("ACCOUNT_NATIVE_RATE_LIMIT_HOLD")?"ACCOUNT_NATIVE_RATE_LIMIT_HOLD":nativeReasons.includes("ACCOUNT_NATIVE_SCHEMA_HOLD")?"ACCOUNT_NATIVE_SCHEMA_HOLD":nativeReasons.includes("ACCOUNT_NATIVE_EMPTY_HOLD")?"ACCOUNT_NATIVE_EMPTY_HOLD":"ACCOUNT_NATIVE_ROUTE_HOLD";
 const categoryRows=nativeRows??await read(()=>Promise.all([69,72,36,31].map(id=>transport.readAccountCategory(id))));
 const result={...verifyExtendedEvidence({scope,documents,references,linked,accountCategories:categoryRows,invoiceJournal,paymentJournal},verifyJournals),accountNativeReason:nativeReason};
 if(result.accountMappingVerified)return {...result,accountDetailMatch:result.accountJournalMatch===true,accountDetailReason:result.accountJournalMatch===true?"ACCOUNT_DETAIL_JOURNAL_MATCH":"ACCOUNT_DETAIL_HOLD"};
 if(!invoiceJournal||!paymentJournal)return result;
 // A targeted account read can verify the identities used by these exact journals,
 // but cannot establish exhaustive account-category uniqueness for new dispatch.
 try{
  const pick=(j,k)=>{const lines=j.journal_transaction.filter(x=>x.subkey===k);if(lines.length!==1)throw Error("ACCOUNT_LINE");return lines[0].journal_account_id;};
  const ids=[pick(invoiceJournal,"sales"),pick(invoiceJournal,"1-VAT"),pick(paymentJournal,"treasury"),pick(invoiceJournal,"client")];
  const rows=await Promise.all(ids.map(id=>transport.readAccountIdentity(id)));
  const limited=verifyExtendedEvidence({scope,documents,references,linked,accountCategories:rows.map(x=>[x]),invoiceJournal,paymentJournal},verifyJournals);
  return {...result,accountDetailMatch:limited.accountMappingVerified===true&&limited.accountJournalMatch===true,accountDetailReason:limited.accountJournalMatch===true?"ACCOUNT_DETAIL_JOURNAL_MATCH":"ACCOUNT_DETAIL_HOLD"};
 }catch{return {...result,accountDetailMatch:false,accountDetailReason:"ACCOUNT_DETAIL_HOLD"};}
}
