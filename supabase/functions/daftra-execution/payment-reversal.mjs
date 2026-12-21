// P09.29: receipt reversal contract. Build a full financial reversal from
// independently verified original payment IDs and journal accounts.
// Never executes a POST or treats an accounting reversal as a bank transfer.
import {cents} from './refund-review.mjs';
import {approvedTreasuryCategory} from './treasury-account-category.mjs';
const id=x=>['string','number'].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
const need=(v,reason)=>{if(!v)throw Error(reason);};
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const payDate=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}(?: 00:00:00)?$/.test(x)&&date(x.slice(0,10))?x.slice(0,10):null;
const route={cash:'1',bank:'2',manual_payment_20:'2'};
const fmt=n=>{need(n>=0n,'REFUND_AMOUNT_HOLD');return String(n/100n)+'.'+String(n%100n).padStart(2,'0');};
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const unique=rows=>new Set(rows).size===rows.length;
function payment(row,invoice,reverse=false){
 need(row&&id(row.id)&&same(row.invoice_id,invoice)&&String(row.status)==='1'&&String(row.branch_id)==='1'&&row.currency_code==='SAR'&&Object.hasOwn(route,row.payment_method)&&String(row.treasury_id)===route[row.payment_method]&&payDate(row.date)&&typeof row.transaction_id==='string','REFUND_PAYMENT_IDENTITY_HOLD');
 const raw=String(row.amount);
 need(reverse?raw.startsWith('-'):!raw.startsWith('-'),'REFUND_PAYMENT_SIGN_HOLD');
 const amount=cents(reverse?raw.slice(1):raw);need(amount>0n,'REFUND_AMOUNT_HOLD');
 return {remotePayment:String(row.id),amount:fmt(amount),method:row.payment_method,treasuryId:String(row.treasury_id),date:payDate(row.date),reference:row.transaction_id};
}
function journal(rows,expected,reverse=false){
 need(Array.isArray(rows)&&rows.length===1,'REFUND_PAYMENT_JOURNAL_HOLD');
 const j=rows[0],amount=cents(expected.amount);
 need(id(j?.id)&&j.entity_type==='invoice_payment'&&same(j.entity_id,expected.remotePayment)&&j.date===expected.date&&String(j.branch_id)==='1'&&j.currency_code==='SAR'&&String(j.currency_rate)==='1'&&String(j.draft)==='0'&&String(j.is_automatic)==='1'&&[j.total_debit,j.total_credit,j.currency_debit,j.currency_credit].every(x=>cents(x)===amount),'REFUND_PAYMENT_JOURNAL_HOLD');
 need(!(Array.isArray(j.JournalTransaction)&&Array.isArray(j.journal_transaction)),'REFUND_PAYMENT_JOURNAL_HOLD');
 const rows2=j.JournalTransaction??j.journal_transaction;
 need(Array.isArray(rows2)&&rows2.length===2&&unique(rows2.map(t=>String(t.id)))&&unique(rows2.map(t=>String(t.journal_account_id))),'REFUND_PAYMENT_JOURNAL_HOLD');
 const out={paymentJournal:String(j.id)};
 for(const t of rows2){
  need(['client','treasury'].includes(t.subkey)&&!Object.hasOwn(out,t.subkey)&&id(t.id)&&same(t.journal_id,j.id)&&id(t.journal_account_id)&&t.currency_code==='SAR'&&String(t.currency_rate)==='1','REFUND_PAYMENT_JOURNAL_HOLD');
  const dr=cents(t.debit),cr=cents(t.credit),debit=(t.subkey==='treasury')!==reverse;
  need(dr===(debit?amount:0n)&&cr===(debit?0n:amount)&&cents(t.currency_debit)===dr&&cents(t.currency_credit)===cr,'REFUND_PAYMENT_JOURNAL_HOLD');
  out[t.subkey]=String(t.journal_account_id);
 }
 return out;
}
const fields=['remotePayment','paymentJournal','amount','method','treasuryId','date','reference'];
function normalizeEvidence(x){
 need(id(x?.remotePayment)&&id(x.paymentJournal)&&Object.hasOwn(route,x.method)&&String(x.treasuryId)===route[x.method]&&date(x.date)&&typeof x.reference==='string'&&x.reference.length>0,'REFUND_LOCAL_RECEIPT_HOLD');
 const amount=cents(x.amount);need(amount>0n,'REFUND_AMOUNT_HOLD');
 return {remotePayment:String(x.remotePayment),paymentJournal:String(x.paymentJournal),amount:fmt(amount),method:x.method,treasuryId:String(x.treasuryId),date:x.date,reference:x.reference};
}
const matches=(a,b,ks)=>ks.every(k=>a[k]===b[k]);
export function originalReceiptEvidence(scope,later=[]){
 const p=scope?.snapshot?.plan,f=scope?.finalization;
 need(p&&f&&Array.isArray(p.paymentEvents)&&p.paymentEvents.length<=20&&Array.isArray(later)&&later.length<=20,'REFUND_LOCAL_RECEIPT_HOLD');
 let originals;
 if(p.intent.roundingContract==='EXPANDED_COLLECTION_V4'){
  need(f.remotePayment===null&&f.paymentJournal===null&&f.collection?.paymentCount===p.paymentEvents.length&&Array.isArray(f.collection.payments)&&f.collection.payments.length===p.paymentEvents.length,'REFUND_LOCAL_RECEIPT_HOLD');
  originals=f.collection.payments.map(normalizeEvidence);
  need(p.paymentEvents.every(e=>originals.filter(x=>x.reference===e.reference&&x.amount===fmt(cents(e.amount))&&x.method===e.method&&x.treasuryId===String(e.treasuryId)&&x.date===e.date).length===1),'REFUND_LOCAL_RECEIPT_HOLD');
 }else{
  need(p.paymentEvents.length===1&&later.length===0,'REFUND_LOCAL_RECEIPT_HOLD');
  originals=[normalizeEvidence({...p.paymentEvents[0],remotePayment:f.remotePayment,paymentJournal:f.paymentJournal})];
 }
 const extra=later.map(x=>{need(x?.state==='complete','REFUND_LATER_RECEIPT_PENDING');return normalizeEvidence(x);});
 const all=[...originals,...extra];
 for(const k of ['remotePayment','paymentJournal','reference'])need(unique(all.map(x=>x[k])),'REFUND_DUPLICATE_RECEIPT_HOLD');
 need(all.every(x=>!same(x.paymentJournal,f.invoiceJournal)),'REFUND_DUPLICATE_JOURNAL_HOLD');
 return all;
}
// Later receipts must be locally linked, not just visible in Daftra.
export async function preparePaymentReversals({scope,row,originalClientAccount,later=[],transport}){
 const f=scope.finalization,p=scope.snapshot.plan,inv=String(scope.snapshot.remoteId);
 need(id(originalClientAccount)&&same(row?.id,inv)&&same(row.client_id,p.intent.clientId)&&String(row.branch_id)==='1'&&String(row.type)==='0'&&row.e_invoice_status==='Valid','REFUND_ORIGINAL_HOLD');
 const original=originalReceiptEvidence(scope,later),gross=cents(p.intent.gross);
 need(gross>0n&&cents(row.summary_total)===gross&&cents(row.summary_refund)===0n,'REFUND_TOTAL_HOLD');
 need(!(Array.isArray(row.InvoicePayment)&&Array.isArray(row.payment)),'REFUND_PAYMENT_ASSOCIATION_HOLD');
 const payments=row.InvoicePayment??row.payment;
 need(Array.isArray(payments)&&payments.length===original.length,'REFUND_PAYMENT_COUNT_HOLD');
 const rows=payments.map(x=>payment(x,inv));
 need(unique(rows.map(x=>x.remotePayment))&&original.every(x=>rows.filter(y=>matches(x,y,fields.filter(k=>k!=='paymentJournal'))).length===1),'REFUND_PAYMENT_BINDING_HOLD');
 const total=original.reduce((n,x)=>n+cents(x.amount),0n);
 need(total<=gross&&cents(row.summary_paid)===total&&cents(row.summary_unpaid)===gross-total,'REFUND_PAYMENT_TOTAL_HOLD');
 const out=[];
 // Bounded batches avoid simultaneous unbounded requests.
 for(const x of original){
  const [detail,js,accounts]=await Promise.all([transport.readInvoicePaymentDetail(x.remotePayment),transport.readJournalHeaders('invoice_payment',x.remotePayment),transport.readAccountsByEntity('treasury',x.treasuryId)]);
  need(matches(payment(detail,inv),x,fields.filter(k=>k!=='paymentJournal')),'REFUND_PAYMENT_DETAIL_HOLD');
  const j=journal(js,x);
  need(same(j.paymentJournal,x.paymentJournal)&&same(j.client,originalClientAccount)&&accounts?.reason==='ACCOUNT_NATIVE_MATCH'&&Array.isArray(accounts.rows)&&accounts.rows.length===1&&same(accounts.rows[0].id,j.treasury)&&String(accounts.rows[0].entity_id)===x.treasuryId&&accounts.rows[0].entity_type==='treasury'&&String(accounts.rows[0].branch_id)==='1'&&String(accounts.rows[0].type)==='1'&&String(accounts.rows[0].journal_cat_id)===String(approvedTreasuryCategory(x.treasuryId))&&String(accounts.rows[0].is_hidden)==='0','REFUND_PAYMENT_ACCOUNT_HOLD');
  out.push({...x,clientAccount:j.client,treasuryAccount:j.treasury});
 }
 return {contract:'FULL_RECEIPT_REVERSAL_V1',remoteInvoice:inv,clientId:String(p.intent.clientId),originalInvoiceJournal:String(f.invoiceJournal),gross:fmt(gross),reversedTotal:fmt(total),uncollected:fmt(gross-total),payments:out};
}
// Positive amounts are the documented request shape; Daftra persists negative
// payments on the refund receipt. Never send a negative amount speculatively.
export function buildReversalPayments(plan,operationId,issueDate){
 need(plan?.contract==='FULL_RECEIPT_REVERSAL_V1'&&id(plan.remoteInvoice)&&id(plan.clientId)&&id(plan.originalInvoiceJournal)&&uuid(operationId)&&date(issueDate)&&Array.isArray(plan.payments)&&plan.payments.length<=40,'REFUND_REVERSAL_PLAN_HOLD');
 need(unique(plan.payments.map(x=>x.remotePayment))&&unique(plan.payments.map(x=>x.paymentJournal)),'REFUND_DUPLICATE_RECEIPT_HOLD');
 const amount=plan.payments.reduce((n,x)=>n+cents(x.amount),0n);
 need(amount===cents(plan.reversedTotal)&&amount+cents(plan.uncollected)===cents(plan.gross),'REFUND_PAYMENT_TOTAL_HOLD');
 return plan.payments.map(x=>{const v=normalizeEvidence(x);need(v.date<=issueDate&&id(x.clientAccount)&&id(x.treasuryAccount)&&!same(x.clientAccount,x.treasuryAccount),'REFUND_PAYMENT_ACCOUNT_HOLD');return {amount:Number(v.amount),payment_method:v.method,treasury_id:Number(v.treasuryId),date:issueDate,transaction_id:'PETATOE-REV-'+operationId+'-'+v.remotePayment};});
}
// Reconcile each negative payment independently with its original payment
// and exactly reversed journal accounts. No unlock or write is performed.
export async function verifyReversalPayments({plan,operationId,issueDate,refund,transport}){
 const wanted=buildReversalPayments(plan,operationId,issueDate),id2=String(refund?.id);
 need(id(id2)&&!same(id2,plan.remoteInvoice)&&same(refund.subscription_id,plan.remoteInvoice)&&same(refund.client_id,plan.clientId)&&String(refund.type)==='6'&&String(refund.branch_id)==='1'&&refund.currency_code==='SAR'&&refund.e_invoice_status==='Valid'&&String(refund.draft)==='0'&&payDate(refund.date)===issueDate&&cents(refund.summary_total)===cents(plan.gross)&&cents(refund.summary_paid)===cents(plan.reversedTotal)&&cents(refund.summary_unpaid)===cents(plan.uncollected),'REFUND_DOCUMENT_HOLD');
 need(!(Array.isArray(refund.InvoicePayment)&&Array.isArray(refund.payment)),'REFUND_PAYMENT_ASSOCIATION_HOLD');
 const raw=refund.InvoicePayment??refund.payment;
 need(Array.isArray(raw)&&raw.length===wanted.length,'REFUND_PAYMENT_COUNT_HOLD');
 const rows=raw.map(x=>payment(x,id2,true));
 need(unique(rows.map(x=>x.remotePayment))&&unique(rows.map(x=>x.reference)),'REFUND_DUPLICATE_RECEIPT_HOLD');
 const proof=[];
 for(let n=0;n<wanted.length;n++){
  const w=wanted[n],source=plan.payments[n],hits=rows.filter(x=>x.reference===w.transaction_id&&x.amount===source.amount&&x.method===source.method&&x.treasuryId===source.treasuryId&&x.date===issueDate);
  need(hits.length===1&&!plan.payments.some(x=>same(x.remotePayment,hits[0].remotePayment)),'REFUND_REVERSAL_BINDING_HOLD');
  const x=hits[0],[d,js]=await Promise.all([transport.readInvoicePaymentDetail(x.remotePayment),transport.readJournalHeaders('invoice_payment',x.remotePayment)]);
  need(matches(payment(d,id2,true),x,fields.filter(k=>k!=='paymentJournal')),'REFUND_PAYMENT_DETAIL_HOLD');
  const j=journal(js,x,true);
  need(same(j.client,source.clientAccount)&&same(j.treasury,source.treasuryAccount)&&!same(j.paymentJournal,plan.originalInvoiceJournal)&&!plan.payments.some(x=>same(x.paymentJournal,j.paymentJournal)),'REFUND_PAYMENT_ACCOUNT_HOLD');
  proof.push({originalPayment:source.remotePayment,originalJournal:source.paymentJournal,reversePayment:x.remotePayment,reverseJournal:j.paymentJournal,reference:x.reference,amount:x.amount,method:x.method,treasuryId:x.treasuryId,date:x.date});
 }
 need(unique(proof.map(x=>x.reverseJournal)),'REFUND_DUPLICATE_JOURNAL_HOLD');
 return {paymentReversalVerified:true,reversedTotal:plan.reversedTotal,payments:proof};
}
