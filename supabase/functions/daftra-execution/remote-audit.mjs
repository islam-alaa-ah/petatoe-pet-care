import {multiMarker,isMultiServiceV2,verifyMultiMath,verifyMultiIssueDate,verifyMultiTax,verifyMultiArithmetic,verifyMultiJournals} from './multi-service-v2.mjs';
import {isSingleServiceV2Precision,verifySingleServiceV2Arithmetic,verifySingleServiceV2Journals} from './service-precision-v2.mjs';
import {verifyFixedDiscountArithmetic,verifyFixedDiscountJournals} from './fixed-discount-v3.mjs';
// Read-only financial document audit. No write transport and no approval flags from browser.
export function verifyDocumentEvidence(scope,invoiceEnvelope,paymentEnvelope){
 const stop=reason=>({reason,invoiceContentMatch:false,paymentContentMatch:false,electronicStatusValid:false});
 const id=v=>["string","number"].includes(typeof v)&&/^[1-9]\d{0,14}$/.test(String(v));
 const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
 const money=v=>{if(!["string","number"].includes(typeof v)||!/^\d{1,12}(?:\.\d{1,6})?$/.test(String(v)))throw Error("MONEY");const [a,b=""]=String(v).split(".");return BigInt(a)*1000000n+BigInt(b.padEnd(6,"0"));};
 const zero=v=>v===null||money(v)===0n;
 const date=v=>{if(typeof v!=="string")return null;let x=v;if(/^\d{2}\/\d{2}\/\d{4}$/.test(v))x=v.split("/").reverse().join("-");else if(/^\d{4}-\d{2}-\d{2} 00:00:00$/.test(v))x=v.slice(0,10);return /^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x?x:null;};
 const obj=x=>x&&typeof x==="object"&&!Array.isArray(x);
 const unwrap=(e,k)=>{if(!obj(e)||e.result!=="successful"||String(e.code)!=="200"||!obj(e.data)||!obj(e.data[k]))throw Error("ENVELOPE");return e.data[k];};
 try{
  const s=scope?.snapshot,plan=s?.plan,i=plan?.intent;
  if(!((scope?.reason==="AUDIT_SCOPE_READY"&&["remote_verified","complete"].includes(s?.ledgerState))||(scope?.reason==="DISPATCH_READBACK_CANDIDATE"&&["sent_unknown","hold","remote_verified"].includes(s?.ledgerState)&&typeof s.operationId==="string"))||scope.dispatchAllowed!==false||s?.reason!=="STORED_PLAN_INTEGRITY_PASS"||!id(s.remoteId)||!i||i.branchId!=="1"||plan.environment!=="production"||![1,2,3].includes(plan.schemaVersion)||!/^visits:[a-f0-9]{64}$/.test(s.scopeKey??"")||i.reference!=="PETATOE-"+s.scopeKey.slice(7)||!Array.isArray(i.lines)||!i.lines.length||!Array.isArray(plan.paymentEvents)||plan.paymentEvents.length!==1)return stop("AUDIT_SCOPE_HOLD");
  const a=unwrap(invoiceEnvelope,"Invoice"),p=unwrap(paymentEnvelope,"InvoicePayment"),e=plan.paymentEvents[0],day=multiMarker(i)?i.invoiceDate:i.executionDate;
  if(!same(a.id,s.remoteId)||!same(a.client_id,i.clientId)||!same(a.store_id,i.storeId)||!same(a.order_source_id,i.sourceId)||!same(a.branch_id,i.branchId)||a.po_number!==i.reference||a.notes!==i.reference||date(a.date)!==day||(a.original_date!=null&&date(a.original_date)!==day)||a.currency_code!=="SAR"||String(a.draft)!=="0"||String(a.type)!=="0"||a.deleted_at!==null||! /^[A-Za-z0-9/_-]{1,64}$/.test(String(a.no)))return stop("INVOICE_IDENTITY_HOLD");
  const gross=money(i.gross),net=money(i.net),vat=money(i.vat),fixed=plan.schemaVersion===3,precise=isSingleServiceV2Precision(plan),multi=isMultiServiceV2(plan);if(multiMarker(i)&&(!multi||!verifyMultiIssueDate(plan,a)))return stop("MULTI_ISSUE_DATE_HOLD");
  if(!fixed&&(net<=0n||vat<=0n||net+vat!==gross||money(a.summary_total)!==gross||(!precise&&!multi&&money(a.summary_subtotal)!==net)||money(a.summary_paid)!==gross||!zero(a.summary_unpaid)||!zero(a.summary_refund)||!zero(a.summary_credit_note??null)||!["summary_discount","discount","discount_amount","adjustment_value","retention_value"].every(k=>Object.hasOwn(a,k)&&((precise||multi)&&k==="adjustment_value"&&a[k]===""||zero(a[k])))||(Object.hasOwn(a,"shipping_amount")&&!zero(a.shipping_amount))))return stop("INVOICE_TOTAL_HOLD");
  const rows=a.InvoiceItem??invoiceEnvelope.data.InvoiceItem;
  if(!Array.isArray(rows)||rows.length!==i.lines.length||rows.length>100)return stop("INVOICE_LINES_HOLD");
  const key=(product,tax,qty,price)=>JSON.stringify([String(product),String(tax),String(money(qty)),String(money(price))]);
  const wanted=new Map(),ids=new Set();
  for(const l of i.lines){const k=key(l.productId,l.taxId,l.quantity,l.grossUnit);wanted.set(k,(wanted.get(k)||0)+1);}
  let lineVat=0n;
  for(const l of rows){
   if(!id(l.id)||ids.has(String(l.id))||!same(l.invoice_id,a.id)||!same(l.store_id,i.storeId)||!id(l.product_id)||String(l.tax1)!=="1"||!(l.tax2===null||String(l.tax2)==="0")||!zero(l.discount)||(!fixed&&!zero(l.calculated_discount??null)))return stop("INVOICE_LINE_IDENTITY_HOLD");
   const k=key(l.product_id,l.tax1,l.quantity,l.unit_price);if(!wanted.get(k))return stop("INVOICE_LINE_MISMATCH");wanted.set(k,wanted.get(k)-1);ids.add(String(l.id));
   if(!fixed&&!precise&&!multi)lineVat+=money(l.summary_tax1);
  }
  if([...wanted.values()].some(Boolean)||(!fixed&&!precise&&!multi&&lineVat!==vat))return stop("INVOICE_TAX_HOLD");
  const taxRows=a.InvoiceTax??invoiceEnvelope.data.InvoiceTax;
  // Some detail endpoints omit the tax subform; line-tax evidence alone is not a complete tax contract.
  let taxDetailMatch=false;
  if(fixed){
   const r=verifyFixedDiscountArithmetic({...i,...i.lines[0]},a,rows,taxRows);
   if(!r.mathVerified||!r.taxDetailMatch)return stop(r.reason);
   taxDetailMatch=true;
  }else if(multi){taxDetailMatch=verifyMultiArithmetic(plan,a,rows,taxRows);if(!taxDetailMatch)return stop("MULTI_ARITHMETIC_HOLD");
  }else if(precise){
   taxDetailMatch=verifySingleServiceV2Arithmetic(plan,a,rows,taxRows);if(!taxDetailMatch)return stop("SERVICE_V2_PRECISION_HOLD");
  }else if(Array.isArray(taxRows)&&taxRows.length===1){const t=taxRows[0];taxDetailMatch=same(t.invoice_id,a.id)&&String(t.tax_id)==="1"&&String(t.included)==="1"&&((money(t.invoice_value)+5000n)/10000n===(vat+5000n)/10000n);if(!taxDetailMatch)return stop("TAX_DETAIL_HOLD");}
  const embedded=a.InvoicePayment??invoiceEnvelope.data.InvoicePayment;
  const paymentMatches=r=>id(r.id)&&same(r.invoice_id,a.id)&&(r.client_id===null||same(r.client_id,i.clientId))&&same(r.branch_id,i.branchId)&&same(r.treasury_id,e.treasuryId)&&r.payment_method===e.method&&r.transaction_id===e.reference&&date(r.date)===e.date&&r.currency_code==="SAR"&&String(r.status)==="1"&&money(r.amount)===money(e.amount)&&money(r.amount)===gross;
  if(!Array.isArray(embedded)||embedded.length!==1||!paymentMatches(embedded[0])||!paymentMatches(p)||!same(p.id,embedded[0].id)||(scope.finalization&&!same(p.id,scope.finalization.remotePayment)))return {...stop("PAYMENT_MISMATCH_HOLD"),invoiceContentMatch:true,electronicStatusValid:a.e_invoice_status==="Valid",taxDetailMatch};
  return {reason:"DOCUMENT_CONTENT_MATCH",invoiceContentMatch:true,paymentContentMatch:true,electronicStatusValid:a.e_invoice_status==="Valid",taxDetailMatch,invoiceId:String(a.id),paymentId:String(p.id),invoiceNumber:String(a.no)};
 }catch{return stop("DOCUMENT_SCHEMA_HOLD");}
}
export function verifyJournalStructure(scope,documents,invoiceJournal,paymentJournal){
 const fail=reason=>({reason,journalArithmeticMatch:false,accountMappingVerified:false});
 const id=v=>["string","number"].includes(typeof v)&&/^[1-9]\d{0,14}$/.test(String(v));
 const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
 const m=v=>{if(!["string","number"].includes(typeof v)||!/^\d{1,12}(?:\.\d{1,2})?$/.test(String(v)))throw Error("MONEY");const [a,b=""]=String(v).split(".");return BigInt(a)*100n+BigInt(b.padEnd(2,"0"));};
 try{
 const f=scope.finalization,i=scope.snapshot.plan.intent,gross=m(i.gross),net=m(i.net),vat=m(i.vat);
 if(!f||!documents.invoiceContentMatch||!documents.paymentContentMatch||!same(f.remoteInvoice,documents.invoiceId)||!same(f.remotePayment,documents.paymentId)||!same(f.invoiceJournal,invoiceJournal.id)||!same(f.paymentJournal,paymentJournal.id)||same(invoiceJournal.id,paymentJournal.id))return fail("JOURNAL_BINDING_HOLD");
 if(scope.snapshot.plan.schemaVersion===3||isSingleServiceV2Precision(scope.snapshot.plan)||isMultiServiceV2(scope.snapshot.plan)){
  const tx=invoiceJournal.journal_transaction,pt=paymentJournal.journal_transaction;
  if(!Array.isArray(tx)||!Array.isArray(pt))return fail("JOURNAL_SCHEMA_HOLD");
  const by=(rows,k)=>{const hits=rows.filter(x=>x.subkey===k);return hits.length===1?String(hits[0].journal_account_id):null};
  const accounts={client:by(tx,"client"),sales:by(tx,"sales"),vat:by(tx,"1-VAT"),treasury:by(pt,"treasury")};
  const verify=scope.snapshot.plan.schemaVersion===3?verifyFixedDiscountJournals:isMultiServiceV2(scope.snapshot.plan)?(expected,ij,pj)=>verifyMultiJournals(scope.snapshot.plan,expected,ij,pj):(expected,ij,pj)=>verifySingleServiceV2Journals(scope.snapshot.plan,expected,ij,pj);
  const x=verify({accountMappingVerified:true,branchId:i.branchId,currency:"SAR",executionDate:i.executionDate,net:i.net,vat:i.vat,gross:i.gross,accounts,invoiceId:documents.invoiceId,paymentId:documents.paymentId},invoiceJournal,paymentJournal);
  return x.financialPostingVerified?{reason:"JOURNAL_STRUCTURE_MATCH",journalArithmeticMatch:true,accountMappingVerified:false}:fail(x.reason);
 }
 const seen=new Set();
 function check(j,entity,entityId,rules){
  if(j.entity_type!==entity||!same(j.entity_id,entityId)||!same(j.branch_id,i.branchId)||j.date!==i.executionDate||j.currency_code!=="SAR"||String(j.draft)!=="0"||String(j.is_automatic)!=="1"||String(j.currency_rate)!=="1"||[j.total_debit,j.total_credit,j.currency_debit,j.currency_credit].some(v=>m(v)!==gross)||!Array.isArray(j.journal_transaction)||j.journal_transaction.length!==Object.keys(rules).length)throw Error("JOURNAL");
  const accounts={};
  for(const x of j.journal_transaction){const rule=rules[x.subkey];if(!rule||Object.hasOwn(accounts,x.subkey)||!id(x.id)||seen.has(String(x.id))||!same(x.journal_id,j.id)||!id(x.journal_account_id)||x.currency_code!=="SAR"||String(x.currency_rate)!=="1"||m(x.debit)!==rule[0]||m(x.credit)!==rule[1]||m(x.currency_debit)!==rule[0]||m(x.currency_credit)!==rule[1])throw Error("LINE");accounts[x.subkey]=String(x.journal_account_id);seen.add(String(x.id));}
  return accounts;
 }
 const a=check(invoiceJournal,"invoice",documents.invoiceId,{client:[gross,0n],sales:[0n,net],"1-VAT":[0n,vat]});
 const b=check(paymentJournal,"invoice_payment",documents.paymentId,{client:[0n,gross],treasury:[gross,0n]});
 if(a.client!==b.client||new Set([a.client,a.sales,a["1-VAT"],b.treasury]).size!==4)return fail("JOURNAL_ACCOUNT_CONFLICT");
 return {reason:"JOURNAL_STRUCTURE_MATCH",journalArithmeticMatch:true,accountMappingVerified:false};
 }catch{return fail("JOURNAL_SCHEMA_HOLD");}
}
export async function auditRemoteScope(scope,{readInvoice,readPayment,readJournal}){
 const hold=(reason,extra={})=>({reason,invoiceContentMatch:false,paymentContentMatch:false,electronicStatusValid:false,taxDetailMatch:false,journalArithmeticMatch:false,accountMappingVerified:false,financialPostingVerified:false,linkedDocumentsVerified:false,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,...extra});
 if(scope?.reason!=="AUDIT_SCOPE_READY"||scope.dispatchAllowed!==false||!scope.snapshot||!["complete","remote_verified"].includes(scope.snapshot.ledgerState))return hold("AUDIT_SCOPE_HOLD");
 try{
  const inv=await readInvoice(scope.snapshot.remoteId);
  const a=inv?.data?.Invoice,rows=a?.InvoicePayment??inv?.data?.InvoicePayment;
  if(!Array.isArray(rows)||rows.length!==1||!/^[1-9]\d{0,14}$/.test(String(rows[0]?.id)))return hold("PAYMENT_CANDIDATE_HOLD");
  const pay=await readPayment(rows[0].id);
  const d=verifyDocumentEvidence(scope,inv,pay);
  const flags={invoiceContentMatch:d.invoiceContentMatch===true,paymentContentMatch:d.paymentContentMatch===true,electronicStatusValid:d.electronicStatusValid===true,taxDetailMatch:d.taxDetailMatch===true};
  if(!flags.invoiceContentMatch||!flags.paymentContentMatch||!flags.electronicStatusValid)return hold(d.reason==="DOCUMENT_CONTENT_MATCH"?"ELECTRONIC_STATUS_HOLD":d.reason,flags);
  if(!scope.finalization)return hold("JOURNAL_IDENTIFIERS_PENDING",flags);
  try{
   const [ij,pj]=await Promise.all([readJournal(scope.finalization.invoiceJournal),readJournal(scope.finalization.paymentJournal)]);
   const j=verifyJournalStructure(scope,d,ij,pj);
   return hold(j.reason,{...flags,journalArithmeticMatch:j.journalArithmeticMatch===true});
  }catch{return hold("JOURNAL_API_HOLD",flags);}
 }catch{return hold("REMOTE_READ_HOLD");}
}

