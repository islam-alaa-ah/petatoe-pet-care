import {approvedTreasuryCategory} from './treasury-account-category.mjs';
import {collectionInvoiceNotes,collectionReferenceMatches} from './p10-document-notes.mjs';
// P09.28 collection contract. A receivable is not a payment.
import {verifyMultiMath,unitMatchesPlan} from './multi-service-v2.mjs';
const SCALE=100000000000000n,CENT=SCALE/100n,TOL=100000000n;
const id=x=>['number','string'].includes(typeof x)&&/^[1-9][0-9]{0,14}$/.test(String(x));
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
const day=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2} 00:00:00$/.test(x)?x.slice(0,10):x;
const m=x=>{if(!['number','string'].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,14})?$/.test(String(x)))throw Error('COLLECTION_MONEY');const [a,b='']=String(x).split('.');return BigInt(a)*SCALE+BigInt(b.padEnd(14,'0'));};
// Daftra's allocated line-level header discount can have >14 fractional digits.
 // Round only this derived readback field to the existing 14dp scale, not monetary inputs.
 const allocatedDiscount=x=>{
  if(typeof x!=='string'||!/^\d{1,12}\.\d{15,24}$/.test(x))return m(x);
  const [a,b]=x.split('.');return BigInt(a)*SCALE+BigInt(b.slice(0,14))+(Number(b[14])>=5?1n:0n);
 };
