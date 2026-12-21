// P09.29A: inspect a completed invoice and prepare a bounded reversal review.
// Read-only. No receipt, credit note, payment, stock move or unlock is created.
import {canonicalLinkedRows} from './historical-linked-coverage.mjs';
import {operationCoverage} from './general-execution.mjs';
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const id=x=>['string','number'].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
const day=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const today=()=>new Date(Date.now()+10800000).toISOString().slice(0,10);
export function cents(v){
 if(!['string','number'].includes(typeof v)||!/^\d{1,12}(?:\.\d{1,14})?$/.test(String(v)))throw Error('REFUND_AMOUNT_HOLD');
 const [a,b='']=String(v).split('.'),n=BigInt(a)*100000000000000n+BigInt(b.padEnd(14,'0'));
 const c=(n+500000000000n)/1000000000000n,delta=n-c*1000000000000n;
 if((delta<0n?-delta:delta)>100000000n)throw Error('REFUND_AMOUNT_HOLD');
 return c;
}
const fmt=n=>{if(n<0n)throw Error('REFUND_AMOUNT_HOLD');return (n/100n).toString()+'.'+(n%100n).toString().padStart(2,'0');};
export function validScope(s,i,rev){
 const l=s?.snapshot,p=l?.plan,f=s?.finalization;
 return s?.reason==='AUDIT_SCOPE_READY'&&s.revision===rev&&s.dispatchAllowed===false&&l?.reason==='STORED_PLAN_INTEGRITY_PASS'&&l.ledgerState==='complete'&&uuid(p?.issueRequestId)&&p.issueRequestId===i&&same(l.remoteId,f?.remoteInvoice)&&id(p?.intent?.clientId)&&p.intent.branchId==='1'&&Array.isArray(p.intent.lines)&&p.intent.lines.length>0&&p.intent.lines.length<=20&&Array.isArray(p.paymentEvents)&&p.paymentEvents.length<=20;
}
function original(scope,row,now){
 const l=scope.snapshot,p=l.plan,i=p.intent;
 const date=i.invoiceDate??i.executionDate;
 const displayedDate=row?.date===date||row?.original_date===date&&row?.date===date.split('-').reverse().join('/');
 if(!row||!same(row.id,l.remoteId)||!same(row.client_id,i.clientId)||String(row.branch_id)!=='1'||String(row.type)!=='0'||String(row.draft)!=='0'||row.currency_code!=='SAR'||row.e_invoice_status!=='Valid'||!day(date)||!displayedDate||!day(now)||now<date||!Array.isArray(row.InvoiceItem)||row.InvoiceItem.length!==i.lines.length)throw Error('REFUND_ORIGINAL_HOLD');
 const gross=cents(i.gross),net=cents(i.net),vat=cents(i.vat);
 if(gross<=0n||net+vat!==gross||cents(row.summary_total)!==gross)throw Error('REFUND_TOTAL_HOLD');
 return {gross,net,vat,date};
}
export function linked(scope,branch,client){
 const l=scope.snapshot,i=l.plan.intent,inv=String(l.remoteId),customer=String(i.clientId);
 const select=(b,c,type)=>{
  const all=canonicalLinkedRows(b,type),local=canonicalLinkedRows(c,type);
  if(local.some(x=>x[1]!==customer))throw Error('REFUND_LINK_SCOPE_HOLD');
  const hits=all.filter(x=>x[7]===inv||x[8]===inv),mine=local.filter(x=>x[7]===inv||x[8]===inv);
  // A source-id collision or a link to a different client is not proof.
  if(hits.some(x=>x[1]!==customer||x[8]!==inv)||JSON.stringify(hits)!==JSON.stringify(mine))throw Error('REFUND_LINK_SCOPE_HOLD');
  return hits;
 };
 const refunds=select(branch.refunds,client.refunds,6),credits=select(branch.credits,client.credits,5);
 if(new Set([...refunds,...credits].map(x=>x[0])).size!==refunds.length+credits.length)throw Error('REFUND_LINK_SCOPE_HOLD');
 return {refunds,credits};
}
export function makeFullRefundReview(scope,row,audit,now=today(),currentCoverageVerified=false){
 const {gross,net,vat,date}=original(scope,row,now),i=scope.snapshot.plan.intent;
 if(!audit||audit.status!=='REVIEW_REQUIRED'||audit.writeAttempts!==0||audit.dispatchAllowed!==false||audit.retryAllowed!==false||!['invoiceContentMatch','paymentContentMatch','electronicStatusValid','taxDetailMatch','journalArithmeticMatch','localLinkVerified','referenceSearchMatch','accountJournalMatch','linkedVisibleComplete'].every(k=>audit[k]===true)||!(audit.linkedHistoricalCoverageMatch===true||(i.roundingContract==='EXPANDED_COLLECTION_V4'&&currentCoverageVerified===true))||audit.linkedCandidateCount!==0||audit.laterCollectionRemoteVerified===true)throw Error('REFUND_ORIGINAL_AUDIT_HOLD');
 const paid=cents(row.summary_paid),due=cents(row.summary_unpaid),events=scope.snapshot.plan.paymentEvents;
 if(paid>gross||paid+due!==gross||events.reduce((n,e)=>n+cents(e.amount),0n)!==paid||cents(row.summary_refund)!==0n||(Object.hasOwn(row,'summary_credit_note')&&cents(row.summary_credit_note)!==0n))throw Error('REFUND_COLLECTION_HOLD');
 const rows=i.lines,legacy=scope.snapshot.plan.schemaVersion===1&&rows.length===1&&String(rows[0].productId)==='247'&&String(rows[0].quantity)==='1'&&!Object.hasOwn(rows[0],'stock');
 if(rows.some(l=>!id(l.productId)||(!legacy&&typeof l.stock!=='boolean')||!/^[1-9]\d{0,5}$/.test(String(l.quantity))))throw Error('REFUND_LINE_HOLD');
 return {invoiceDate:date,proposedRefundDate:now,gross:fmt(gross),net:fmt(net),vat:fmt(vat),collected:fmt(paid),outstanding:fmt(due),maximumCashReturn:fmt(paid),lineCount:rows.length,stockLineCount:rows.filter(l=>l.stock===true).length,refundCount:0,creditCount:0,originalFinancialReviewMatched:true,refundPaymentDecisionRequired:paid>0n,stockReviewRequired:rows.some(l=>l.stock===true),unlockAllowed:false};
}
function observedRefund(detail,link,scope){
 if(!detail||!same(detail.id,link[0])||!same(detail.subscription_id,scope.snapshot.remoteId)||!same(detail.client_id,scope.snapshot.plan.intent.clientId)||String(detail.type)!=='6'||String(detail.branch_id)!=='1'||String(detail.draft)!==link[5]||detail.currency_code!=='SAR'||!day(detail.date)||!Array.isArray(detail.InvoiceItem)||!detail.InvoiceItem.length)throw Error('REFUND_DETAIL_HOLD');
 const amount=cents(detail.summary_total);if(amount<=0n)throw Error('REFUND_AMOUNT_HOLD');
 return {amount,valid:detail.e_invoice_status==='Valid'&&String(detail.draft)==='0'};
}
// Fixed, sanitized diagnostics; no response body, credentials or identifiers.
const refundRead=async(stage,read)=>{
 try{return await read()}catch(e){
  if(/^REFUND_[A-Z_]+(?:_HOLD)?$/.test(e?.message??''))throw e;
  const codes=['HTTP_OR_FORMAT_HOLD','RESPONSE_HOLD','PAGINATION_HOLD','ROW_SCOPE_HOLD','WAREHOUSE_INVOICE_SCOPE','WAREHOUSE_ASSOCIATION','AMBIGUOUS_ASSOCIATION','OAUTH_HOLD','KEY_HOLD','SCOPE_HOLD','ID_HOLD','DATE_HOLD','ACCOUNT_ENTITY_SCOPE_HOLD','ACCOUNT_NATIVE_SHAPE_HOLD','SIZE','BODY','UPSTREAM','LINK_ROW','LINK_ROWS','LINK_ID'];
  const cause=codes.includes(e?.message)?e.message.replace(/_HOLD$/,''):e?.name==='TimeoutError'||e?.name==='AbortError'?'TIMEOUT':'UNEXPECTED';
  throw Error('REFUND_'+stage+'_'+cause+'_HOLD');
 }
};
export function createRefundReviewHandler({authenticate,readScope,transportFor,auditOriginal,coverage,usernameDigest,now=today}){
 const reply=(reason,status='HOLD',http=200,extra={})=>({http,data:{buildTag:'P0929_REFUND_REVIEW',status,reason,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false,refundPostingVerified:false,unlockAllowed:false,...extra}});
 return async(body,token)=>{
  if(typeof token!=='string'||!/^Bearer [^\s]+$/.test(token))return reply('AUTH_REQUIRED','HOLD',401);
  if(!body||Object.keys(body).sort().join(',')!=='action,issueId,revision'||body.action!=='refund_review'||!uuid(body.issueId)||!Number.isSafeInteger(body.revision)||body.revision<0)return reply('REFUND_INPUT_HOLD','HOLD',400);
  try{
   const actor=await authenticate(token);if(!uuid(actor))return reply('DENIED','HOLD',403);
   const read=()=>refundRead('LOCAL_SCOPE',()=>readScope(actor,body.issueId,body.revision)),s=await read();
   if(!validScope(s,body.issueId,body.revision))return reply('REFUND_SCOPE_HOLD');
   const tr=transportFor(),i=s.snapshot.plan.intent,remoteId=s.snapshot.remoteId,when=now();
   const [row,branch,client]=await Promise.all([refundRead('INVOICE_DETAIL',()=>tr.readWarehouseInvoice(remoteId,i)),refundRead('BRANCH_LINKS',()=>tr.readBranchLinkedDocuments()),refundRead('CLIENT_LINKS',()=>tr.readLinkedDocuments(i))]);
   const o=original(s,row,when),links=await refundRead('LINK_COMPARISON',()=>linked(s,branch,client));
   const stable=async()=>{const f=await read();return validScope(f,body.issueId,body.revision)&&JSON.stringify(s.snapshot)===JSON.stringify(f.snapshot)&&JSON.stringify(s.finalization)===JSON.stringify(f.finalization)&&s.mode===f.mode;};
   if(links.refunds.length||links.credits.length){
    const docs=await Promise.all(links.refunds.map(x=>tr.readRefundReceiptDetail(x[0]))),observed=docs.map((x,n)=>observedRefund(x,links.refunds[n],s));
    const total=observed.reduce((n,x)=>n+x.amount,0n);if(total>o.gross)throw Error('REFUND_OVER_RETURN_HOLD');
    if(!await stable())return reply('REFUND_SCOPE_CHANGED');
    return reply('REFUND_LINKED_DOCUMENTS_REVIEW','REVIEW_REQUIRED',200,{invoiceDate:o.date,proposedRefundDate:when,gross:fmt(o.gross),refundCount:links.refunds.length,creditCount:links.credits.length,observedRefundTotal:fmt(total),electronicValidRefundCount:observed.filter(x=>x.valid).length,originalFinancialReviewMatched:false});
   }
   const audit=await auditOriginal(body,token);
   // V4 invoices use independently checked current branch/client coverage.
   // Never assert a historical flag or skip original financial/local audit.
   let currentCoverageVerified=false;
   if(i.roundingContract==='EXPANDED_COLLECTION_V4'&&audit?.linkedHistoricalCoverageMatch!==true){
    const policy=await refundRead('COVERAGE',()=>coverage(actor,body.issueId,body.revision));
    const check=(b,c)=>operationCoverage({policy,branch:b,client:c,clientId:i.clientId,usernameDigest,canonical:canonicalLinkedRows});
    if(!await check(branch,client))return reply('REFUND_FRESH_COVERAGE_HOLD');
    const [b,c]=await Promise.all([refundRead('FINAL_BRANCH_LINKS',()=>tr.readBranchLinkedDocuments()),refundRead('FINAL_CLIENT_LINKS',()=>tr.readLinkedDocuments(i))]),l=linked(s,b,c);
    if(l.refunds.length||l.credits.length||!await check(b,c))return reply('REFUND_SCOPE_CHANGED');
    currentCoverageVerified=true;
   }
   const preview=makeFullRefundReview(s,row,audit,when,currentCoverageVerified);
   if(!await stable())return reply('REFUND_SCOPE_CHANGED');
   return reply('REFUND_FULL_PREVIEW_READY','PREVIEW_ONLY',200,preview);
  }catch(e){const reason=/^REFUND_[A-Z_]+_HOLD$/.test(e?.message??'')?e.message:'REFUND_UPSTREAM_OR_SCOPE_HOLD';return reply(reason);}
 };
}
