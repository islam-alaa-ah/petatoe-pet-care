// P09.29D3: one durable claim before POST; remote recovery never sends.
import {correctionWireBody,validateCorrectionClaim,verifyCorrectionPreparation,verifyCorrectionReadback,correctionReadbackCoverage} from './correction-refund.mjs';
import {preparePaymentReversals} from './payment-reversal.mjs';
import {validScope,linked} from './refund-review.mjs';
import {operationCoverage} from './general-execution.mjs';
import {canonicalLinkedRows} from './historical-linked-coverage.mjs';
const need=(v,r)=>{if(!v)throw Error(r)};
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const money=x=>typeof x==='string'&&/^\d{1,12}\.\d{2}$/.test(x);
const today=()=>new Date(Date.now()+10800000).toISOString().slice(0,10);
const canon=x=>JSON.stringify(x,(_,v)=>v&&typeof v==='object'&&!Array.isArray(v)?Object.fromEntries(Object.keys(v).sort().map(k=>[k,v[k]])):v);
const eq=(a,b)=>canon(a)===canon(b);
const same=(a,b)=>/^[1-9]\d{0,14}$/.test(String(a))&&String(a)===String(b);
export function createCorrectionRefundHandler({authenticate,preview,port,readScope,transportFor,coverage,usernameDigest,now=today,allowDispatch=false,verifyPreparation=verifyCorrectionPreparation,rebuildPayments=preparePaymentReversals,verifyReadback=verifyCorrectionReadback,checkClaim=validateCorrectionClaim,wireBody=correctionWireBody,checkCoverage=correctionReadbackCoverage}){
 return async(body,token)=>{
  let rec=null,attemptedClaim=false,writes=0,verified=false,recoveryStage='STATUS';
  const info=()=>({cycleState:rec?.state??'unknown',claimRecorded:rec?.claimRecorded===true,financialVerified:verified||['financial_verified','released'].includes(rec?.state),released:rec?.state==='released',canSend:false});
  const reply=(reason,status='HOLD',extra={},http=200)=>({http,data:{buildTag:'P0929D3_CORRECTION_REFUND',reason,status,writeAttempts:writes,dispatchAllowed:false,retryAllowed:false,unlockAllowed:false,localConfirmationAllowed:false,...info(),...extra}});
  const action=body?.action,send=action==='correction_refund_send',recover=action==='correction_refund_recover',status=action==='correction_refund_status',prepare=action==='correction_refund_prepare';
  if(typeof token!=='string'||!/^Bearer [^\s]+$/.test(token))return reply('AUTH_REQUIRED','HOLD',{},401);
  if(![send,recover,status,prepare].some(Boolean)||!uuid(body?.issueId)||!Number.isSafeInteger(body.revision)||body.revision<0||Object.keys(body).sort().join(',')!==(send?'action,confirmFullReversal,date,expectedGross,expectedReversed,issueId,reason,revision':'action,issueId,revision')||send&&(body.confirmFullReversal!==true||!money(body.expectedGross)||!money(body.expectedReversed)||body.date!==now()||typeof body.reason!=='string'||body.reason.trim()!==body.reason||body.reason.length<3||body.reason.length>300||/[<>\x00-\x1f]/.test(body.reason)))return reply('REFUND_INPUT_HOLD','HOLD',{},400);
  try{
   const actor=await authenticate(token);if(!uuid(actor))return reply('DENIED','HOLD',{},403);
   const rpc=(a,p=null)=>port(actor,body.issueId,body.revision,a,p),read=()=>rpc('status');
   rec=await read();
   need(['none','reserved','sent_unknown','financial_verified','released'].includes(rec?.state),'REFUND_LOCAL_STATE_HOLD');
   if(status)return reply('REFUND_CORRECTION_STATUS','READ_ONLY',{canPrepare:rec.state==='none',canRecover:rec.claimRecorded===true&&rec.state!=='released'});
   if(rec.state==='released')return reply('REFUND_CORRECTION_RELEASED','COMPLETE',{unlockAllowed:true});
   if(send&&!allowDispatch)return reply('REFUND_CORRECTION_DISPATCH_DISABLED');
   let acceptedId=null;
   if(prepare||send){
    need(rec.state==='none','REFUND_EXISTING_CYCLE_HOLD');
    need(rec.active===true,'REFUND_CORRECTION_INACTIVE');
    const v=await preview({action:'refund_payment_preview',issueId:body.issueId,revision:body.revision},token);
    if(v?.data?.reason!=='REFUND_PAYMENT_REVERSAL_PREVIEW')return reply(/^REFUND_[A-Z_]+$/.test(v?.data?.reason??'')?v.data.reason:'REFUND_PREPARATION_HOLD');
    const e=v.evidence;need(e?.actor===actor&&validScope(e.scope,body.issueId,body.revision)&&v.data.stockReviewRequired===false&&Array.isArray(e.later),'REFUND_PREPARATION_HOLD');
    const o=await rpc('origin'),origin=o?.origin;
    need(o.state==='none'&&eq(origin?.origin?.ledger?.plan,e.scope.snapshot.plan)&&/^[a-f0-9]{64}$/.test(origin?.originSha256??'')&&origin.gross===e.plan.gross&&origin.collected===e.plan.reversedTotal,'REFUND_ORIGIN_HOLD');
    const local=origin.origin,executionDate=local.issue?.snapshot?.executionDate;
    need(typeof executionDate==='string'&&executionDate.slice(0,7)===now().slice(0,7)&&Array.isArray(local.visits)&&Array.isArray(local.activeVisitIds)&&local.visits.length===local.activeVisitIds.length&&local.visits.every(x=>local.activeVisitIds.includes(x.id))&&local.stockPending===null&&local.stockEvidence===null&&Array.isArray(local.warehouseActions)&&local.warehouseActions.length===0,'REFUND_CORRECTION_SCOPE_HOLD');
    if(prepare)return reply('REFUND_PAYMENT_REVERSAL_PREVIEW','PREVIEW_ONLY',{gross:v.data.gross,reversedTotal:v.data.reversedTotal,uncollected:v.data.uncollected,proposedDate:v.data.proposedDate,paymentCount:v.data.paymentCount,laterPaymentCount:v.data.laterPaymentCount,paymentEvidenceMatched:true,stockReviewRequired:false,payments:v.data.payments,canSend:allowDispatch});
    need(body.expectedGross===v.data.gross&&body.expectedReversed===v.data.reversedTotal&&body.date===v.data.proposedDate,'REFUND_PREVIEW_CHANGED');
    // Reserve + consume in one transaction. Treat lost RPC response as ambiguous.
    attemptedClaim=true;
    const claim=await rpc('reserve_claim',{date:body.date,originSha256:origin.originSha256,plan:e.plan,reason:body.reason});
    rec=await read();checkClaim(claim,rec,now());
    need(rec.active===true&&rec.coverageFresh===true&&rec.originSha256===origin.originSha256&&eq(rec.originalPlan,e.scope.snapshot.plan)&&eq(rec.reversalPlan,e.plan),'REFUND_SCOPE_CHANGED');
    // Re-read after the committed claim: no linked document may already exist.
    const tr=transportFor(),scope=await readScope(actor,body.issueId,body.revision),i=scope?.snapshot?.plan?.intent;
    need(validScope(scope,body.issueId,body.revision)&&eq(scope.snapshot.plan,rec.originalPlan)&&scope.snapshot.fingerprint===e.scope.snapshot.fingerprint,'REFUND_SCOPE_CHANGED');
    const remoteId=scope.snapshot.remoteId;
    const [row,branch,client,policy,journals]=await Promise.all([tr.readWarehouseInvoice(remoteId,i),tr.readBranchLinkedDocuments(),tr.readLinkedDocuments(i),coverage(actor,body.issueId,body.revision),tr.readJournalHeaders('invoice',remoteId)]);
    const links=linked(scope,branch,client);
    need(links.refunds.length===0&&links.credits.length===0&&await operationCoverage({policy,branch,client,clientId:i.clientId,usernameDigest,canonical:canonicalLinkedRows}),'REFUND_LINKED_DOCUMENT_HOLD');
    await verifyPreparation({scope,plan:e.plan,row,journals,transport:tr});
    // Use the freshly read original journal client account even for zero receipts.
    const j=journals[0],clientLines=(j.JournalTransaction??j.journal_transaction??[]).filter(x=>x.subkey==='client');
    need(clientLines.length===1,'REFUND_CLIENT_ACCOUNT_HOLD');
    const freshPlan=await rebuildPayments({scope,row,originalClientAccount:String(clientLines[0].journal_account_id),later:e.later,transport:tr});
    need(eq(freshPlan,rec.reversalPlan),'REFUND_PAYMENT_CHANGED');
    const fresh=await read();checkClaim(claim,fresh,now());need(eq(fresh,rec)&&fresh.active===true&&fresh.coverageFresh===true,'REFUND_SCOPE_CHANGED');
    writes=1;acceptedId=await tr.sendCorrectionRefundOnce(claim,rec);
   }else if(!recover)return reply('REFUND_INPUT_HOLD');
   // Never send from recovery, even if the branch scan returns no refund.
   need(rec.claimRecorded===true&&['sent_unknown','financial_verified'].includes(rec.state),'REFUND_RECONCILE_ONLY');
   recoveryStage='FROZEN_BODY';wireBody(rec);
   recoveryStage='READ_SCOPE';const scope=await readScope(actor,body.issueId,body.revision),i=scope?.snapshot?.plan?.intent;
   need(validScope(scope,body.issueId,body.revision)&&eq(scope.snapshot.plan,rec.originalPlan),'REFUND_SCOPE_CHANGED');
   const tr=transportFor(),originalId=scope.snapshot.remoteId;
   recoveryStage='READ_ORIGINAL_LINKS';const [original,branch,client,policy,originalJournals]=await Promise.all([tr.readWarehouseInvoice(originalId,i),tr.readBranchLinkedDocuments(),tr.readLinkedDocuments(i),coverage(actor,body.issueId,body.revision),tr.readJournalHeaders('invoice',originalId)]);
   const links=linked(scope,branch,client);need(links.refunds.length===1&&links.credits.length===0,'REFUND_RECONCILE_ONLY');
   const refundId=links.refunds[0][0];need(acceptedId===null||same(acceptedId,refundId),'REFUND_REMOTE_ID_HOLD');
   recoveryStage='COVERAGE';await checkCoverage({scope,policy,branch,client,refundId,usernameDigest});
   recoveryStage='READ_REFUND_DETAIL';const remote=await tr.readRefundReceiptDetail(refundId,true);
   recoveryStage='READ_REFUND_JOURNAL';const refundJournals=await tr.readJournalHeaders('refund_receipt',refundId);
   recoveryStage='VERIFY_READBACK';const proof=await verifyReadback({record:rec,scope,original,remote,originalJournals,refundJournals,transport:tr});
   need(proof.cycleId===rec.cycleId&&proof.reference===rec.reference&&same(proof.refund,refundId),'REFUND_PROOF_HOLD');
   recoveryStage='RECHECK_STATUS';const fresh=await read();need(eq(fresh,rec),'REFUND_SCOPE_CHANGED');
   recoveryStage='VERIFY_LOCAL';const f=await rpc('verify_financial',proof);need(f?.financialVerified===true,'REFUND_FINANCIAL_PROOF_HOLD');verified=true;
   rec=await read();need(rec.state==='financial_verified'&&rec.claimRecorded===true&&same(rec.refund,proof.refund)&&same(rec.refundJournal,proof.refundJournal),'REFUND_FINANCIAL_PROOF_HOLD');
   recoveryStage='RELEASE_LOCAL';const release=await rpc('release',{cycleId:rec.cycleId});need(release?.released===true,'REFUND_RELEASE_HOLD');
   rec=await read();need(rec.state==='released','REFUND_RELEASE_HOLD');
   return reply('REFUND_CORRECTION_RELEASED','COMPLETE',{refundPostingVerified:true,unlockAllowed:true});
  }catch(e){
   const safe=/^REFUND_[A-Z0-9_]{1,83}$/.test(e?.message??'')?e.message:['HTTP_OR_FORMAT_HOLD','RESPONSE_HOLD','PAGINATION_HOLD','ROW_SCOPE_HOLD','ACCOUNT_DETAIL_HOLD'].includes(e?.message)?'REFUND_'+e.message:'REFUND_UPSTREAM_OR_SCOPE_HOLD';
   if(recover)console.warn('PETATOE_REFUND_RECOVERY_HOLD',recoveryStage,safe);
   // Never turn an uncertain send into a retry; report bounded recovery evidence.
   return reply(attemptedClaim||writes||recover?'REFUND_RECONCILE_ONLY':safe,'HOLD',{pending:attemptedClaim||writes>0||rec?.claimRecorded===true,recoveryReason:safe,recoveryStage});
  }
 };
}
