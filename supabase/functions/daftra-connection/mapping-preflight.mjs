// Review only. Historical candidates are never approval evidence.
const positive=v=>/^[1-9]\d*$/.test(String(v))&&Number.isSafeInteger(Number(v));
const name=v=>typeof v==='string'?v.normalize('NFC').trim().replace(/\s+/gu,' '):'';
const active=v=>v===true||v===1||v==='1';
const inactive=v=>v===false||v===0||v==='0';
function rows(snapshot,key){const r=snapshot?.results?.[key];return r?.state==='read_complete'&&Array.isArray(r.rows)?r.rows:null;}
function unique(list,id){const m=list?.filter(x=>positive(x.id)&&Number(x.id)===Number(id));return m?.length===1?m[0]:null;}
export function reviewPaymentRoutes(gateways,treasuries){
 const hold=code=>({state:'hold',code});
 if(!Array.isArray(gateways)||!Array.isArray(treasuries))return hold('READ_INCOMPLETE');
 const choices={cash:gateways.filter(g=>g.payment_gateway==='cash'&&active(g.active)),bank:gateways.filter(g=>g.payment_gateway==='bank'&&active(g.active)),pos:gateways.filter(g=>name(g.label)==='شبكة'&&active(g.active))};
 if(Object.values(choices).some(a=>a.length!==1))return hold('METHOD_MISSING_OR_AMBIGUOUS');
 const mapped={};for(const [k,[g]] of Object.entries(choices)){
  const t=unique(treasuries,g.treasury_id);
  if(!positive(g.id)||!positive(g.treasury_id)||Number(g.branch_id)!==1||!t||Number(t.branch_id)!==1||!active(t.active)||!name(t.name))return hold('TREASURY_OR_BRANCH_HOLD');
  mapped[k]={method:g.payment_gateway,methodId:Number(g.id),treasuryId:Number(t.id),treasuryName:t.name,treasuryType:t.type??null,journalAccountId:t.journal_account_id??null};
 }
 if(!/^manual_payment_[1-9]\d*$/.test(mapped.pos.method))return hold('POS_CODE_REVIEW');
 if(mapped.pos.treasuryId!==mapped.bank.treasuryId||mapped.cash.treasuryId===mapped.bank.treasuryId)return hold('TREASURY_POLICY_MISMATCH');
 return {state:'review_ready',mapped,accountingVerified:false,approvalGranted:false};
}
export function reviewSnapshot(snapshot,candidates){
 if(snapshot?.environment!=='production'||snapshot?.writeAttempts!==0||snapshot?.approvalGranted!==false||snapshot?.dispatchAllowed!==false||!Array.isArray(candidates?.rows))throw Error('EVIDENCE_HOLD');
 const catalog=rows(snapshot,'catalog'),sources=rows(snapshot,'sources'),stores=rows(snapshot,'stores');
 const checks=candidates.rows.map(c=>{
  const list=c.kind==='source'?sources:catalog;const flags=[];let observed=null;
  if(!list)flags.push('READ_INCOMPLETE');
  else if(!positive(c.daftra_id)){
    const options=list.filter(r=>name(r.name)&&name(r.name)===name(c.crm_name));
    flags.push('UNMATCHED_REVIEW');return {kind:c.kind,crm_id:c.crm_id,crm_name:c.crm_name,flags,exactNameOptions:options.map(r=>({id:r.id,name:r.name})),state:'hold'};
  }else{
    const r=unique(list,c.daftra_id);
    if(!r)flags.push('MISSING_OR_DUPLICATE_ID');
    else {observed=r;if(name(r.name)!==name(c.crm_name))flags.push('NAME_DRIFT');if(Number(r.branch_id)!==1)flags.push('BRANCH_UNVERIFIED');if(c.kind==='item'){
     if(active(r.deactivate))flags.push('INACTIVE_REVIEW');else if(!inactive(r.deactivate))flags.push('ACTIVITY_UNKNOWN');
     if(c.stock!=null&&String(r.track_stock)!==String(c.stock))flags.push('STOCK_DRIFT');
     // The candidate scan lacks authoritative CRM tax and units. Never auto-approve.
     flags.push('TYPE_TAX_UNIT_PRICE_REVIEW');
    }else if(!active(r.status))flags.push('SOURCE_ACTIVITY_REVIEW');}
  }
  return {kind:c.kind,crm_id:c.crm_id,crm_name:c.crm_name,daftra_id:c.daftra_id,observed,flags,state:flags.length?'hold':'identity_review_ready'};
 });
 const storeChecks=[{id:1,name:'Main'},{id:2,name:'VAN A'},{id:3,name:'VAN B'}].map(s=>({expected:s,observed:unique(stores,s.id),state:'review_required'}));
 return {state:'review_only',checks,storeChecks,payments:reviewPaymentRoutes(rows(snapshot,'gateways'),rows(snapshot,'treasuries')),counts:{total:checks.length,hold:checks.filter(x=>x.state==='hold').length,identityReviewReady:checks.filter(x=>x.state==='identity_review_ready').length},approvalGranted:false,dispatchAllowed:false};
}
