// P09.29B. Full non-stock reversal with NO money disbursement.
// Original collection remains a customer credit; replacement settlement is a separate operation.
import {validScope,linked,makeFullRefundReview,cents} from './refund-review.mjs';
import {operationCoverage} from './general-execution.mjs';
import {canonicalLinkedRows} from './historical-linked-coverage.mjs';
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const id=x=>['number','string'].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
const today=()=>new Date(Date.now()+10800000).toISOString().slice(0,10);
const money=x=>typeof x==='string'&&/^\d{1,12}\.\d{2}$/.test(x);
const stable=x=>JSON.stringify(x,(_,v)=>v&&typeof v==='object'&&!Array.isArray(v)?Object.fromEntries(Object.keys(v).sort().map(k=>[k,v[k]])):v);
const equal=(a,b)=>stable(a)===stable(b);
const need=(ok,reason)=>{if(!ok)throw Error(reason);};
const zero=x=>x===null||x===undefined||x===0||x==='0'||typeof x==='string'&&/^0+\.0+$/.test(x);
function dec(v){need(['number','string'].includes(typeof v)&&/^\d{1,12}(?:\.\d{1,14})?$/.test(String(v)),'REFUND_DECIMAL_HOLD');const n=Number(v);need(Number.isFinite(n),'REFUND_DECIMAL_HOLD');return n;}
const close=(a,b)=>Math.abs(dec(a)-dec(b))<=0.00001;
const rounded=(a,b)=>Math.round(dec(a)*100)===Math.round(dec(b)*100);
const actualDate=(row,date)=>row?.date===date||row?.original_date===date&&row?.date===date.split('-').reverse().join('/');
const pickRows=(row,a,b)=>{need(!(Array.isArray(row?.[a])&&Array.isArray(row?.[b])),'REFUND_ASSOCIATION_HOLD');const x=row?.[a]??row?.[b];need(Array.isArray(x),'REFUND_ASSOCIATION_HOLD');return x;};
// Exact normalization only in correction readback. No rounding or unit conversion.
function exactReadbackDecimal(v,scale,maxWhole,reason){
 const s=String(v);
 need(['number','string'].includes(typeof v)&&new RegExp('^\\d{1,'+maxWhole+'}(?:\\.\\d{1,14})?$').test(s),reason);
 const [whole,raw='']=s.split('.'),frac=raw.replace(/0+$/,'');
 need(frac.length<=scale,reason);
 const scaled=BigInt(whole)*10n**BigInt(scale)+BigInt(frac.padEnd(scale,'0')||'0');
 need(scaled>0n&&scaled<=BigInt(Number.MAX_SAFE_INTEGER),reason);
 return Number(scaled)/10**scale;
}
// Native invoice-item associations may be expanded objects rather than scalar IDs.
// Only recognize a verified VAT identity or a truly empty association.
const plainAssociation=x=>x!==null&&typeof x==='object'&&!Array.isArray(x);
const emptyAssociation=x=>plainAssociation(x)&&Object.hasOwn(x,'id')&&x.id===null&&Object.values(x).every(v=>v===null);
function readbackVatIdentity(x){
 if(!plainAssociation(x))return String(x)==='1';
 return String(x.id)==='1'&&String(x.branch_id)==='1'&&String(x.included)==='1'&&['number','string'].includes(typeof x.value)&&/^15(?:\.0+)?$/.test(String(x.value));
}
const readbackNoTax=x=>zero(x)||emptyAssociation(x);
const readbackNoFactor=x=>x==null||emptyAssociation(x);
function correctionLineData(row,store,side){
 const reason=k=>'REFUND_'+side+'_LINE_'+k+'_HOLD';
 need(!(Array.isArray(row?.InvoiceItem)&&Array.isArray(row?.invoice_item)),reason('ASSOCIATION'));
 const ls=row?.InvoiceItem??row?.invoice_item;
 need(Array.isArray(ls)&&ls.length>0&&ls.length<=20,reason('COUNT'));
 const normalized=ls.map(l=>{
  need(l&&typeof l==='object'&&!Array.isArray(l)&&id(l.product_id),reason('PRODUCT'));
  need(same(l.store_id,store),reason('STORE'));
  need(readbackVatIdentity(l.tax1)&&readbackNoTax(l.tax2)&&zero(l.summary_tax2),reason('TAX'));
  need(zero(l.discount),reason('DISCOUNT'));
  need(readbackNoFactor(l.unit_factor)&&l.unit_factor_id==null,reason('UNIT'));
  const quantity=exactReadbackDecimal(l.quantity,0,6,reason('QUANTITY'));
  const unit_price=exactReadbackDecimal(l.unit_price,4,12,reason('PRICE'));
  return {product_id:Number(l.product_id),quantity,unit_price,tax1:1,tax2:null,store_id:Number(store)};
 });
 need(new Set(normalized.map(l=>l.product_id)).size===normalized.length,reason('DUPLICATE'));
 return normalized.sort((a,b)=>a.product_id-b.product_id||a.unit_price-b.unit_price||a.quantity-b.quantity);
}
function lineData(row,store,readbackSide){
 if(readbackSide==='ORIGINAL'||readbackSide==='RETURN')return correctionLineData(row,store,readbackSide);
 const lines=pickRows(row,'InvoiceItem','invoice_item');
 need(lines.length>0&&lines.length<=20,'REFUND_LINE_HOLD');
 return lines.map(l=>{
  need(id(l.product_id)&&same(l.store_id,store)&&String(l.tax1)==='1'&&zero(l.tax2)&&zero(l.discount)&&l.unit_factor==null&&l.unit_factor_id==null&&/^[1-9]\d{0,5}$/.test(String(l.quantity))&&dec(l.unit_price)>0,'REFUND_LINE_HOLD');
  // Only known base-unit, no line discount; header fixed discount is separate.
  need(String(l.unit_price).split('.')[1]?.length<=4||!String(l.unit_price).includes('.'),'REFUND_LINE_HOLD');
  return {product_id:Number(l.product_id),quantity:Number(l.quantity),unit_price:Number(l.unit_price),tax1:1,tax2:null,store_id:Number(store)};
 }).sort((a,b)=>a.product_id-b.product_id||a.unit_price-b.unit_price||a.quantity-b.quantity);
}
function receipts(row,invoiceId){
 const rows=pickRows(row,'InvoicePayment','payment');
 need(rows.length<=20&&new Set(rows.map(x=>String(x.id))).size===rows.length,'REFUND_PAYMENT_HOLD');
 return rows.map(x=>{need(id(x.id)&&same(x.invoice_id,invoiceId)&&String(x.status)==='1'&&x.currency_code==='SAR'&&String(x.branch_id)==='1'&&dec(x.amount)>0&&id(x.treasury_id),'REFUND_PAYMENT_HOLD');return {id:String(x.id),amount:dec(x.amount),method:String(x.payment_method),treasury:String(x.treasury_id),date:String(x.date),reference:x.transaction_id??null};}).sort((a,b)=>a.id.localeCompare(b.id));
}
function journal(rows,kind,entity,date,gross,net,vat,reverse=false){
 need(Array.isArray(rows)&&rows.length===1,'REFUND_JOURNAL_HOLD');const j=rows[0];
 need(id(j.id)&&j.entity_type===kind&&same(j.entity_id,entity)&&j.date===date&&String(j.branch_id)==='1'&&j.currency_code==='SAR'&&String(j.currency_rate)==='1'&&String(j.draft)==='0'&&String(j.is_automatic)==='1'&&[j.total_debit,j.total_credit,j.currency_debit,j.currency_credit].every(v=>rounded(v,gross)),'REFUND_JOURNAL_HOLD');
 const ts=pickRows(j,'JournalTransaction','journal_transaction');
 need(ts.length===3&&new Set(ts.map(t=>String(t.id))).size===3&&new Set(ts.map(t=>String(t.journal_account_id))).size===3,'REFUND_JOURNAL_HOLD');
 const map={client:gross,sales:net,'1-VAT':vat},out=[];
 for(const t of ts){
  const key=t.subkey;need(Object.hasOwn(map,key)&&!out.some(x=>x.key===key)&&id(t.id)&&same(t.journal_id,j.id)&&id(t.journal_account_id)&&t.currency_code==='SAR'&&String(t.currency_rate)==='1','REFUND_JOURNAL_HOLD');
  const dr=dec(t.debit),cr=dec(t.credit),isDebit=(key==='client')!==reverse;
  need(rounded(isDebit?dr:cr,map[key])&&close(isDebit?cr:dr,0)&&close(t.currency_debit,dr)&&close(t.currency_credit,cr),'REFUND_JOURNAL_HOLD');
  out.push({key,account:String(t.journal_account_id),debit:dr,credit:cr});
 }
 need(Math.abs(out.reduce((s,t)=>s+t.debit-t.credit,0))<=0.00001,'REFUND_JOURNAL_HOLD');
 return {id:String(j.id),lines:out.sort((a,b)=>a.key.localeCompare(b.key))};
}
export function prepareRefundPlan(scope,row,preview,originalJournals){
 const p=scope.snapshot.plan,i=p.intent,invoice=String(scope.snapshot.remoteId),store=String(i.storeId),source=String(i.sourceId);
 need(preview.originalFinancialReviewMatched===true&&preview.stockReviewRequired===false&&['2','3'].includes(store)&&['1','2'].includes(source)&&same(row.store_id,store)&&same(row.order_source_id,source)&&String(row.is_offline)==='1','REFUND_SERVICE_SCOPE_HOLD');
 need(zero(row.shipping_amount)&&zero(row.adjustment_value)&&zero(row.discount)&&zero(row.item_discount_amount),'REFUND_DISCOUNT_HOLD');
 const discount=zero(row.discount_amount)?0:dec(row.discount_amount);
 need(rounded(row.summary_discount??0,discount)&&rounded(i.headerDiscount??0,discount)&&discount>=0&&discount<dec(preview.gross),'REFUND_DISCOUNT_HOLD');
 const lines=lineData(row,store);
 need(lines.length===i.lines.length&&new Set(lines.map(x=>x.product_id)).size===lines.length&&i.lines.every(l=>lines.some(x=>same(x.product_id,l.productId)&&String(x.quantity)===String(l.quantity)&&close(x.unit_price,l.grossUnit)&&String(l.taxId)==='1')),'REFUND_LINE_HOLD');
 const paid=receipts(row,invoice);
 need(rounded(paid.reduce((s,x)=>s+x.amount,0),preview.collected)&&paid.length===p.paymentEvents.length&&p.paymentEvents.every(e=>paid.filter(x=>x.reference===e.reference&&x.method===e.method&&x.treasury===String(e.treasuryId)&&x.date.slice(0,10)===e.date&&rounded(x.amount,e.amount)).length===1),'REFUND_PAYMENT_HOLD');
 const j=journal(originalJournals,'invoice',invoice,preview.invoiceDate,preview.gross,preview.net,preview.vat);
 need(same(j.id,scope.finalization.invoiceJournal),'REFUND_JOURNAL_HOLD');
 return {remoteInvoice:invoice,client:String(i.clientId),store,source,invoiceDate:preview.invoiceDate,gross:preview.gross,net:preview.net,vat:preview.vat,discount,lines,paid,journal:j};
}
export function buildRefundBody(op){
 const p=op.plan;
 need(uuid(op.id)&&op.reference==='PETATOE-RET-'+op.id&&id(p.remoteInvoice)&&id(p.client)&&['2','3'].includes(p.store)&&['1','2'].includes(p.source)&&money(op.gross)&&money(op.retained)&&op.gross===p.gross&&typeof op.reason==='string'&&op.reason.trim()===op.reason&&op.reason.length>=3&&op.reason.length<=300&&/^\d{4}-\d{2}-\d{2}$/.test(op.date),'REFUND_CLAIM_HOLD');
 return {Invoice:{subscription_id:Number(p.remoteInvoice),client_id:Number(p.client),store_id:Number(p.store),branch_id:1,order_source_id:Number(p.source),currency_code:'SAR',date:op.date,issue_date:op.date,po_number:op.reference,notes:op.reference+' | '+op.reason,draft:false,is_offline:true,...(p.discount>0?{discount_amount:p.discount}:{})},InvoiceItem:p.lines};
}
export function verifyRefund(op,original,remote,journals){
 const p=op.plan;
 need(same(original.id,p.remoteInvoice)&&same(original.client_id,p.client)&&String(original.branch_id)==='1'&&String(original.type)==='0'&&actualDate(original,p.invoiceDate)&&original.e_invoice_status==='Valid'&&rounded(original.summary_total,p.gross)&&rounded(original.summary_refund,p.gross)&&equal(receipts(original,p.remoteInvoice),p.paid),'REFUND_ORIGINAL_RECONCILE_HOLD');
 need(id(remote?.id)&&!same(remote.id,p.remoteInvoice)&&same(remote.subscription_id,p.remoteInvoice)&&same(remote.client_id,p.client)&&String(remote.branch_id)==='1'&&String(remote.type)==='6'&&String(remote.draft)==='0'&&remote.currency_code==='SAR'&&actualDate(remote,op.date)&&remote.e_invoice_status==='Valid'&&same(remote.store_id,p.store)&&same(remote.order_source_id,p.source)&&remote.po_number===op.reference&&remote.notes===op.reference+' | '+op.reason&&rounded(remote.summary_total,p.gross)&&rounded(remote.summary_discount??0,p.discount)&&rounded(remote.summary_paid,0),'REFUND_REMOTE_HOLD');
 need(equal(lineData(remote,p.store),p.lines)&&rounded(pickRows(remote,'InvoiceItem','invoice_item').reduce((n,l)=>n+dec(l.summary_tax1),0),p.vat),'REFUND_LINE_HOLD');
 need(pickRows(remote,'InvoicePayment','payment').length===0,'REFUND_UNEXPECTED_PAYOUT_HOLD');
 const j=journal(journals,'refund_receipt',String(remote.id),op.date,p.gross,p.net,p.vat,true);
 need(j.id!==p.journal.id&&j.lines.every(t=>p.journal.lines.some(o=>o.key===t.key&&o.account===t.account&&close(o.debit,t.credit)&&close(o.credit,t.debit))),'REFUND_JOURNAL_HOLD');
 return {id:op.id,reference:op.reference,remoteRefund:String(remote.id),refundJournal:j.id};
}
export function createRefundExecutionHandler({authenticate,port,transportFor,auditOriginal,coverage,usernameDigest,now=today,allowRetainedCredit=false}){
 return async(body,token)=>{
  let writes=0,claimed=false;
  const reply=(reason,status='HOLD',extra={},http=200)=>({http,data:{buildTag:'P0929_REFUND_EXECUTION',status,reason,writeAttempts:writes,dispatchAllowed:false,retryAllowed:false,unlockAllowed:false,localConfirmationAllowed:false,...extra}});
  const action=body?.action,send=action==='refund_send',recover=action==='refund_recover',status=action==='refund_status',prepare=action==='refund_prepare';
  if(typeof token!=='string'||!/^Bearer [^\s]+$/.test(token))return reply('AUTH_REQUIRED','HOLD',{},401);
  if(![send,recover,status,prepare].some(Boolean)||!uuid(body?.issueId)||!Number.isSafeInteger(body.revision)||Object.keys(body).sort().join(',')!==(send?'action,confirmNoMoneyReturn,date,expectedGross,expectedRetained,issueId,reason,revision':'action,issueId,revision')||send&&(!money(body.expectedGross)||!money(body.expectedRetained)||body.date!==now()||body.confirmNoMoneyReturn!==true||typeof body.reason!=='string'||body.reason.trim().length<3||body.reason.trim().length>300||/[<>\x00-\x1f]/.test(body.reason)))return reply('REFUND_INPUT_HOLD','HOLD',{},400);
  try{
   const actor=await authenticate(token);if(!uuid(actor))return reply('DENIED','HOLD',{},403);
   const rpc=(action,payload=null)=>port(actor,body.issueId,body.revision,action,payload);
   const read=async()=>{const s=await rpc('status');need(validScope(s?.scope,body.issueId,body.revision)&&typeof s.active==='boolean','REFUND_SCOPE_HOLD');return s;};
   let s=await read(),op=s.operation;
   const info=()=>({pending:op?.state==='sent_unknown',verified:op?.state==='verified',retained:op?.retained??null,gross:op?.gross??null,remoteRefund:op?.remoteRefund??null,canPrepare:allowRetainedCredit&&s.active&&!op,coverageFresh:s.coverageFresh===true});
   if(status)return reply('REFUND_LOCAL_STATUS','READ_ONLY',info());
   if(op?.state==='verified')return reply('REFUND_ALREADY_VERIFIED','COMPLETE',info());
   if((send||prepare)&&allowRetainedCredit!==true)return reply('REFUND_FULL_PAYMENT_REVERSAL_REQUIRED','HOLD',info());
   const tr=transportFor(),sc=s.scope,i=sc.snapshot.plan.intent,remoteId=sc.snapshot.remoteId;
   async function scan(){const [original,branch,client]=await Promise.all([tr.readWarehouseInvoice(remoteId,i),tr.readBranchLinkedDocuments(),tr.readLinkedDocuments(i)]);return {original,branch,client,links:linked(sc,branch,client)};}
   async function finish(scanResult,expectedId=null){
    const {links,original}=scanResult;
    if(!op||links.credits.length||links.refunds.length!==1||expectedId!==null&&!same(links.refunds[0][0],expectedId))return reply('REFUND_RECONCILE_ONLY','HOLD',info());
    const id=links.refunds[0][0],remote=await tr.readRefundReceiptDetail(id),journals=await tr.readJournalHeaders('refund_receipt',id);
    const proof=verifyRefund(op,original,remote,journals),fresh=await read();
    need(equal(fresh.operation,op)&&fresh.scope.snapshot.fingerprint===sc.snapshot.fingerprint,'REFUND_SCOPE_CHANGED');
    const f=await rpc('finalize',proof);need(f?.verified===true,'REFUND_LOCAL_FINALIZE_HOLD');
    op={...op,state:'verified',remoteRefund:proof.remoteRefund,refundJournal:proof.refundJournal};
    return reply('REFUND_VERIFIED_CORRECTION_PENDING','COMPLETE',info());
   }
   if(recover){if(!op)return reply('REFUND_NO_OPERATION','READ_ONLY',info());return await finish(await scan());}
   if(op||!s.active)return reply('REFUND_DISPATCH_HOLD','HOLD',info());
   if(s.coverageFresh===false)return reply('REFUND_FRESH_COVERAGE_HOLD','HOLD',info());
   const observed=await scan();need(observed.links.refunds.length===0&&observed.links.credits.length===0,'REFUND_LINKED_DOCUMENT_HOLD');
   const policy=await coverage(actor,body.issueId,body.revision);
   need(await operationCoverage({policy,branch:observed.branch,client:observed.client,clientId:i.clientId,usernameDigest,canonical:canonicalLinkedRows}),'REFUND_FRESH_COVERAGE_HOLD');
   const originalAudit=await auditOriginal(body,token);
   // This is current independently matched branch permission evidence, not a historical per-issue claim.
   const preview=makeFullRefundReview(sc,observed.original,{...originalAudit,linkedHistoricalCoverageMatch:true},now());
   const plan=prepareRefundPlan(sc,observed.original,preview,await tr.readJournalHeaders('invoice',remoteId));
   const products=await Promise.all(plan.lines.map(l=>tr.readProductUnitIdentity(l.product_id)));
   need(products.every((x,n)=>same(x?.id,plan.lines[n].product_id)&&String(x.branch_id)==='1'&&String(x.type)==='2'&&zero(x.track_stock)&&zero(x.unit_template_id)&&String(x.tax1)==='1'&&zero(x.tax2)),'REFUND_CURRENT_PRODUCT_HOLD');
   if(prepare)return reply('REFUND_PREPARED','PREVIEW_ONLY',{...info(),gross:preview.gross,retained:preview.collected,date:preview.proposedRefundDate,canSend:true});
   need(preview.gross===body.expectedGross&&preview.collected===body.expectedRetained&&preview.proposedRefundDate===body.date,'REFUND_PREVIEW_CHANGED');
   const claim=await rpc('claim',{date:body.date,gross:preview.gross,retained:preview.collected,reason:body.reason.trim(),plan});claimed=claim?.claimed===true;
   need(claimed&&uuid(claim.id),'REFUND_CLAIM_HOLD');
   s=await read();op=s.operation;
   need(op?.state==='sent_unknown'&&['id','reference','date','gross','retained','reason'].every(k=>op[k]===claim[k])&&equal(op.plan,plan)&&equal(claim.plan,plan)&&s.active&&s.scope.snapshot.fingerprint===sc.snapshot.fingerprint,'REFUND_CLAIM_HOLD');
   const second=await scan();
   need(second.links.refunds.length===0&&second.links.credits.length===0&&equal(receipts(second.original,remoteId),plan.paid)&&equal(lineData(second.original,plan.store),plan.lines)&&rounded(second.original.summary_total,plan.gross)&&zero(second.original.summary_refund)&&await operationCoverage({policy,branch:second.branch,client:second.client,clientId:i.clientId,usernameDigest,canonical:canonicalLinkedRows}),'REFUND_STATE_CHANGED');
   const fresh=await read();need(fresh.active&&fresh.coverageFresh!==false&&equal(fresh.operation,op)&&fresh.scope.snapshot.fingerprint===sc.snapshot.fingerprint,'REFUND_SCOPE_CHANGED');
   const payload=buildRefundBody(op);writes=1;const remote=await tr.sendRefundOnce(claim,op,payload);
   return await finish(await scan(),remote);
  }catch(e){return reply(claimed||writes?'REFUND_RECONCILE_ONLY':(/^REFUND_[A-Z0-9_]+$/.test(e?.message??'')?e.message:'REFUND_UPSTREAM_OR_SCOPE_HOLD'),'HOLD',{pending:claimed||writes>0});}
 };
}

// Pure validators shared by the full correction contract; legacy policy unchanged.
export {lineData as refundLineData, journal as refundJournal};