function normalizeListedJournal(j){
 if(!j||typeof j!=="object"||Array.isArray(j))throw Error("JOURNAL_LIST_SHAPE");
 const a=j.JournalTransaction,b=j.journal_transaction;
 if(Array.isArray(a)&&Array.isArray(b))throw Error("JOURNAL_LIST_AMBIGUOUS");
 const lines=a??b;
 if(!Array.isArray(lines)||!lines.length)throw Error("JOURNAL_LIST_LINES_MISSING");
 return {...j,journal_transaction:lines};
}
export async function auditCompletedLists(scope,transport,verifyDocuments,verifyJournals){
 const fail=(reason,extra={})=>({reason,invoiceContentMatch:false,paymentContentMatch:false,electronicStatusValid:false,taxDetailMatch:false,journalArithmeticMatch:false,invoiceListMatch:false,paymentListMatch:false,journalHeaderMatch:false,accountMappingVerified:false,financialPostingVerified:false,linkedDocumentsVerified:false,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,...extra});
 const same=(a,b)=>/^[1-9]\d{0,14}$/.test(String(a))&&String(a)===String(b);
 try{
 const s=scope?.snapshot,f=scope?.finalization,i=s?.plan?.intent;
 if(scope?.reason!=="AUDIT_SCOPE_READY"||scope.dispatchAllowed!==false||s?.ledgerState!=="complete"||s.reason!=="STORED_PLAN_INTEGRITY_PASS"||!f||!same(s.remoteId,f.remoteInvoice))return {result:fail("AUDIT_SCOPE_HOLD"),documents:null,journals:null};
 const documents=await transport.readDocuments(i);
 const invoices=documents.invoices.filter(x=>same(x.id,s.remoteId)||x.po_number===i.reference||x.notes===i.reference);
 const payments=documents.payments.filter(x=>same(x.invoice_id,s.remoteId)||x.transaction_id===s.plan.paymentEvents[0].reference);
 if(invoices.length!==1||payments.length!==1||!same(invoices[0].id,f.remoteInvoice)||!same(payments[0].id,f.remotePayment))return {result:fail("LIST_DOCUMENT_SCOPE_HOLD"),documents,journals:null};
 const envelope=(k,v)=>({result:"successful",code:200,data:{[k]:v}});
 const d=verifyDocuments(scope,envelope("Invoice",invoices[0]),envelope("InvoicePayment",payments[0]));
 const flags={invoiceListMatch:true,paymentListMatch:true,invoiceContentMatch:d.invoiceContentMatch===true,paymentContentMatch:d.paymentContentMatch===true,electronicStatusValid:d.electronicStatusValid===true,taxDetailMatch:d.taxDetailMatch===true};
 try{
 const [ij,pj]=await Promise.all([transport.readJournalHeaders("invoice",f.remoteInvoice),transport.readJournalHeaders("invoice_payment",f.remotePayment)]);
 if(ij.length!==1||pj.length!==1||!same(ij[0].id,f.invoiceJournal)||!same(pj[0].id,f.paymentJournal))return {result:fail("JOURNAL_BINDING_HOLD",flags),documents,journals:null};
 const journals=[normalizeListedJournal(ij[0]),normalizeListedJournal(pj[0])];
 const j=verifyJournals(scope,d,...journals);
 return {result:fail(!flags.invoiceContentMatch||!flags.paymentContentMatch?d.reason:!flags.electronicStatusValid?"ELECTRONIC_STATUS_HOLD":j.reason,{...flags,journalHeaderMatch:true,journalArithmeticMatch:j.journalArithmeticMatch===true}),documents,journals};
 }catch{return {result:fail("JOURNAL_LIST_DETAIL_HOLD",flags),documents,journals:null};}
 }catch{return {result:fail("REMOTE_LIST_READ_HOLD"),documents:null,journals:null};}
}