const cents=x=>{const n=m(x);if(n%CENT!==0n)throw Error('COLLECTION_CENTS');return n;};
const round=(x,s)=>(x+s/2n)/s*s,abs=x=>x<0n?-x:x;
const equivalent=(x,exact)=>abs(x-exact)<=TOL||[CENT,SCALE/10000n,SCALE/1000000n].some(step=>x===round(exact,step));
const inverse=x=>(x*100n+57n)/115n;
const zero=x=>x===null||x===''||m(x)===0n;
const amount=x=>Number(x)/Number(SCALE);
const unique=xs=>Array.isArray(xs)&&xs.every(x=>id(x?.id))&&new Set(xs.map(x=>String(x.id))).size===xs.length;
export const collectionMarker=i=>i?.roundingContract==='EXPANDED_COLLECTION_V4';
export function collectionBase(plan){
 const i=plan?.intent;if(!collectionMarker(i))throw Error('COLLECTION_MARKER');
 return {...plan,intent:{...i,roundingContract:'EXPANDED_PAID_EXACT_4DP',gross:i.grossBeforeDiscount,net:i.netBeforeDiscount,vat:i.vatBeforeDiscount,headerDiscount:null}};
}
export function collectionContract(plan){
 const i=plan?.intent,events=plan?.paymentEvents;
 if(plan?.schemaVersion!==2||plan.environment!=='production'||!collectionMarker(i)||i.branchId!=='1'||!['1:2','2:3'].includes(i.sourceId+':'+i.storeId)||i.routeName!==({'1':'VAN A - AXB 2558','2':'VAN B - SXB 6066'})[i.sourceId]||!id(i.clientId)||!day(i.executionDate)||!day(i.issueDate)||i.invoiceDate!==i.issueDate||i.issueDate<i.executionDate||(i.issueDate.slice(0,7)!==i.executionDate.slice(0,7)&&(Object.hasOwn(i,'contractSession')||Date.parse(i.issueDate)-Date.parse(i.executionDate)!==86400000))||!Array.isArray(events)||events.length>20||!verifyMultiMath(collectionBase(plan).intent))throw Error('COLLECTION_PLAN_HOLD');
 const gross=cents(i.gross),net=cents(i.net),vat=cents(i.vat),before=cents(i.grossBeforeDiscount),discount=cents(i.headerDiscount),paid=cents(i.collected),outstanding=cents(i.outstanding);
 if(gross<=0n||net<=0n||vat<=0n||before-discount!==gross||net+vat!==gross||round(inverse(gross),CENT)!==net||round(gross-inverse(gross),CENT)!==vat||paid+outstanding!==gross||i.discountKind!=='fixed_gross_amount')throw Error('COLLECTION_TOTAL_HOLD');
 const ids=new Set(),refs=new Set(),eventIds=new Set();let total=0n;
 for(const e of events){if(!uuid(e.paymentIntentId)||e.reference!=='PETATOE-PAY-'+e.paymentIntentId||!id(e.eventId)||ids.has(e.paymentIntentId)||refs.has(e.reference)||eventIds.has(String(e.eventId))||!day(e.date)||e.date<i.executionDate||e.date>i.issueDate||!((e.method==='cash'&&e.treasuryId==='1')||(['bank','manual_payment_20'].includes(e.method)&&e.treasuryId==='2'))||cents(e.amount)<=0n)throw Error('COLLECTION_EVENT_HOLD');ids.add(e.paymentIntentId);refs.add(e.reference);eventIds.add(String(e.eventId));total+=cents(e.amount);}
 if(total!==paid||total>gross)throw Error('COLLECTION_SUM_HOLD');
 if(Object.hasOwn(i,'contractSession')){collectionInvoiceNotes(i);if(events.length!==0||paid!==0n||outstanding!==gross)throw Error('P10_CONTRACT_CREDIT_ONLY');}
 return {gross,net,vat,before,discount,paid,outstanding,events};
}
export function buildCollectionPayload(snapshot,issueId){
 const p=snapshot?.plan,i=p?.intent,c=collectionContract(p);
 if(!['UNRESERVED_PLAN_PREVIEW','STORED_PLAN_INTEGRITY_PASS'].includes(snapshot?.reason)||! /^[a-f0-9]{64}$/.test(snapshot?.fingerprint??'')||!/^visits:[a-f0-9]{64}$/.test(snapshot?.scopeKey??'')||!uuid(issueId)||p.issueRequestId!==issueId||!uuid(p.requestId)||!uuid(p.anchorVisitId)||! /^[a-f0-9]{64}$/.test(p.snapshotSha256??'')||i.reference!=='PETATOE-'+snapshot.scopeKey.slice(7))throw Error('COLLECTION_SCOPE_HOLD');
 const store=Number(i.storeId),body={Invoice:{client_id:Number(i.clientId),store_id:store,branch_id:1,order_source_id:Number(i.sourceId),currency_code:'SAR',date:i.invoiceDate,issue_date:i.issueDate,po_number:i.reference,notes:collectionInvoiceNotes(i),draft:false,is_offline:true,...(c.discount>0n?{discount_amount:amount(c.discount)}:{})},InvoiceItem:i.lines.map(l=>({product_id:Number(l.productId),quantity:Number(l.quantity),unit_price:Number(l.grossUnit),tax1:1,tax2:null,store_id:store}))};
 if(c.events.length)body.Payment=c.events.map(e=>({amount:Number(e.amount),payment_method:e.method,treasury_id:Number(e.treasuryId),date:e.date,transaction_id:e.reference}));
 return {url:'https://petatoecare.daftra.com/api2/invoices?request_branch_id=1',body,dispatchAllowed:false,remoteEvidenceVerified:false};
}
export function verifyCollectionDocuments(snapshot,inv,listed){
 try{
 const p=snapshot.plan,i=p.intent,c=collectionContract(p);buildCollectionPayload(snapshot,p.issueRequestId);
 if(!same(inv?.id,snapshot.remoteId)||!same(inv.client_id,i.clientId)||!same(inv.branch_id,1)||!same(inv.store_id,i.storeId)||!same(inv.order_source_id,i.sourceId)||inv.currency_code!=='SAR'||String(inv.type)!=='0'||String(inv.draft)!=='0'||inv.deleted_at!==null||inv.po_number!==i.reference||inv.notes!==collectionInvoiceNotes(i)||date(inv.date)!==i.invoiceDate||inv.issue_date!==i.issueDate||!/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(inv.submission_date??'')||inv.submission_date.slice(0,10)<i.issueDate||inv.e_invoice_status!=='Valid'||!/^[A-Za-z0-9/_-]{1,64}$/.test(String(inv.no))||inv.original_date!=null&&date(inv.original_date)!==i.invoiceDate)return null;
 if(m(inv.summary_total)!==c.gross||m(inv.summary_paid)!==c.paid||m(inv.summary_unpaid)!==c.outstanding||!zero(inv.summary_refund)||!zero(inv.summary_credit_note??null)||!zero(inv.discount)||!zero(inv.item_discount_amount??null)||!zero(inv.shipping_amount??null)||!zero(inv.adjustment_value)||!zero(inv.retention_value)||(c.discount===0n?m(inv.summary_discount??0)!==0n:abs(m(inv.summary_discount??0)-c.discount)>SCALE/100000n)||m(inv.discount_amount??0)!==c.discount||!equivalent(m(inv.summary_subtotal),inverse(c.gross)+c.discount))return null;
 const rows=inv.InvoiceItem,taxes=inv.InvoiceTax,t=taxes?.[0];
 if(!unique(rows)||rows.length!==i.lines.length||!Array.isArray(taxes)||taxes.length!==1||!same(t.invoice_id,inv.id)||!same(t.tax_id,1)||String(t.included)!=='1'||m(t.value)!==15n*SCALE||!equivalent(m(t.invoice_value),c.gross-inverse(c.gross)))return null;
 let sumDiscount=0n,sumGross=0n,sumVat=0n;
 for(const l of i.lines){const hits=rows.filter(x=>same(x.product_id,l.productId));if(hits.length!==1)return null;const x=hits[0];if(!unitMatchesPlan(x,l)||!same(x.invoice_id,inv.id)||!same(x.store_id,i.storeId)||String(x.tax1)!=='1'||!(x.tax2===null||String(x.tax2)==='0')||m(x.quantity)!==m(l.quantity)||m(x.unit_price)!==m(l.grossUnit)||!zero(x.discount))return null;
 const d=allocatedDiscount(x.calculated_discount??0),before=m(l.grossUnit)*BigInt(l.quantity);if(d>before||c.discount===0n&&d!==0n)return null;const after=before-d,tax=after-inverse(after);if(!equivalent(m(x.subtotal),after)||!equivalent(m(x.summary_tax1),tax))return null;sumDiscount+=d;sumGross+=after;sumVat+=tax;
 }
 if(abs(sumDiscount-c.discount)>TOL||abs(sumGross-c.gross)>TOL||abs(sumVat-(c.gross-inverse(c.gross)))>TOL)return null;
 // An explicit empty embedded array is required for a deferred invoice.
 const embedded=inv.InvoicePayment;
 if(!unique(embedded)||!unique(listed)||embedded.length!==c.events.length||listed.length!==c.events.length)return null;
 const matches=(x,e)=>same(x.invoice_id,inv.id)&&(x.client_id===null||same(x.client_id,i.clientId))&&same(x.branch_id,1)&&same(x.treasury_id,e.treasuryId)&&x.payment_method===e.method&&x.transaction_id===e.reference&&date(x.date)===e.date&&x.currency_code==='SAR'&&String(x.status)==='1'&&m(x.amount)===m(e.amount);
 const payments=[];
 for(const e of c.events){const a=embedded.filter(x=>matches(x,e)),b=listed.filter(x=>matches(x,e));if(a.length!==1||b.length!==1||!same(a[0].id,b[0].id))return null;payments.push({...e,remotePayment:Number(b[0].id)});}
 return {payments,invoiceId:String(inv.id),invoiceNumber:String(inv.no)};
 }catch{return null;}
}

