// P09.28D: separate receipt ledger. Only a newly consumed database claim can send.
import {auditCollectionScope} from './collection-v4.mjs';
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const id=x=>typeof x==='string'&&/^[1-9][0-9]{0,14}$/.test(x);
const money=x=>typeof x==='string'&&/^\d{1,12}\.\d{2}$/.test(x);
const cents=x=>{if(!money(x))throw Error('MONEY_HOLD');return BigInt(x.replace('.',''));};
const today=()=>new Date(Date.now()+10800000).toISOString().slice(0,10);
const method=x=>['cash','bank','manual_payment_20'].includes(x);
const treasury=x=>x==='cash'?'1':'2';
const eq=(a,b,keys)=>keys.every(k=>a?.[k]===b?.[k]);
const common=['reference','amount','date','method','treasuryId'];
const match=(a,b)=>eq(a,b,[...common,'remotePayment','paymentJournal']);
const rowValid=x=>uuid(x?.id)&&x.reference==='PETATOE-PAY-'+x.id&&money(x.amount)&&cents(x.amount)>0n&&method(x.method)&&x.treasuryId===treasury(x.method)&&/^\d{4}-\d{2}-\d{2}$/.test(x.date)&&((x.state==='complete'&&id(x.remotePayment)&&id(x.paymentJournal))||(x.state==='sent_unknown'&&x.remotePayment===null&&x.paymentJournal===null));
function scopeValid(s,issueId,revision){
 return s?.scope?.reason==='AUDIT_SCOPE_READY'&&s.scope.revision===revision&&s.scope.snapshot?.ledgerState==='complete'&&s.scope.snapshot.plan?.issueRequestId===issueId&&s.scope.snapshot.plan?.intent?.roundingContract==='EXPANDED_COLLECTION_V4'&&id(String(s.scope.snapshot.remoteId))&&money(s.outstanding)&&Array.isArray(s.receipts)&&s.receipts.length===s.count&&s.count<=20&&s.receipts.every(rowValid)&&s.receipts.filter(x=>x.state==='sent_unknown').length<=1&&new Set(s.receipts.map(x=>x.id)).size===s.count&&typeof s.canSend==='boolean';
}
async function verified(s,transport,coverage){
 const a=await auditCollectionScope(s.scope,transport),v=a.result;
 if(!['JOURNAL_STRUCTURE_MATCH','LATER_COLLECTION_REMOTE_MATCH'].includes(v?.reason)||v.invoiceContentMatch!==true||v.journalArithmeticMatch!==true||v.linkedVisibleComplete!==true||v.linkedCandidateCount!==0||v.referenceSearchMatch!==true||v.accountJournalMatch!==true||!(await coverage(s.scope,a)))throw Error('LATER_REMOTE_HOLD');
 const proofs=a.laterProofs??[],known=s.receipts.filter(x=>x.state==='complete'),pending=s.receipts.find(x=>x.state==='sent_unknown');
 if(!Array.isArray(proofs)||proofs.length>20||known.some(x=>proofs.filter(y=>match(x,y)).length!==1))throw Error('LATER_LOCAL_CONFLICT');
 const extra=proofs.filter(x=>!known.some(y=>match(x,y)));
 if(extra.length>1||extra.length===1&&(!pending||!eq(pending,extra[0],common)))throw Error('LATER_UNBOUND_REMOTE_PAYMENT');
 const expected=cents(s.outstanding)-(extra.length?cents(extra[0].amount):0n);
 const remote=v.reason==='LATER_COLLECTION_REMOTE_MATCH'?v.remoteOutstanding:s.scope.finalization.collection.outstanding;
 const due=typeof remote==='number'?remote.toFixed(2):String(remote);
 if(expected<0n||cents(due)!==expected)throw Error('LATER_TOTAL_HOLD');
 if(extra.length){
  const rows=await transport.readPaymentReference(pending.reference);
  if(rows.length!==1||String(rows[0].id)!==extra[0].remotePayment||String(rows[0].invoice_id)!==String(s.scope.snapshot.remoteId))throw Error('LATER_REFERENCE_HOLD');
 }
 return {pending,extra};
}
export function createLaterCollectionHandler({authenticate,port,transportFor,coverage,routeActive,now=today}){
 return async(body,token)=>{
  let attempts=0,claimed=false;
  const reply=(status,reason,http=200,extra={})=>({http,data:{buildTag:'P0928_LATER_COLLECTION',status,reason,writeAttempts:attempts,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false,...extra}});
  if(typeof token!=='string'||!/^Bearer [^\s]+$/.test(token))return reply('HOLD','AUTH_REQUIRED',401);
  const action=body?.action,send=action==='later_collect',status=action==='later_status',recover=action==='later_recover';
  const keys=send?'action,amount,date,issueId,method,receiptReference,revision':'action,issueId,revision';
  if(![send,status,recover].some(Boolean)||Object.keys(body??{}).sort().join(',')!==keys||!uuid(body.issueId)||!Number.isSafeInteger(body.revision)||body.revision<0||send&&(!money(body.amount)||cents(body.amount)<=0n||cents(body.amount)>1000000000n||!method(body.method)||body.date!==now()||typeof body.receiptReference!=='string'||!/^[a-z0-9/_-]{3,96}$/.test(body.receiptReference)))return reply('HOLD','LATER_INPUT_HOLD',400);
  try{
   const actor=await authenticate(token);if(!uuid(actor))return reply('HOLD','DENIED',403);
   const rpc=(action,payload=null)=>port(actor,body.issueId,body.revision,action,payload);
   const read=async()=>{const s=await rpc('status');if(!scopeValid(s,body.issueId,body.revision))throw Error('LATER_SCOPE_HOLD');return s;};
   let s=await read();
   const summary=s=>({outstanding:s.outstanding,count:s.count,pending:s.receipts.some(x=>x.state==='sent_unknown'),canSend:s.canSend&&s.count<20&&cents(s.outstanding)>0n&&!s.receipts.some(x=>x.state==='sent_unknown')});
   if(status)return reply('READ_ONLY','LATER_LOCAL_STATUS',200,summary(s));
   const transport=transportFor(),check=async s=>verified(s,transport,(sc,a)=>coverage(actor,body.issueId,body.revision,sc,a,transport));
   const finish=async(s,v)=>{
    if(!v.pending||v.extra.length!==1)return reply('HOLD','LATER_RECONCILE_ONLY',200,summary(s));
    const proof={id:v.pending.id,remoteInvoice:String(s.scope.snapshot.remoteId),...v.extra[0]};
    const out=await rpc('finalize',proof);
    if(out?.complete!==true||!money(out.outstanding))throw Error('LATER_LOCAL_FINALIZE_HOLD');
    return reply('COMPLETE','LATER_RECEIPT_LINKED',200,{outstanding:out.outstanding,count:s.count,pending:false,canSend:false});
   };
   if(recover){if(!s.receipts.some(x=>x.state==='sent_unknown'))return reply('READ_ONLY','LATER_NO_PENDING',200,summary(s));return await finish(s,await check(s));}
   if(!summary(s).canSend||cents(body.amount)>cents(s.outstanding))return reply('HOLD','LATER_DISPATCH_HOLD',200,summary(s));
   await check(s);
   if(!await routeActive(body.method,treasury(body.method)))return reply('HOLD','LATER_ROUTE_HOLD',200,summary(s));
   const claim=await rpc('claim',{amount:body.amount,date:body.date,method:body.method,receiptReference:body.receiptReference,expectedCount:s.count,expectedOutstanding:s.outstanding});
   claimed=claim?.claimed===true;if(!claimed||!uuid(claim.id))throw Error('LATER_CLAIM_HOLD');
   s=await read();const committed=s.receipts.find(x=>x.id===claim.id);
   if(!s.canSend||!committed||committed.state!=='sent_unknown'||claim.remoteInvoice!==String(s.scope.snapshot.remoteId)||!eq(claim,committed,['id','state',...common])||s.outstanding!==body.amount&&cents(body.amount)>cents(s.outstanding))throw Error('LATER_CLAIM_HOLD');
   const v=await check(s);
   if(v.extra.length)return await finish(s,v);
   if((await transport.readPaymentReference(claim.reference)).length!==0)throw Error('LATER_REFERENCE_HOLD');
   const fresh=await read();if(!fresh.canSend||JSON.stringify(fresh.receipts)!==JSON.stringify(s.receipts)||fresh.outstanding!==s.outstanding||fresh.scope.snapshot.fingerprint!==s.scope.snapshot.fingerprint)throw Error('LATER_STATE_CHANGED');
   attempts=1;await transport.sendLaterPaymentOnce(claim,committed,String(s.scope.snapshot.remoteId));
   s=await read();return await finish(s,await check(s));
  }catch(e){return reply('HOLD',attempts||claimed?'LATER_RECONCILE_ONLY':(/^LATER_[A-Z0-9_]+$/.test(e?.message??'')?e.message:'LATER_SCOPE_OR_UPSTREAM_HOLD'),200,{pending:attempts>0||claimed});}
 };
}
