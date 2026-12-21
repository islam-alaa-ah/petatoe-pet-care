import {verifyCorrectionPreparation} from './correction-refund.mjs';
// Read-only full receipt reversal preview. Dispatch remains fenced until
// correction/reissue and stock reversal can be finalized atomically.
import {validScope,linked,cents} from './refund-review.mjs';
import {preparePaymentReversals,originalReceiptEvidence} from './payment-reversal.mjs';
import {operationCoverage} from './general-execution.mjs';
import {canonicalLinkedRows} from './historical-linked-coverage.mjs';
import {auditCollectionScope} from './collection-v4.mjs';
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const id=x=>['string','number'].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
const stable=x=>JSON.stringify(x,(_,v)=>v&&typeof v==='object'&&!Array.isArray(v)?Object.fromEntries(Object.keys(v).sort().map(k=>[k,v[k]])):v);
const need=(ok,reason)=>{if(!ok)throw Error(reason);};
const today=()=>new Date(Date.now()+10800000).toISOString().slice(0,10);
const proofFlags=['invoiceContentMatch','electronicStatusValid','taxDetailMatch','journalArithmeticMatch','referenceSearchMatch','accountJournalMatch','linkedVisibleComplete'];
const proofKeys=['remotePayment','paymentJournal','reference','date','method','treasuryId','amount'];
// Fixed, sanitized diagnostics; no response body, credentials or identifiers.
const refundRead=async(stage,read)=>{
 try{return await read()}catch(e){
  if(/^REFUND_[A-Z_]+(?:_HOLD)?$/.test(e?.message??''))throw e;
  const codes=['HTTP_OR_FORMAT_HOLD','RESPONSE_HOLD','PAGINATION_HOLD','ROW_SCOPE_HOLD','WAREHOUSE_INVOICE_SCOPE','WAREHOUSE_ASSOCIATION','AMBIGUOUS_ASSOCIATION','OAUTH_HOLD','KEY_HOLD','SCOPE_HOLD','ID_HOLD','DATE_HOLD','ACCOUNT_ENTITY_SCOPE_HOLD','ACCOUNT_NATIVE_SHAPE_HOLD','SIZE','BODY','UPSTREAM','LINK_ROW','LINK_ROWS','LINK_ID'];
  const cause=codes.includes(e?.message)?e.message.replace(/_HOLD$/,''):e?.name==='TimeoutError'||e?.name==='AbortError'?'TIMEOUT':'UNEXPECTED';
  throw Error('REFUND_'+stage+'_'+cause+'_HOLD');
 }
};
export function createPaymentReversalPreview({authenticate,readStatus,readLater,transportFor,auditOriginal,coverage,usernameDigest,collectionAudit=auditCollectionScope,now=today,checkCorrection=false,includeEvidence=false}){
 const reply=(reason,status='HOLD',extra={},http=200)=>({http,data:{buildTag:'P0929_PAYMENT_REVERSAL',reason,status,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false,unlockAllowed:false,canSend:false,...extra}});
 return async(body,token)=>{
  if(typeof token!=='string'||!/^Bearer [^\s]+$/.test(token))return reply('AUTH_REQUIRED','HOLD',{},401);
  if(!body||Object.keys(body).sort().join(',')!=='action,issueId,revision'||body.action!=='refund_payment_preview'||!uuid(body.issueId)||!Number.isSafeInteger(body.revision)||body.revision<0)return reply('REFUND_INPUT_HOLD','HOLD',{},400);
  try{
   const actor=await authenticate(token);if(!uuid(actor))return reply('DENIED','HOLD',{},403);
   const read=()=>refundRead('LOCAL_SCOPE',()=>readStatus(actor,body.issueId,body.revision));
   const s=await read(),scope=s?.scope;
   need(validScope(scope,body.issueId,body.revision)&&scope.queueState==='complete'&&s.operation===null,'REFUND_SCOPE_HOLD');
   need(s.coverageFresh===true,'REFUND_FRESH_COVERAGE_HOLD');
   const tr=transportFor(),p=scope.snapshot.plan,i=p.intent,invoiceId=scope.snapshot.remoteId;
   const [row,branch,client,policy,ij,accounts]=await Promise.all([refundRead('INVOICE_DETAIL',()=>tr.readWarehouseInvoice(invoiceId,i)),refundRead('BRANCH_LINKS',()=>tr.readBranchLinkedDocuments()),refundRead('CLIENT_LINKS',()=>tr.readLinkedDocuments(i)),refundRead('COVERAGE',()=>coverage(actor,body.issueId,body.revision)),refundRead('INVOICE_JOURNAL',()=>tr.readJournalHeaders('invoice',invoiceId)),refundRead('CLIENT_ACCOUNT',()=>tr.readAccountsByEntity('client',i.clientId))]);
   const links=await refundRead('LINK_COMPARISON',()=>linked(scope,branch,client));
   need(links.refunds.length===0&&links.credits.length===0,'REFUND_LINKED_DOCUMENT_HOLD');
   need(await operationCoverage({policy,branch,client,clientId:i.clientId,usernameDigest,canonical:canonicalLinkedRows}),'REFUND_FRESH_COVERAGE_HOLD');
   const a=accounts?.rows?.[0],j=ij?.[0],clientLines=(j?.JournalTransaction??j?.journal_transaction??[]).filter(t=>t.subkey==='client');
   need(accounts?.reason==='ACCOUNT_NATIVE_MATCH'&&accounts.rows.length===1&&id(a.id)&&a.entity_type==='client'&&same(a.entity_id,i.clientId)&&String(a.branch_id)==='1'&&String(a.type)==='1'&&String(a.journal_cat_id)==='31'&&String(a.is_hidden)==='0'&&Array.isArray(ij)&&ij.length===1&&same(j.id,scope.finalization.invoiceJournal)&&clientLines.length===1&&same(clientLines[0].journal_account_id,a.id),'REFUND_CLIENT_ACCOUNT_HOLD');
   let later=[],localLater=null;
   if(i.roundingContract==='EXPANDED_COLLECTION_V4'){
    localLater=await readLater(actor,body.issueId,body.revision);
    need(validScope(localLater?.scope,body.issueId,body.revision)&&stable(localLater.scope)===stable(scope)&&Array.isArray(localLater.receipts)&&localLater.receipts.length===localLater.count&&localLater.receipts.length<=20,'REFUND_LATER_SCOPE_HOLD');
    later=localLater.receipts;originalReceiptEvidence(scope,later);
    const review=await collectionAudit(scope,tr),v=review?.result;
    need(v?.writeAttempts===0&&v.dispatchAllowed===false&&v.retryAllowed===false&&proofFlags.every(k=>v[k]===true)&&v.linkedCandidateCount===0,'REFUND_ORIGINAL_AUDIT_HOLD');
    if(later.length){
     need(v.reason==='LATER_COLLECTION_REMOTE_MATCH'&&v.laterCollectionRemoteVerified===true&&Array.isArray(review.laterProofs)&&review.laterProofs.length===later.length&&later.every(x=>review.laterProofs.filter(y=>proofKeys.every(k=>String(x[k])===String(y[k]))).length===1),'REFUND_LATER_BINDING_HOLD');
    }else need(v.reason==='JOURNAL_STRUCTURE_MATCH'&&v.paymentContentMatch===true,'REFUND_ORIGINAL_AUDIT_HOLD');
   }else{
    const v=await auditOriginal(body,token);
    need(v?.status==='REVIEW_REQUIRED'&&v.writeAttempts===0&&v.dispatchAllowed===false&&v.retryAllowed===false&&proofFlags.every(k=>v[k]===true)&&v.paymentContentMatch===true&&v.localLinkVerified===true&&v.linkedCandidateCount===0,'REFUND_ORIGINAL_AUDIT_HOLD');
   }
   const plan=await preparePaymentReversals({scope,row,originalClientAccount:a.id,later,transport:tr});
   if(localLater)need(cents(localLater.outstanding)===cents(plan.uncollected),'REFUND_PAYMENT_TOTAL_HOLD');
   const fresh=await read();
   need(fresh?.coverageFresh===true&&fresh.operation===null&&stable(fresh.scope)===stable(scope),'REFUND_SCOPE_CHANGED');
   if(localLater){const f=await readLater(actor,body.issueId,body.revision);need(stable(f)===stable(localLater),'REFUND_SCOPE_CHANGED');}
   const finalBranch=await refundRead('FINAL_BRANCH_LINKS',()=>tr.readBranchLinkedDocuments()),finalClient=await refundRead('FINAL_CLIENT_LINKS',()=>tr.readLinkedDocuments(i)),finalLinks=await refundRead('FINAL_LINK_COMPARISON',()=>linked(scope,finalBranch,finalClient));
   need(finalLinks.refunds.length===0&&finalLinks.credits.length===0&&await operationCoverage({policy,branch:finalBranch,client:finalClient,clientId:i.clientId,usernameDigest,canonical:canonicalLinkedRows}),'REFUND_SCOPE_CHANGED');
   const finalRow=await refundRead('FINAL_INVOICE_DETAIL',()=>tr.readWarehouseInvoice(invoiceId,i));
   const select=r=>({id:r.id,client_id:r.client_id,branch_id:r.branch_id,type:r.type,e_invoice_status:r.e_invoice_status,summary_total:r.summary_total,summary_paid:r.summary_paid,summary_unpaid:r.summary_unpaid,summary_refund:r.summary_refund,InvoicePayment:r.InvoicePayment??r.payment});
   need(stable(select(finalRow))===stable(select(row)),'REFUND_SCOPE_CHANGED');
   if(checkCorrection)await verifyCorrectionPreparation({scope,plan,row:finalRow,journals:ij,transport:tr});
   const result=reply('REFUND_PAYMENT_REVERSAL_PREVIEW','PREVIEW_ONLY',{gross:plan.gross,reversedTotal:plan.reversedTotal,uncollected:plan.uncollected,proposedDate:now(),paymentCount:plan.payments.length,laterPaymentCount:later.length,paymentEvidenceMatched:true,stockReviewRequired:i.lines.some(x=>x.stock===true),payments:plan.payments.map(x=>({amount:x.amount,method:x.method,treasuryId:x.treasuryId,date:x.date}))});
   return includeEvidence?{...result,evidence:{actor,scope,plan,later}}:result;
  }catch(e){return reply(/^REFUND_[A-Z_]+$/.test(e?.message??'')?e.message:'REFUND_UPSTREAM_OR_SCOPE_HOLD');}
 };
}