// P10: native customer-credit settlement is not a PETATOE payment event.
// Keep original invoice terms and independent native payment evidence separate.
// No claim about the credit source and no authority to reverse credit.
export async function verifyContractCreditReadback(snapshot,inv,listed,ports){
 try{
  const p=snapshot.plan,i=p.intent,c=collectionContract(p);
  if(!i.contractSession||c.events.length!==0||c.paid!==0n||!unique(listed)||!unique(inv?.InvoicePayment))return null;
  const paid=cents(inv.summary_paid),unpaid=cents(inv.summary_unpaid);
  if(paid<=0n||paid+unpaid!==c.gross||paid>c.gross)return null;
  const projected={...inv,summary_paid:i.collected,summary_unpaid:i.outstanding,InvoicePayment:[]};
  const doc=verifyCollectionDocuments(snapshot,projected,[]);if(!doc)return null;
  const shape=x=>id(x?.id)&&same(x.invoice_id,inv.id)&&(x.client_id===null||same(x.client_id,i.clientId))&&same(x.branch_id,1)&&x.currency_code==='SAR'&&String(x.status)==='1'&&x.payment_method==='client_credit'&&(x.treasury_id===null||['0','1'].includes(String(x.treasury_id)))&&day(date(x.date))&&date(x.date)>=i.invoiceDate&&date(x.date)<=new Date(Date.now()+10800000).toISOString().slice(0,10)&&cents(x.amount)>0n;
  const equal=(a,b)=>shape(a)&&shape(b)&&same(a.id,b.id)&&String(a.client_id)===String(b.client_id)&&String(a.treasury_id)===String(b.treasury_id)&&date(a.date)===date(b.date)&&cents(a.amount)===cents(b.amount)&&(a.transaction_id??null)===(b.transaction_id??null);
  const all=await ports.creditPayments(i.clientId);
  if(!unique(all)||all.length>1000)return null;
  const rows=all.filter(x=>same(x.invoice_id,inv.id));
  if(rows.length<1||rows.length>20||!rows.every(shape)||rows.reduce((s,x)=>s+cents(x.amount),0n)!==paid)return null;
  if(![listed,inv.InvoicePayment].every(group=>group.every(x=>rows.some(y=>equal(x,y)))))return null;
  for(const row of rows){
   const [detail,journals]=await Promise.all([ports.paymentDetail(row.id),ports.journals('invoice_payment',row.id)]);
   if(!equal(row,detail)||!Array.isArray(journals)||journals.length!==0)return null;
  }
  const fmt=n=>{const v=n/CENT;return String(v/100n)+'.'+String(v%100n).padStart(2,'0')};
  return {...doc,contractCreditObservation:{paid:fmt(paid),unpaid:fmt(unpaid),paymentIds:rows.map(x=>String(x.id)).sort(),sourceAttributionVerified:false,cashReceiptCreated:false}};
 }catch{return null;}
}

