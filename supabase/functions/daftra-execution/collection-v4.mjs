// P09.28 collection contract. A receivable is not a payment.
import {verifyMultiMath,unitMatchesPlan} from './multi-service-v2.mjs';
const SCALE=100000000000000n,CENT=SCALE/100n,TOL=100000000n;
const id=x=>['number','string'].includes(typeof x)&&/^[1-9][0-9]{0,14}$/.test(String(x));
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
const day=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2} 00:00:00$/.test(x)?x.slice(0,10):x;
const m=x=>{if(!['number','string'].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,14})?$/.test(String(x)))throw Error('COLLECTION_MONEY');const [a,b='']=String(x).split('.');return BigInt(a)*SCALE+BigInt(b.padEnd(14,'0'));};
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
 if(plan?.schemaVersion!==2||plan.environment!=='production'||!collectionMarker(i)||i.branchId!=='1'||!['1:2','2:3'].includes(i.sourceId+':'+i.storeId)||i.routeName!==({'1':'VAN A - AXB 2558','2':'VAN B - SXB 6066'})[i.sourceId]||!id(i.clientId)||!day(i.executionDate)||!day(i.issueDate)||i.invoiceDate!==i.issueDate||i.issueDate<i.executionDate||i.issueDate.slice(0,7)!==i.executionDate.slice(0,7)||!Array.isArray(events)||events.length>20||!verifyMultiMath(collectionBase(plan).intent))throw Error('COLLECTION_PLAN_HOLD');
 const gross=cents(i.gross),net=cents(i.net),vat=cents(i.vat),before=cents(i.grossBeforeDiscount),discount=cents(i.headerDiscount),paid=cents(i.collected),outstanding=cents(i.outstanding);
 if(gross<=0n||net<=0n||vat<=0n||before-discount!==gross||net+vat!==gross||round(inverse(gross),CENT)!==net||round(net*15n/100n,CENT)!==vat||paid+outstanding!==gross||i.discountKind!=='fixed_gross_amount')throw Error('COLLECTION_TOTAL_HOLD');
 const ids=new Set(),refs=new Set(),eventIds=new Set();let total=0n;
 for(const e of events){if(!uuid(e.paymentIntentId)||e.reference!=='PETATOE-PAY-'+e.paymentIntentId||!id(e.eventId)||ids.has(e.paymentIntentId)||refs.has(e.reference)||eventIds.has(String(e.eventId))||!day(e.date)||e.date<i.executionDate||e.date>i.issueDate||!((e.method==='cash'&&e.treasuryId==='1')||(['bank','manual_payment_20'].includes(e.method)&&e.treasuryId==='2'))||cents(e.amount)<=0n)throw Error('COLLECTION_EVENT_HOLD');ids.add(e.paymentIntentId);refs.add(e.reference);eventIds.add(String(e.eventId));total+=cents(e.amount);}
 if(total!==paid||total>gross)throw Error('COLLECTION_SUM_HOLD');
 return {gross,net,vat,before,discount,paid,outstanding,events};
}
export function buildCollectionPayload(snapshot,issueId){
 const p=snapshot?.plan,i=p?.intent,c=collectionContract(p);
 if(!['UNRESERVED_PLAN_PREVIEW','STORED_PLAN_INTEGRITY_PASS'].includes(snapshot?.reason)||! /^[a-f0-9]{64}$/.test(snapshot?.fingerprint??'')||!/^visits:[a-f0-9]{64}$/.test(snapshot?.scopeKey??'')||!uuid(issueId)||p.issueRequestId!==issueId||!uuid(p.requestId)||!uuid(p.anchorVisitId)||! /^[a-f0-9]{64}$/.test(p.snapshotSha256??'')||i.reference!=='PETATOE-'+snapshot.scopeKey.slice(7))throw Error('COLLECTION_SCOPE_HOLD');
 const store=Number(i.storeId),body={Invoice:{client_id:Number(i.clientId),store_id:store,branch_id:1,order_source_id:Number(i.sourceId),currency_code:'SAR',date:i.invoiceDate,issue_date:i.issueDate,po_number:i.reference,notes:i.reference,draft:false,is_offline:true,...(c.discount>0n?{discount_amount:amount(c.discount)}:{})},InvoiceItem:i.lines.map(l=>({product_id:Number(l.productId),quantity:Number(l.quantity),unit_price:Number(l.grossUnit),tax1:1,tax2:null,store_id:store}))};
 if(c.events.length)body.Payment=c.events.map(e=>({amount:Number(e.amount),payment_method:e.method,treasury_id:Number(e.treasuryId),date:e.date,transaction_id:e.reference}));
 return {url:'https://petatoecare.daftra.com/api2/invoices?request_branch_id=1',body,dispatchAllowed:false,remoteEvidenceVerified:false};
}
export function verifyCollectionDocuments(snapshot,inv,listed){
 try{
 const p=snapshot.plan,i=p.intent,c=collectionContract(p);buildCollectionPayload(snapshot,p.issueRequestId);
 if(!same(inv?.id,snapshot.remoteId)||!same(inv.client_id,i.clientId)||!same(inv.branch_id,1)||!same(inv.store_id,i.storeId)||!same(inv.order_source_id,i.sourceId)||inv.currency_code!=='SAR'||String(inv.type)!=='0'||String(inv.draft)!=='0'||inv.deleted_at!==null||inv.po_number!==i.reference||inv.notes!==i.reference||date(inv.date)!==i.invoiceDate||inv.issue_date!==i.issueDate||!/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(inv.submission_date??'')||inv.submission_date.slice(0,10)<i.issueDate||inv.e_invoice_status!=='Valid'||!/^[A-Za-z0-9/_-]{1,64}$/.test(String(inv.no))||inv.original_date!=null&&date(inv.original_date)!==i.invoiceDate)return null;
 if(m(inv.summary_total)!==c.gross||m(inv.summary_paid)!==c.paid||m(inv.summary_unpaid)!==c.outstanding||!zero(inv.summary_refund)||!zero(inv.summary_credit_note??null)||!zero(inv.discount)||!zero(inv.item_discount_amount??null)||!zero(inv.shipping_amount??null)||!zero(inv.adjustment_value)||!zero(inv.retention_value)||m(inv.summary_discount??0)!==c.discount||m(inv.discount_amount??0)!==c.discount||!equivalent(m(inv.summary_subtotal),inverse(c.gross)+c.discount))return null;
 const rows=inv.InvoiceItem,taxes=inv.InvoiceTax,t=taxes?.[0];
 if(!unique(rows)||rows.length!==i.lines.length||!Array.isArray(taxes)||taxes.length!==1||!same(t.invoice_id,inv.id)||!same(t.tax_id,1)||String(t.included)!=='1'||m(t.value)!==15n*SCALE||!equivalent(m(t.invoice_value),c.gross-inverse(c.gross)))return null;
 let sumDiscount=0n,sumGross=0n,sumVat=0n;
 for(const l of i.lines){const hits=rows.filter(x=>same(x.product_id,l.productId));if(hits.length!==1)return null;const x=hits[0];if(!unitMatchesPlan(x,l)||!same(x.invoice_id,inv.id)||!same(x.store_id,i.storeId)||String(x.tax1)!=='1'||!(x.tax2===null||String(x.tax2)==='0')||m(x.quantity)!==m(l.quantity)||m(x.unit_price)!==m(l.grossUnit)||!zero(x.discount))return null;
 const d=m(x.calculated_discount??0),before=m(l.grossUnit)*BigInt(l.quantity);if(d>before||c.discount===0n&&d!==0n)return null;const after=before-d,tax=after-inverse(after);if(!equivalent(m(x.subtotal),after)||!equivalent(m(x.summary_tax1),tax))return null;sumDiscount+=d;sumGross+=after;sumVat+=tax;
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
export function collectionAccountSpecs(plan){
 collectionContract(plan);
 return [['sales','0',0,69,'sales'],['income_tax','1',0,72,'vat'],['client',plan.intent.clientId,1,31,'client'],...[...new Set(plan.paymentEvents.map(e=>e.treasuryId))].sort().map(t=>['treasury',t,1,36,t])];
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
export function verifyCollectionJournals(plan,doc,accounts,ij,pjs){
 try{
 const i=plan.intent,c=collectionContract(plan);
 const treasuries=[...new Set(c.events.map(e=>e.treasuryId))],accountIds=[accounts?.sales,accounts?.vat,accounts?.client,...treasuries.map(t=>accounts?.treasuries?.[t])];
 if(!accounts||!accountIds.every(id)||new Set(accountIds.map(String)).size!==accountIds.length||!unique([ij,...pjs])||pjs.length!==c.events.length||doc.payments.length!==c.events.length)return null;
 const seen=new Set();
 const check=(j,type,entity,when,total,rules)=>{
  const rows=j.journal_transaction??j.JournalTransaction;if(Array.isArray(j.journal_transaction)&&Array.isArray(j.JournalTransaction)||!unique(rows)||rows.length!==rules.length||j.entity_type!==type||!same(j.entity_id,entity)||!same(j.branch_id,1)||j.date!==when||j.currency_code!=='SAR'||String(j.is_automatic)!=='1'||String(j.draft)!=='0'||m(j.currency_rate)!==SCALE||!['total_debit','total_credit','currency_debit','currency_credit'].every(k=>abs(m(j[k])-total)<=TOL))return false;
  let dr=0n,cr=0n;for(const [sub,acc,d,c] of rules){const a=rows.filter(x=>x.subkey===sub);if(a.length!==1)return false;const x=a[0],debit=m(x.debit),credit=m(x.credit);if(seen.has(String(x.id))||!same(x.journal_id,j.id)||!same(x.journal_account_id,acc)||x.currency_code!=='SAR'||m(x.currency_rate)!==SCALE||debit!==m(x.currency_debit)||credit!==m(x.currency_credit)||(d===0n?debit!==0n:!equivalent(debit,d))||(c===0n?credit!==0n:!equivalent(credit,c)))return false;seen.add(String(x.id));dr+=debit;cr+=credit;}
  return abs(dr-cr)<=TOL&&abs(dr-total)<=TOL;
 };
 const n=inverse(c.gross),v=c.gross-n;if(!check(ij,'invoice',doc.invoiceId,i.invoiceDate,c.gross,[['client',accounts.client,c.gross,0n],['sales',accounts.sales,0n,n],['1-VAT',accounts.vat,0n,v]]))return null;
 const payments=[];for(let k=0;k<c.events.length;k++){const e=doc.payments[k],a=c.events[k],total=m(a.amount);if(e.paymentIntentId!==a.paymentIntentId||e.reference!==a.reference||e.amount!==a.amount||!id(e.remotePayment)||!check(pjs[k],'invoice_payment',e.remotePayment,a.date,total,[['treasury',accounts.treasuries[a.treasuryId],total,0n],['client',accounts.client,0n,total]]))return null;payments.push({...e,paymentJournal:Number(pjs[k].id)});}
 return {invoiceJournal:Number(ij.id),payments};
 }catch{return null;}
}

export async function auditCollectionScope(scope,transport){
 const fail=reason=>({result:{reason,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,financialPostingVerified:false,linkedDocumentsVerified:false},documents:null});
 try{
 const s=scope?.snapshot,p=s?.plan,f=scope?.finalization,c=f?.collection,i=p?.intent;
 if(scope?.reason!=='AUDIT_SCOPE_READY'||s?.ledgerState!=='complete'||!collectionMarker(i)||!same(s.remoteId,f?.remoteInvoice)||!c||f.remotePayment!==null||f.paymentJournal!==null)return fail('AUDIT_SCOPE_HOLD');
 const ex=collectionContract(p);
 if(m(c.gross)!==ex.gross||m(c.collected)!==ex.paid||m(c.outstanding)!==ex.outstanding||c.paymentCount!==ex.events.length||!Array.isArray(c.payments)||c.payments.length!==ex.events.length)return fail('AUDIT_SCOPE_HOLD');
 const [documents,refs,groups,linked]=await Promise.all([transport.readDocuments(i,p.paymentEvents),transport.readReferenceDocuments(p),Promise.all(collectionAccountSpecs(p).map(([k,id])=>transport.readAccountsByEntity(k,id))),transport.readLinkedDocuments(i)]);
 const hits=documents.invoices.filter(x=>same(x.id,s.remoteId)||x.po_number===i.reference||x.notes===i.reference),pays=documents.payments.filter(x=>same(x.invoice_id,s.remoteId));
 if(hits.length!==1||refs.invoices.length!==1||!same(refs.invoices[0].id,s.remoteId)||refs.payments.length!==pays.length||!pays.every(x=>refs.payments.some(r=>same(r.id,x.id))))return fail('LIST_DOCUMENT_SCOPE_HOLD');
 const doc=verifyCollectionDocuments(s,hits[0],pays),accounts=collectionAccountIdentities(p,groups);if(!doc||!accounts)return fail('DOCUMENT_SCHEMA_HOLD');
 const [ijs,...pjs]=await Promise.all([transport.readJournalHeaders('invoice',s.remoteId),...doc.payments.map(x=>transport.readJournalHeaders('invoice_payment',x.remotePayment))]);
 if(ijs.length!==1||pjs.some(x=>x.length!==1))return fail('JOURNAL_BINDING_HOLD');
 const proof=verifyCollectionJournals(p,doc,accounts,ijs[0],pjs.map(x=>x[0]));
 if(!proof||!same(proof.invoiceJournal,f.invoiceJournal)||proof.payments.some((a,n)=>{const b=c.payments[n];return !b||Object.keys(a).length!==Object.keys(b).length||Object.keys(a).some(k=>a[k]!==b[k]);}))return fail('JOURNAL_BINDING_HOLD');
 const candidates=[...(linked.refunds??[]),...(linked.credits??[])].filter(x=>String(x.source_id)===String(s.remoteId)||String(x.subscription_id)===String(s.remoteId));
 const linkedComplete=Array.isArray(linked.refunds)&&Array.isArray(linked.credits);
 return {documents,result:{reason:'JOURNAL_STRUCTURE_MATCH',writeAttempts:0,dispatchAllowed:false,retryAllowed:false,financialPostingVerified:false,linkedDocumentsVerified:false,invoiceContentMatch:true,paymentContentMatch:true,electronicStatusValid:true,taxDetailMatch:true,journalArithmeticMatch:true,invoiceListMatch:true,paymentListMatch:true,journalHeaderMatch:true,referenceSearchMatch:true,accountMappingVerified:true,accountJournalMatch:true,linkedVisibleComplete:linkedComplete,linkedCandidateCount:linkedComplete?candidates.length:null,transportReviewReason:'TRANSPORT_READBACK_MATCH',extendedReviewReason:'ACCOUNT_JOURNAL_MATCH',accountNativeReason:'ACCOUNT_NATIVE_MATCH'}};
 }catch{return fail('REMOTE_LIST_READ_HOLD');}
}
