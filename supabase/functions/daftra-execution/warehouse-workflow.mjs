import {readWarehouseDetail} from './warehouse-detail.mjs';
import {unitMatchesPlan} from './expanded-execution.mjs';
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const id=x=>typeof x==='string'&&/^[1-9][0-9]{0,14}$/.test(x);
const eq=(a,b)=>String(a)===String(b);
const num=x=>['number','string'].includes(typeof x)&&/^-?\d{1,12}(?:\.\d{1,12})?$/.test(String(x))?Number(x):NaN;
const unique=a=>Array.isArray(a)&&a.every(x=>id(String(x?.id)))&&new Set(a.map(x=>String(x.id))).size===a.length;
const day=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2}:\d{2})?$/.test(x)&&Number.isFinite(Date.parse(x.slice(0,10)))&&new Date(x.slice(0,10)).toISOString().slice(0,10)===x.slice(0,10)?x.slice(0,10):null;
const close=(a,b)=>Number.isFinite(a)&&Number.isFinite(b)&&Math.abs(a-b)<1e-7;
const stop=reason=>({code:'P0927_WAREHOUSE_WORKFLOW',state:'review_required',reason,remoteWriteAllowed:false,writeAttempts:0});
export function transferPlan(scope,detail,source){
 if(!['1','2','3'].includes(source)||source===scope?.storeId||detail?.issueId!==scope?.issueId||detail.state!=='insufficient_on_hand'||!id(detail.requisitionId)||!Array.isArray(detail.balances)||detail.balances.some(b=>b.onHand===null||b.onHand<0||!Number.isSafeInteger(b.shortage)))return null;
 // One source at a time. If it covers only part of the deficit, a new
 // request is possible only after the previous transfer is verified.
 const lines=detail.balances.filter(b=>b.shortage>0).map(b=>{const s=b.stores?.find(x=>x.storeId===source);const stock=Number.isFinite(s?.available)?Math.min(s.onHand,s.available):s?.onHand;return {productId:b.productId,quantity:Number.isFinite(stock)&&stock>0?Math.min(b.shortage,Math.floor(stock)):0};}).filter(l=>l.quantity>0);
 if(!lines.length||lines.some(l=>!id(l.productId)||!Number.isSafeInteger(l.quantity)))return null;
 return {sourceStore:source,destinationStore:scope.storeId,requisitionId:detail.requisitionId,lines:lines.sort((a,b)=>a.productId.localeCompare(b.productId,'en'))};
}
export function verifyTransferReadback(scope,action,e){
 try{
  const p=action?.plan,r=e?.requisition,source=p?.sourceStore,dest=p?.destinationStore;
  if(!p||!uuid(action.id)||action.kind!=='transfer'||action.state!=='approved'||action.reference!=='PETATOE-TRANSFER-'+action.id||e?.complete!==true||e.count!==1||!r||!id(String(r.id))||!eq(r.branch_id,1)||!eq(r.type,3)||!eq(r.order_type,8)||!eq(r.order_id,0)||!eq(r.status,3)||!eq(r.store_id,source)||!eq(r.to_store_id,dest)||dest!==scope.storeId||source===dest||String(r.notes??'').trim()!==action.reference||r.currency_code!=='SAR'||!day(r.date)||day(r.date)<scope.invoiceDate||!unique(r.RequisitionItem))return null;
  const lines=new Map(p.lines.map(l=>[l.productId,l.quantity])),items=new Map(),units=x=>{const l=scope.intent.lines.filter(l=>l.stock&&eq(l.productId,x.product_id));return l.length>0&&l.every(z=>unitMatchesPlan(x,z));};
  if(lines.size!==p.lines.length||!lines.size||r.RequisitionItem.some(x=>!eq(x.requisition_id,r.id)||!lines.has(String(x.product_id))||!Number.isSafeInteger(num(x.quantity))||num(x.quantity)<=0||!units(x)))return null;
  for(const x of r.RequisitionItem){const k=String(x.product_id);items.set(k,(items.get(k)||0)+num(x.quantity));}if(items.size!==lines.size||[...lines].some(([k,v])=>items.get(k)!==v))return null;
  if(!unique(e.movements))return null;const refs=new Set(r.RequisitionItem.map(x=>String(x.id))),moves=e.movements.filter(m=>eq(m.order_id,r.id)&&eq(m.source_type,108)||refs.has(String(m.ref_id))&&eq(m.source_type,108));
  if(moves.length!==2*r.RequisitionItem.length||moves.some(m=>!eq(m.order_id,r.id)||!eq(m.source_type,108)||!eq(m.branch_id,1)||!eq(m.status,4)||!eq(m.ignored,0)||!units(m)||m.quantity2!==null||m.currency_code!=='SAR'||num(m.currency_rate)!==1||day(m.received_date)!==day(r.date)||!(num(m.cost)>0)))return null;
  let total=0;for(const x of r.RequisitionItem){const out=moves.filter(m=>eq(m.ref_id,x.id)&&eq(m.store_id,source)&&eq(m.transaction_type,2)),inc=moves.filter(m=>eq(m.ref_id,x.id)&&eq(m.store_id,dest)&&eq(m.transaction_type,1));if(out.length!==1||inc.length!==1||![out[0],inc[0]].every(m=>eq(m.product_id,x.product_id))||num(out[0].quantity)!==-num(x.quantity)||num(inc[0].quantity)!==num(x.quantity)||!close(num(out[0].cost),num(inc[0].cost)))return null;total+=num(x.quantity)*num(out[0].cost);}
  const a=e.accounts?.source,b=e.accounts?.destination;if(!a||!b||!id(String(a.id))||!id(String(b.id))||eq(a.id,b.id)||![a,b].every(x=>x.entity_type==='store'&&eq(x.branch_id,1)&&eq(x.type,1)&&eq(x.is_hidden,0)&&eq(x.journal_cat_id,37))||!eq(a.entity_id,source)||!eq(b.entity_id,dest)||!unique(e.journals)||e.journals.length!==1)return null;
  const j=e.journals[0];if(j.entity_type!=='requisition'||!eq(j.entity_id,r.id)||!eq(j.branch_id,1)||!eq(j.is_automatic,1)||!eq(j.draft,0)||day(j.date)!==day(r.date)||j.currency_code!=='SAR'||num(j.currency_rate)!==1||!['total_debit','total_credit','currency_debit','currency_credit'].every(k=>close(num(j[k]),total))||!unique(j.JournalTransaction)||j.JournalTransaction.length!==2)return null;
  for(const [sub,acc,debit,credit] of [['store',a.id,0,total],['to_store',b.id,total,0]]){const ls=j.JournalTransaction.filter(x=>x.subkey===sub);if(ls.length!==1)return null;const x=ls[0];if(!eq(x.journal_id,j.id)||!eq(x.journal_account_id,acc)||x.currency_code!=='SAR'||num(x.currency_rate)!==1||!['debit','currency_debit'].every(k=>close(num(x[k]),debit))||!['credit','currency_credit'].every(k=>close(num(x[k]),credit)))return null;}
  return {requisitionId:String(r.id),stockJournalId:String(j.id),postingDate:day(r.date),stockCost:total.toFixed(2),movementIds:moves.map(x=>String(x.id)).sort((a,b)=>Number(a)-Number(b)),sourceStore:source,destinationStore:dest,stockLines:p.lines};
 }catch{return null;}
}
// The transfer claim can be consumed once only. Unknown outcomes remain
// locked; recovery is by reading the same exact reference, never resending.
export function buildDirectTransfer(scope,action,detail,now=new Date()){
 try{
  const p=action?.plan,ls=scope?.intent?.lines;
  if(action?.kind!=='transfer'||action.state!=='approved'||!uuid(action.id)||action.reference!=='PETATOE-TRANSFER-'+action.id||scope.issueId!==detail?.issueId||!p||detail.state!=='insufficient_on_hand'||p.requisitionId!==detail.requisitionId||p.destinationStore!==scope.storeId||!['1','2','3'].includes(p.sourceStore)||p.sourceStore===p.destinationStore||!Array.isArray(p.lines)||!p.lines.length||p.lines.length>20||!Array.isArray(ls))return null;
  if(new Set(p.lines.map(l=>l.productId)).size!==p.lines.length)return null;
  for(const l of p.lines){
   const b=detail.balances.find(x=>x.productId===l.productId),s=b?.stores.find(x=>x.storeId===p.sourceStore),matches=ls.filter(x=>x.productId===l.productId);
   if(!id(l.productId)||!Number.isSafeInteger(l.quantity)||l.quantity<=0||!b||!Number.isFinite(b.shortage)||b.shortage<l.quantity||!s||!Number.isFinite(s.onHand)||!Number.isFinite(s.available)||Math.min(s.onHand,s.available)<l.quantity||!matches.length||!matches.every(x=>x.stock===true&&x.approvedUnitBasis===null))return null;
  }
  const date=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Riyadh',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(now);
  const part=k=>date.find(x=>x.type===k)?.value,day=part('year')+'-'+part('month')+'-'+part('day');
  if(!/^\d{4}-\d{2}-\d{2}$/.test(day)||day<scope.invoiceDate)return null;
  return {Requisition:{store_id:Number(p.sourceStore),to_store_id:Number(p.destinationStore),type:3,order_type:8,date:day,currency_code:'SAR',notes:action.reference},RequisitionItem:p.lines.map(l=>({product_id:Number(l.productId),quantity:l.quantity}))};
 }catch{return null;}
}
const samePlan=(a,b)=>!!a&&!!b&&a.sourceStore===b.sourceStore&&a.destinationStore===b.destinationStore&&a.requisitionId===b.requisitionId&&Array.isArray(a.lines)&&Array.isArray(b.lines)&&a.lines.length===b.lines.length&&a.lines.every(x=>b.lines.some(y=>x.productId===y.productId&&x.quantity===y.quantity));
export async function warehouseWorkflowHandler(body,token,ports){
 const actions=['warehouse_workflow','warehouse_request_transfer','warehouse_request_dispatch','warehouse_approve_action','warehouse_cancel_action','warehouse_verify_transfer','warehouse_verify_dispatch','warehouse_create_transfer'];
 if(!body||!actions.includes(body.action)||!uuid(body.issueId)||Object.keys(body).sort().join(',')!==(['warehouse_request_transfer'].includes(body.action)?'action,issueId,sourceStore':['warehouse_approve_action','warehouse_cancel_action','warehouse_verify_transfer','warehouse_create_transfer'].includes(body.action)?'action,actionId,issueId':'action,issueId')||('actionId'in body&&!uuid(body.actionId))||('sourceStore'in body&&!['1','2','3'].includes(body.sourceStore)))return {http:400,data:stop('INPUT_HOLD')};
 if(typeof token!=='string'||!/^Bearer [^\s]+$/.test(token))return {http:401,data:stop('AUTH_REQUIRED')};
 try{
  const actor=await ports.authenticate(token);if(!uuid(actor))return {http:403,data:stop('AUTH_REQUIRED')};
  const scope=await ports.scope(token,body.issueId);if(scope?.code!=='P0927_INVENTORY_SCOPE'||scope.issueId!==body.issueId)return {http:403,data:stop('WAREHOUSE_SCOPE_HOLD')};
  const rpc=(action,payload={})=>ports.local(actor,body.issueId,action,payload),response=(x,attempts=0)=>({http:200,data:{...x,code:'P0927_WAREHOUSE_WORKFLOW',remoteWriteAllowed:false,writeAttempts:attempts}});
  const state=await rpc('read');if(state?.code!=='P0927_WORKFLOW_LOCAL')return {http:403,data:stop('WORKFLOW_SCOPE_HOLD')};
  if(body.action==='warehouse_workflow')return response(state);
  const t=ports.transport(),row=state.actions?.find(x=>x.id===body.actionId);
  if(body.action==='warehouse_cancel_action'){
   if(row?.state==='approved'&&row.kind==='transfer'&&!row.remoteClaim){
    const prior=await t.transfer(row.reference,row.plan.sourceStore,row.plan.destinationStore);
    if(prior?.complete!==true||prior.count!==0)return response(stop('TRANSFER_REFERENCE_EXISTS_OR_UNVERIFIED'));
   }else if(row?.state!=='requested')return response(stop('CANCEL_STATE_HOLD'));
   return response(await rpc('cancel',{actionId:body.actionId}));
  }
  if(body.action==='warehouse_verify_transfer'){
   if(row?.kind!=='transfer'||row.state!=='approved')return response(stop('TRANSFER_NOT_APPROVED'));
   const proof=verifyTransferReadback(scope,row,await t.transfer(row.reference,row.plan.sourceStore,row.plan.destinationStore));
   if(!proof)return response(stop('TRANSFER_READBACK_HOLD'));
   return response(await rpc('verify_transfer',{actionId:row.id,proof}));
  }
  if(body.action==='warehouse_create_transfer'){
   if(row?.kind!=='transfer'||row.state!=='approved'||row.remoteClaim)return response(stop('TRANSFER_ALREADY_CLAIMED_OR_NOT_APPROVED'));
   // Before a claim, prove no existing transfer with this reference in any
   // visible warehouse. After a claim, no retry regardless of HTTP result.
   const previous=await t.transfer(row.reference,row.plan.sourceStore,row.plan.destinationStore);
   if(previous?.complete!==true||previous.count!==0)return response(stop('TRANSFER_REFERENCE_EXISTS_OR_UNVERIFIED'));
   const fresh=await readWarehouseDetail(scope,t,{internal:true});
   const candidate=buildDirectTransfer(scope,row,fresh);
   if(!candidate)return response(stop('TRANSFER_AVAILABLE_OR_UNIT_HOLD'));
   const action={...row,issueId:body.issueId};
   const claim=await ports.claim(actor,body.issueId,row.id,row.plan);
   if(claim?.code!=='P0927_TRANSFER_CLAIM'||claim.consumed!==true||claim.actionId!==row.id)return response(stop('TRANSFER_CLAIM_HOLD'));
   try{await t.createTransfer(action,claim,candidate);}catch{}
   // Always attempt readback once, including a transport error. Never accept
   // an HTTP success as posting evidence and never resubmit on timeout.
   try{
    const remote=await t.transfer(row.reference,row.plan.sourceStore,row.plan.destinationStore);
    const proof=verifyTransferReadback(scope,row,remote);
    if(proof)return response(await rpc('verify_transfer',{actionId:row.id,proof}),1);
   }catch{}
   try{return response(await rpc('read'),1);}catch{return response(stop('TRANSFER_OUTCOME_UNKNOWN'),1);}
  }
  const d=await readWarehouseDetail(scope,t,{internal:true});
  if(body.action==='warehouse_verify_dispatch'){
   if(d.state!=='posted_verified'||!d.proof)return response(stop('DISPATCH_READBACK_HOLD'));
   return response(await rpc('verify_dispatch',{proof:d.proof}));
  }
  if(body.action==='warehouse_request_transfer'){
   const plan=transferPlan(scope,d,body.sourceStore);if(!plan)return response(stop('TRANSFER_PLAN_HOLD'));
   return response(await rpc('request',{kind:'transfer',plan}));
  }
  const dispatchPlan=d.state==='pending_review'&&d.balances.length&&d.balances.every(b=>b.shortage===0)?{requisitionId:d.requisitionId,destinationStore:scope.storeId}:null;
  if(body.action==='warehouse_request_dispatch')return response(dispatchPlan?await rpc('request',{kind:'dispatch',plan:dispatchPlan}):stop('DISPATCH_STOCK_HOLD'));
  if(body.action==='warehouse_approve_action'){
   if(row?.state!=='requested')return response(stop('APPROVAL_STATE_HOLD'));
   const exact=row.kind==='transfer'?samePlan(row.plan,transferPlan(scope,d,row.plan.sourceStore)):dispatchPlan&&row.plan.requisitionId===dispatchPlan.requisitionId&&row.plan.destinationStore===dispatchPlan.destinationStore;
   if(!exact)return response(stop('APPROVAL_PLAN_CHANGED'));
   return response(await rpc('approve',{actionId:row.id}));
  }
  return response(stop('WORKFLOW_ACTION_HOLD'));
 }catch{return {http:200,data:stop('WORKFLOW_READ_HOLD')};}
}