export function collectionAccountSpecs(plan){
 collectionContract(plan);
 return [['sales','0',0,69,'sales'],['income_tax','1',0,72,'vat'],['client',plan.intent.clientId,1,31,'client'],...[...new Set(plan.paymentEvents.map(e=>e.treasuryId))].sort().map(t=>['treasury',t,1,approvedTreasuryCategory(t),t])];
}
export function collectionAccountIdentities(plan,groups){
 try{
 const specs=collectionAccountSpecs(plan),out={treasuries:{}},all=[];
 if(!Array.isArray(groups)||groups.length!==specs.length)return null;
 for(let n=0;n<specs.length;n++){const [entity,entityId,type,cat,k]=specs[n],g=groups[n],x=g?.rows?.[0];if(g?.reason!=='ACCOUNT_NATIVE_MATCH'||g.rows.length!==1||!id(x?.id)||x.entity_type!==entity||String(x.entity_id)!==entityId||String(x.type)!==String(type)||String(x.journal_cat_id)!==String(cat)||String(x.branch_id)!=='1'||String(x.is_hidden)!=='0'||x.disabled!=null&&String(x.disabled)!=='0')return null;
 if(entity==='treasury')out.treasuries[k]=String(x.id);else out[k]=String(x.id);all.push(String(x.id));}
 return new Set(all).size===all.length?out:null;
 }catch{return null;}
}
function collectionJournalChecker(){
 const seen=new Set();
 const check=(j,type,entity,when,total,rules)=>{
  const rows=j.journal_transaction??j.JournalTransaction;if(Array.isArray(j.journal_transaction)&&Array.isArray(j.JournalTransaction)||!unique(rows)||rows.length!==rules.length||j.entity_type!==type||!same(j.entity_id,entity)||!same(j.branch_id,1)||j.date!==when||j.currency_code!=='SAR'||String(j.is_automatic)!=='1'||String(j.draft)!=='0'||m(j.currency_rate)!==SCALE||!['total_debit','total_credit','currency_debit','currency_credit'].every(k=>abs(m(j[k])-total)<=TOL))return false;
  let dr=0n,cr=0n;for(const [sub,acc,d,c] of rules){const a=rows.filter(x=>x.subkey===sub);if(a.length!==1)return false;const x=a[0],debit=m(x.debit),credit=m(x.credit);if(seen.has(String(x.id))||!same(x.journal_id,j.id)||!same(x.journal_account_id,acc)||x.currency_code!=='SAR'||m(x.currency_rate)!==SCALE||debit!==m(x.currency_debit)||credit!==m(x.currency_credit)||(d===0n?debit!==0n:!equivalent(debit,d))||(c===0n?credit!==0n:!equivalent(credit,c)))return false;seen.add(String(x.id));dr+=debit;cr+=credit;}
  return abs(dr-cr)<=TOL&&abs(dr-total)<=TOL;
 };
 return check;
}
export function verifyCollectionJournals(plan,doc,accounts,ij,pjs){
 try{
 const i=plan.intent,c=collectionContract(plan);
 const treasuries=[...new Set(c.events.map(e=>e.treasuryId))],accountIds=[accounts?.sales,accounts?.vat,accounts?.client,...treasuries.map(t=>accounts?.treasuries?.[t])];
 if(!accounts||!accountIds.every(id)||new Set(accountIds.map(String)).size!==accountIds.length||!unique([ij,...pjs])||pjs.length!==c.events.length||doc.payments.length!==c.events.length)return null;
 const check=collectionJournalChecker();
 const n=inverse(c.gross),v=c.gross-n;if(!check(ij,'invoice',doc.invoiceId,i.invoiceDate,c.gross,[['client',accounts.client,c.gross,0n],['sales',accounts.sales,0n,n],['1-VAT',accounts.vat,0n,v]]))return null;
 const payments=[];for(let k=0;k<c.events.length;k++){const e=doc.payments[k],a=c.events[k],total=m(a.amount);if(e.paymentIntentId!==a.paymentIntentId||e.reference!==a.reference||e.amount!==a.amount||!id(e.remotePayment)||!check(pjs[k],'invoice_payment',e.remotePayment,a.date,total,[['treasury',accounts.treasuries[a.treasuryId],total,0n],['client',accounts.client,0n,total]]))return null;payments.push({...e,paymentJournal:Number(pjs[k].id)});}
 return {invoiceJournal:Number(ij.id),payments};
 }catch{return null;}
}


 // Subsequent receipts are not part of the frozen issue plan. Read and reconcile
 // them independently; never manufacture a CRM collection event or approve a write.
 const exactMoney=n=>{const v=n/CENT;return (v/100n).toString()+'.'+(v%100n).toString().padStart(2,'0');};
 const paymentShape=(x,i,remote)=>id(x?.id)&&same(x.invoice_id,remote)&&(x.client_id===null||same(x.client_id,i.clientId))&&same(x.branch_id,1)&&x.currency_code==='SAR'&&String(x.status)==='1'&&((x.payment_method==='cash'&&same(x.treasury_id,1))||(['bank','manual_payment_20'].includes(x.payment_method)&&same(x.treasury_id,2)))&&day(date(x.date))&&date(x.date)>=i.invoiceDate&&date(x.date)<=new Date(Date.now()+10800000).toISOString().slice(0,10)&&Object.hasOwn(x,'transaction_id')&&(x.transaction_id===null||typeof x.transaction_id==='string'&&x.transaction_id.length<=512)&&cents(x.amount)>0n;
 const samePayment=(a,b)=>same(a?.id,b?.id)&&same(a.invoice_id,b.invoice_id)&&(a.client_id===null?b.client_id===null:same(a.client_id,b.client_id))&&same(a.branch_id,b.branch_id)&&same(a.treasury_id,b.treasury_id)&&a.payment_method===b.payment_method&&date(a.date)===date(b.date)&&a.currency_code===b.currency_code&&String(a.status)===String(b.status)&&a.transaction_id===b.transaction_id&&cents(a.amount)===cents(b.amount);
 async function auditLaterCollections(scope,transport,{documents,refs,groups,linked,invoice,pays,ex}){
  const fail=reason=>({result:{reason,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,financialPostingVerified:false,linkedDocumentsVerified:false},documents:null});
  const s=scope.snapshot,p=s.plan,i=p.intent,f=scope.finalization,c=f.collection;
  if(!unique(pays)||pays.length>40||!unique(invoice.InvoicePayment)||invoice.InvoicePayment.length!==pays.length||!unique(refs.payments)||refs.payments.length!==ex.events.length||!Array.isArray(linked.refunds)||!Array.isArray(linked.credits)||[...linked.refunds,...linked.credits].some(x=>String(x.source_id)===String(s.remoteId)||String(x.subscription_id)===String(s.remoteId)))return fail('LATER_COLLECTION_REVIEW_HOLD');
  const oldIds=c.payments.map(x=>String(x.remotePayment));if(oldIds.some(x=>!id(x))||new Set(oldIds).size!==oldIds.length)return fail('LATER_COLLECTION_REVIEW_HOLD');
  const original=pays.filter(x=>oldIds.includes(String(x.id))),later=pays.filter(x=>!oldIds.includes(String(x.id)));
  if(original.length!==oldIds.length||later.length<1||later.length>20||!original.every(x=>refs.payments.some(y=>samePayment(x,y)))||!pays.every(x=>invoice.InvoicePayment.some(y=>samePayment(x,y))))return fail('LATER_COLLECTION_REVIEW_HOLD');
  if(!later.every(x=>paymentShape(x,i,s.remoteId)))return fail('LATER_COLLECTION_REVIEW_HOLD');
  const refsSeen=pays.map(x=>x.transaction_id).filter(x=>typeof x==='string'&&x.length>0);if(new Set(refsSeen).size!==refsSeen.length)return fail('LATER_COLLECTION_REVIEW_HOLD');
  const extra=later.reduce((n,x)=>n+cents(x.amount),0n),paid=ex.paid+extra;if(paid>ex.gross||cents(invoice.summary_paid)!==paid||cents(invoice.summary_unpaid)!==ex.gross-paid)return fail('LATER_COLLECTION_TOTAL_HOLD');
  // Projection is only for comparing immutable invoice terms and original receipts.
  const projected={...invoice,summary_paid:exactMoney(ex.paid),summary_unpaid:exactMoney(ex.outstanding),InvoicePayment:invoice.InvoicePayment.filter(x=>oldIds.includes(String(x.id)))};
  const originalDoc=verifyCollectionDocuments(s,projected,original),accounts=collectionAccountIdentities(p,groups);
  if(!originalDoc||!accounts)return fail('LATER_COLLECTION_REVIEW_HOLD');
  for(const tid of [...new Set(later.map(x=>String(x.treasury_id)))])if(!accounts.treasuries[tid]){
   const g=await transport.readAccountsByEntity('treasury',tid),x=g?.rows?.[0];if(g?.reason!=='ACCOUNT_NATIVE_MATCH'||g.rows.length!==1||!id(x?.id)||x.entity_type!=='treasury'||String(x.entity_id)!==tid||String(x.type)!=='1'||String(x.journal_cat_id)!==String(approvedTreasuryCategory(tid))||String(x.branch_id)!=='1'||String(x.is_hidden)!=='0'||x.disabled!=null&&String(x.disabled)!=='0')return fail('LATER_COLLECTION_ACCOUNT_HOLD');
   accounts.treasuries[tid]=String(x.id);
  }
  const accountIds=[accounts.sales,accounts.vat,accounts.client,...Object.values(accounts.treasuries)];if(!accountIds.every(id)||new Set(accountIds).size!==accountIds.length)return fail('LATER_COLLECTION_ACCOUNT_HOLD');
  const [ijs,...originalJournals]=await Promise.all([transport.readJournalHeaders('invoice',s.remoteId),...originalDoc.payments.map(x=>transport.readJournalHeaders('invoice_payment',x.remotePayment))]);
  if(ijs.length!==1||originalJournals.some(x=>x.length!==1))return fail('LATER_COLLECTION_JOURNAL_HOLD');
  const proof=verifyCollectionJournals(p,originalDoc,accounts,ijs[0],originalJournals.map(x=>x[0]));
  if(!proof||!same(proof.invoiceJournal,f.invoiceJournal)||proof.payments.some((a,n)=>{const b=c.payments[n];return !b||Object.keys(a).length!==Object.keys(b).length||Object.keys(a).some(k=>a[k]!==b[k]);}))return fail('LATER_COLLECTION_JOURNAL_HOLD');
  const journals=[ijs[0],...originalJournals.map(x=>x[0])],check=collectionJournalChecker(),laterProofs=[];
  for(const row of later){const [detail,js]=await Promise.all([transport.readInvoicePaymentDetail(row.id),transport.readJournalHeaders('invoice_payment',row.id)]);if(!paymentShape(detail,i,s.remoteId)||!samePayment(row,detail)||js.length!==1||!check(js[0],'invoice_payment',row.id,date(row.date),cents(row.amount),[['treasury',accounts.treasuries[String(row.treasury_id)],cents(row.amount),0n],['client',accounts.client,0n,cents(row.amount)]]))return fail('LATER_COLLECTION_JOURNAL_HOLD');journals.push(js[0]);laterProofs.push({remotePayment:String(row.id),paymentJournal:String(js[0].id),reference:row.transaction_id,date:date(row.date),method:row.payment_method,treasuryId:String(row.treasury_id),amount:exactMoney(cents(row.amount))});}
  if(!unique(journals)||!unique(journals.flatMap(j=>j.journal_transaction??j.JournalTransaction)))return fail('LATER_COLLECTION_JOURNAL_HOLD');
  return {documents,laterProofs,result:{reason:'LATER_COLLECTION_REMOTE_MATCH',writeAttempts:0,dispatchAllowed:false,retryAllowed:false,financialPostingVerified:false,linkedDocumentsVerified:false,invoiceContentMatch:true,paymentContentMatch:false,electronicStatusValid:true,taxDetailMatch:true,journalArithmeticMatch:true,invoiceListMatch:true,paymentListMatch:true,journalHeaderMatch:true,referenceSearchMatch:true,accountMappingVerified:true,accountJournalMatch:true,linkedVisibleComplete:true,linkedCandidateCount:0,transportReviewReason:'TRANSPORT_READBACK_MATCH',extendedReviewReason:'ACCOUNT_JOURNAL_MATCH',accountNativeReason:'ACCOUNT_NATIVE_MATCH',laterCollectionRemoteVerified:true,localReceiptBindingVerified:false,laterPaymentCount:later.length,laterCollected:exactMoney(extra),remoteOutstanding:exactMoney(ex.gross-paid)}};
 }

