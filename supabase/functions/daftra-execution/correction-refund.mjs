// P09.29D2: canonical internal claim -> documented Daftra wire envelope.
// Independent original/refund financial proof, no implicit refund or unlock.
import {cents,validScope,linked} from './refund-review.mjs';
import {refundLineData,refundJournal} from './refund-execution.mjs';
import {buildReversalPayments,verifyReversalPayments} from './payment-reversal.mjs';
import {operationCoverage} from './general-execution.mjs';
import {canonicalLinkedRows} from './historical-linked-coverage.mjs';
const need=(v,r)=>{if(!v)throw Error(r);};
const id=x=>['number','string'].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const day=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const today=()=>new Date(Date.now()+10800000).toISOString().slice(0,10);
const canonical=x=>JSON.stringify(x,(_,v)=>v&&typeof v==='object'&&!Array.isArray(v)?Object.fromEntries(Object.keys(v).sort().map(k=>[k,v[k]])):v);
const eq=(a,b)=>canonical(a)===canonical(b);
const zero=x=>x==null||/^0+(?:\.0+)?$/.test(String(x));
const money=(a,b)=>cents(a)===cents(b);
const actualDate=(r,d)=>r?.date===d||r?.original_date===d&&r?.date===d.split('-').reverse().join('/');
function lines(p){
 const i=p?.intent,l=i?.lines;
 need(Array.isArray(l)&&l.length>=1&&l.length<=20&&String(i.branchId)==='1'&&['2','3'].includes(String(i.storeId))&&['1','2'].includes(String(i.sourceId)),'REFUND_SERVICE_SCOPE_HOLD');
 const legacy=p.schemaVersion===1&&l.length===1&&String(l[0].productId)==='247'&&String(l[0].quantity)==='1'&&!Object.hasOwn(l[0],'stock');
 need(new Set(l.map(x=>String(x.productId))).size===l.length&&l.every(x=>id(x.productId)&&String(x.taxId)==='1'&&(legacy||x.stock===false)&&/^[1-9]\d{0,5}$/.test(String(x.quantity))&&/^\d{1,12}(?:\.\d{1,4})?$/.test(String(x.grossUnit))&&Number(x.grossUnit)>0),'REFUND_LINE_HOLD');
 return l.map(x=>({product_id:Number(x.productId),quantity:Number(x.quantity),unit_price:Number(x.grossUnit),tax1:1,tax2:null,store_id:Number(i.storeId)})).sort((a,b)=>a.product_id-b.product_id);
}
export function correctionWireBody(rec){
 const p=rec?.originalPlan,i=p?.intent,r=rec?.reversalPlan,b=rec?.body,h=b?.Invoice,cycle=rec?.cycleId,date=rec?.date,ref=rec?.reference;
 need(uuid(cycle)&&ref==='PETATOE-RET-'+cycle&&day(date)&&/^[a-f0-9]{64}$/.test(rec.originSha256??'')&&/^[a-f0-9]{64}$/.test(rec.bodySha256??'')&&id(i?.clientId)&&id(r?.remoteInvoice)&&same(r.clientId,i.clientId)&&id(r.originalInvoiceJournal)&&money(r.gross,i.gross)&&cents(i.net)+cents(i.vat)===cents(i.gross),'REFUND_FROZEN_SCOPE_HOLD');
 const reason=typeof h?.notes==='string'&&h.notes.startsWith(ref+' | ')?h.notes.slice(ref.length+3):'';
 need(reason.trim()===reason&&reason.length>=3&&reason.length<=300&&!/[<>\x00-\x1f]/.test(reason),'REFUND_REASON_HOLD');
 const d=Number(i.headerDiscount??0);need(Number.isFinite(d)&&d>=0&&d<Number(i.gross),'REFUND_DISCOUNT_HOLD');
 const header={subscription_id:Number(r.remoteInvoice),client_id:Number(i.clientId),store_id:Number(i.storeId),branch_id:1,order_source_id:Number(i.sourceId),currency_code:'SAR',date,issue_date:date,po_number:ref,notes:h.notes,draft:false,is_offline:true,...(d>0?{discount_amount:d}:{})};
 const items=lines(p),payments=buildReversalPayments(r,cycle,date).sort((a,b)=>Number(a.transaction_id.split('-').at(-1))-Number(b.transaction_id.split('-').at(-1)));
 need(eq(b,{Invoice:header,InvoiceItem:items,...(payments.length?{Payment:payments}:{})}),'REFUND_FROZEN_BODY_HOLD');
 return {RefundReceipt:header,InvoiceItem:items,...(payments.length?{InvoicePayment:payments}:{})};
}
export function validateCorrectionClaim(claim,rec,when=today()){
 need(claim?.claimed===true&&rec?.claimed===false&&[claim,rec].every(x=>x.state==='sent_unknown'&&x.claimRecorded===true&&x.dispatchAllowed===false&&x.retryAllowed===false&&x.unlockAllowed===false)&&claim.date===when&&typeof claim.claimedAt==='string'&&Number.isFinite(Date.parse(claim.claimedAt)),'REFUND_CLAIM_HOLD');
 need(['cycleId','originSha256','reference','date','bodySha256','claimedAt','body','originalPlan','reversalPlan'].every(k=>eq(claim[k],rec[k])),'REFUND_CLAIM_HOLD');
 return correctionWireBody(rec);
}
const assoc=(row,a,b)=>{need(!(Array.isArray(row?.[a])&&Array.isArray(row?.[b])),'REFUND_ASSOCIATION_HOLD');const x=row?.[a]??row?.[b];need(Array.isArray(x),'REFUND_ASSOCIATION_HOLD');return x;};
function lineTax(row,vat){
 const amounts=assoc(row,'InvoiceItem','invoice_item').map(x=>Number(x.summary_tax1));
 need(amounts.every(x=>Number.isFinite(x)&&x>=0)&&Math.round(amounts.reduce((a,b)=>a+b,0)*100)===Number(cents(vat)),'REFUND_TAX_HOLD');
}
function checkOriginal(p,r,row,journals,after){
 const i=p.intent,date=i.invoiceDate??i.executionDate,store=String(i.storeId);
 need(same(row?.id,r.remoteInvoice)&&same(row.client_id,i.clientId)&&String(row.branch_id)==='1'&&String(row.type)==='0'&&String(row.draft)==='0'&&row.currency_code==='SAR'&&row.e_invoice_status==='Valid'&&day(date)&&actualDate(row,date)&&same(row.store_id,store)&&same(row.order_source_id,i.sourceId)&&String(row.is_offline)==='1'&&money(row.summary_total,i.gross)&&(money(row.summary_refund,0)||(after&&money(row.summary_refund,i.gross)))&&(!Object.hasOwn(row,'summary_credit_note')||money(row.summary_credit_note,0)),'REFUND_ORIGINAL_RECONCILE_HOLD');
 need(zero(row.shipping_amount)&&zero(row.adjustment_value)&&zero(row.discount)&&zero(row.item_discount_amount)&&money(row.discount_amount??0,i.headerDiscount??0)&&money(row.summary_discount??0,i.headerDiscount??0),after?'REFUND_ORIGINAL_DISCOUNT_HOLD':'REFUND_LINE_HOLD');
 const observedLines=refundLineData(row,store,after?'ORIGINAL':undefined),expectedLines=lines(p);
 need(eq(observedLines,expectedLines),after?'REFUND_ORIGINAL_LINE_CONTENT_HOLD':'REFUND_LINE_HOLD');lineTax(row,i.vat);
 const ps=assoc(row,'InvoicePayment','payment');
 need(ps.length===r.payments.length&&ps.length<=40&&new Set(ps.map(x=>String(x.id))).size===ps.length&&r.payments.every(e=>ps.filter(x=>same(x.id,e.remotePayment)&&same(x.invoice_id,r.remoteInvoice)&&String(x.status)==='1'&&String(x.branch_id)==='1'&&x.currency_code==='SAR'&&x.payment_method===e.method&&String(x.treasury_id)===e.treasuryId&&(x.date===e.date||x.date===e.date+' 00:00:00')&&x.transaction_id===e.reference&&money(x.amount,e.amount)).length===1),'REFUND_ORIGINAL_PAYMENT_HOLD');
 if(!after)need(money(row.summary_paid,r.reversedTotal)&&money(row.summary_unpaid,r.uncollected),'REFUND_ORIGINAL_PAYMENT_HOLD');
 const j=refundJournal(journals,'invoice',String(r.remoteInvoice),date,i.gross,i.net,i.vat);
 need(same(j.id,r.originalInvoiceJournal)&&r.payments.every(x=>same(x.clientAccount,j.lines.find(t=>t.key==='client')?.account)),'REFUND_ORIGINAL_JOURNAL_HOLD');return j;
}
export async function verifyCorrectionPreparation({scope,plan,row,journals,transport}){
 need(validScope(scope,scope?.snapshot?.plan?.issueRequestId,scope?.revision)&&scope.queueState==='complete'&&same(plan?.remoteInvoice,scope.snapshot.remoteId)&&same(plan.originalInvoiceJournal,scope.finalization.invoiceJournal)&&same(plan.clientId,scope.snapshot.plan.intent.clientId),'REFUND_SCOPE_HOLD');
 const p=scope.snapshot.plan;checkOriginal(p,plan,row,journals,false);
 const items=lines(p),products=await Promise.all(items.map(l=>transport.readProductUnitIdentity(l.product_id)));
 need(products.every((x,n)=>same(x?.id,items[n].product_id)&&String(x.branch_id)==='1'&&String(x.type)==='2'&&zero(x.track_stock)&&zero(x.unit_template_id)&&String(x.tax1)==='1'&&zero(x.tax2)),'REFUND_CURRENT_PRODUCT_HOLD');
 return true;
}
export async function verifyCorrectionReadback({record,scope,original,remote,originalJournals,refundJournals,transport}){
 const wire=correctionWireBody(record),h=wire.RefundReceipt,p=record.originalPlan,i=p.intent,r=record.reversalPlan;
 need(record.claimRecorded===true&&['sent_unknown','financial_verified'].includes(record.state)&&validScope(scope,p.issueRequestId,scope?.revision)&&eq(scope.snapshot.plan,p)&&same(scope.snapshot.remoteId,r.remoteInvoice)&&same(scope.finalization.invoiceJournal,r.originalInvoiceJournal),'REFUND_RECONCILE_SCOPE_HOLD');
 const j=checkOriginal(p,r,original,originalJournals,true);
 need(id(remote?.id)&&!same(remote.id,r.remoteInvoice)&&same(remote.subscription_id,r.remoteInvoice)&&same(remote.client_id,i.clientId)&&String(remote.branch_id)==='1'&&String(remote.type)==='6'&&String(remote.draft)==='0'&&remote.currency_code==='SAR'&&actualDate(remote,record.date)&&remote.e_invoice_status==='Valid'&&same(remote.store_id,i.storeId)&&same(remote.order_source_id,i.sourceId)&&remote.po_number===record.reference&&(remote.notes===h.notes||remote.notes==null||remote.notes==='')&&money(remote.summary_total,i.gross)&&money(remote.summary_discount??0,i.headerDiscount??0)&&zero(remote.shipping_amount)&&zero(remote.adjustment_value)&&zero(remote.discount)&&zero(remote.item_discount_amount) ,'REFUND_REMOTE_HOLD');
 need(eq(refundLineData(remote,String(i.storeId),'RETURN'),wire.InvoiceItem),'REFUND_RETURN_LINE_CONTENT_HOLD');lineTax(remote,i.vat);
 const rev=refundJournal(refundJournals,'refund_receipt',String(remote.id),record.date,i.gross,i.net,i.vat,true);
 // Original summary_refund can remain zero after a verified linked full return.
 // Exact linked document, financial amounts, VAT, receipts and journals remain mandatory.
 need(rev.id!==j.id&&rev.lines.every(t=>j.lines.some(o=>o.key===t.key&&(o.account===t.account||t.key==='sales')&&Math.abs(o.debit-t.credit)<=0.00001&&Math.abs(o.credit-t.debit)<=0.00001))&&!r.payments.some(x=>same(x.paymentJournal,rev.id)),'REFUND_JOURNAL_HOLD');
 const sales=j.lines.find(t=>t.key==='sales'),returned=rev.lines.find(t=>t.key==='sales');
 if(!same(sales.account,returned.account)){
  const [a,b]=await Promise.all([transport.readAccountsByEntity('sales',0),transport.readAccountsByEntity('returns',0)]);
  const match=(g,entry,entity,type)=>g?.reason==='ACCOUNT_NATIVE_MATCH'&&Array.isArray(g.rows)&&g.rows.length===1&&same(g.rows[0].id,entry.account)&&g.rows[0].entity_type===entity&&String(g.rows[0].entity_id)==='0'&&String(g.rows[0].branch_id)==='1'&&String(g.rows[0].journal_cat_id)==='69'&&String(g.rows[0].type)===type&&String(g.rows[0].is_hidden)==='0';
  need(match(a,sales,'sales','0')&&match(b,returned,'returns','1')&&!rev.lines.some(t=>t.key!=='sales'&&same(t.account,returned.account)),'REFUND_RETURN_ACCOUNT_HOLD');
 }
 const proof=await verifyReversalPayments({plan:r,operationId:record.cycleId,issueDate:record.date,refund:remote,transport});
 need(proof.paymentReversalVerified===true&&proof.payments.every(x=>!same(x.reverseJournal,rev.id)),'REFUND_PAYMENT_JOURNAL_HOLD');
 return {cycleId:record.cycleId,reference:record.reference,refund:String(remote.id),refundJournal:rev.id,reversedTotal:proof.reversedTotal,payments:proof.payments};
}
export async function correctionReadbackCoverage({scope,policy,branch,client,refundId,usernameDigest,now}){
 const i=scope.snapshot.plan.intent,l=linked(scope,branch,client);
 need(l.credits.length===0&&l.refunds.length===1&&same(l.refunds[0][0],refundId),'REFUND_LINKED_DOCUMENT_HOLD');
 const args={policy,branch,client,clientId:i.clientId,usernameDigest,canonical:canonicalLinkedRows,now};
 if(await operationCoverage(args))return true;
 const trim=x=>({...x,refunds:x.refunds.filter(r=>!same(r.id,refundId))});
 need(await operationCoverage({...args,branch:trim(branch),client:trim(client)}),'REFUND_FRESH_COVERAGE_HOLD');return true;
}