export async function auditCollectionScope(scope,transport){
 const fail=reason=>({result:{reason,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,financialPostingVerified:false,linkedDocumentsVerified:false},documents:null});
 try{
 const s=scope?.snapshot,p=s?.plan,f=scope?.finalization,c=f?.collection,i=p?.intent;
 if(scope?.reason!=='AUDIT_SCOPE_READY'||s?.ledgerState!=='complete'||!collectionMarker(i)||!same(s.remoteId,f?.remoteInvoice)||!c||f.remotePayment!==null||f.paymentJournal!==null)return fail('AUDIT_SCOPE_HOLD');
 const ex=collectionContract(p);
 if(m(c.gross)!==ex.gross||m(c.collected)!==ex.paid||m(c.outstanding)!==ex.outstanding||c.paymentCount!==ex.events.length||!Array.isArray(c.payments)||c.payments.length!==ex.events.length)return fail('AUDIT_SCOPE_HOLD');
 const [documents,refs,groups,linked]=await Promise.all([transport.readDocuments(i,p.paymentEvents),transport.readReferenceDocuments(p),Promise.all(collectionAccountSpecs(p).map(([k,id])=>transport.readAccountsByEntity(k,id))),transport.readLinkedDocuments(i)]);
 const hits=documents.invoices.filter(x=>same(x.id,s.remoteId)||collectionReferenceMatches(x,i.reference)),pays=documents.payments.filter(x=>same(x.invoice_id,s.remoteId));
 if(hits.length!==1||refs.invoices.length!==1||!same(refs.invoices[0].id,s.remoteId))return fail('LIST_DOCUMENT_SCOPE_HOLD');
 const nativeCredit=Boolean(i.contractSession)&&Number(hits[0].summary_paid)>0;
 if(!i.contractSession&&pays.length>ex.events.length)return await auditLaterCollections(scope,transport,{documents,refs,groups,linked,invoice:hits[0],pays,ex});
 if(nativeCredit?refs.payments.length!==0:refs.payments.length!==pays.length||!pays.every(x=>refs.payments.some(r=>same(r.id,x.id))))return fail('LIST_DOCUMENT_SCOPE_HOLD');
 if(nativeCredit&&(!Array.isArray(linked.refunds)||!Array.isArray(linked.credits)||[...linked.refunds,...linked.credits].some(x=>String(x.source_id)===String(s.remoteId)||String(x.subscription_id)===String(s.remoteId))))return fail('P10_NATIVE_CREDIT_LINK_HOLD');
 const doc=nativeCredit?await verifyContractCreditReadback(s,hits[0],pays,{creditPayments:id=>transport.readClientCreditPayments(id),paymentDetail:id=>transport.readInvoicePaymentDetail(id),journals:(k,id)=>transport.readJournalHeaders(k,id)}):verifyCollectionDocuments(s,hits[0],pays);
 const accounts=collectionAccountIdentities(p,groups);if(!doc||!accounts)return fail('DOCUMENT_SCHEMA_HOLD');
 const [ijs,...pjs]=await Promise.all([transport.readJournalHeaders('invoice',s.remoteId),...doc.payments.map(x=>transport.readJournalHeaders('invoice_payment',x.remotePayment))]);
 if(ijs.length!==1||pjs.some(x=>x.length!==1))return fail('JOURNAL_BINDING_HOLD');
 const proof=verifyCollectionJournals(p,doc,accounts,ijs[0],pjs.map(x=>x[0]));
 if(!proof||!same(proof.invoiceJournal,f.invoiceJournal)||proof.payments.some((a,n)=>{const b=c.payments[n];return !b||Object.keys(a).length!==Object.keys(b).length||Object.keys(a).some(k=>a[k]!==b[k]);}))return fail('JOURNAL_BINDING_HOLD');
 const candidates=[...(linked.refunds??[]),...(linked.credits??[])].filter(x=>String(x.source_id)===String(s.remoteId)||String(x.subscription_id)===String(s.remoteId));
 const linkedComplete=Array.isArray(linked.refunds)&&Array.isArray(linked.credits);
 return {documents,result:{reason:'JOURNAL_STRUCTURE_MATCH',...(doc.contractCreditObservation?{contractCreditObservation:doc.contractCreditObservation}:{}),writeAttempts:0,dispatchAllowed:false,retryAllowed:false,financialPostingVerified:false,linkedDocumentsVerified:false,invoiceContentMatch:true,paymentContentMatch:true,electronicStatusValid:true,taxDetailMatch:true,journalArithmeticMatch:true,invoiceListMatch:true,paymentListMatch:true,journalHeaderMatch:true,referenceSearchMatch:true,accountMappingVerified:true,accountJournalMatch:true,linkedVisibleComplete:linkedComplete,linkedCandidateCount:linkedComplete?candidates.length:null,transportReviewReason:'TRANSPORT_READBACK_MATCH',extendedReviewReason:'ACCOUNT_JOURNAL_MATCH',accountNativeReason:'ACCOUNT_NATIVE_MATCH'}};
 }catch{return fail('REMOTE_LIST_READ_HOLD');}
}
