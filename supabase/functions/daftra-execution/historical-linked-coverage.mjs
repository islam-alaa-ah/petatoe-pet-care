// Independent admin-observed historical coverage; never authorizes dispatch or ongoing permission coverage.
export function canonicalLinkedRows(rows,type){
 if(!Array.isArray(rows)||rows.length>100)throw Error("LINK_ROWS");
 const id=x=>typeof x==="string"||typeof x==="number"?/^[1-9]\d{0,14}$/.test(String(x)):false;
 const link=x=>x===null?null:x===0||x==="0"?"0":id(x)?String(x):(()=>{throw Error("LINK_ID")})();
 const seen=new Set();
 return rows.map(r=>{
  if(!r||!id(r.id)||seen.has(String(r.id))||!id(r.client_id)||(!id(r.staff_id)&&String(r.staff_id)!=='-3')||String(r.branch_id)!=="1"||String(r.type)!==String(type)||!["0","1"].includes(String(r.draft))||!(r.source_type===null||typeof r.source_type==="string"&&r.source_type.length<=80)||!Object.hasOwn(r,"source_id")||!Object.hasOwn(r,"subscription_id"))throw Error("LINK_ROW");
  seen.add(String(r.id));
  return [String(r.id),String(r.client_id),String(r.staff_id),String(r.branch_id),String(r.type),String(r.draft),r.source_type,link(r.source_id),link(r.subscription_id)];
 }).sort((a,b)=>a[0].length-b[0].length||a[0].localeCompare(b[0]));
}
export async function verifyHistoricalLinkedCoverage({scope,baseline,documents,visible,readBranch,usernameDigest,now=()=>Date.now()}){
 const fail=(reason,extra={})=>({linkedHistoricalCoverageMatch:false,linkedDocumentsVerified:false,linkedCoverageReason:reason,...extra});
 try{
  const l=scope?.snapshot,f=scope?.finalization,i=l?.plan?.intent;
  if(scope?.reason!=="AUDIT_SCOPE_READY"||l?.ledgerState!=="complete"||!f||!i||!baseline||baseline.issueId!==l.plan.issueRequestId||baseline.fingerprint!==l.fingerprint||baseline.revision!==scope.revision||baseline.branchId!==1||baseline.staffId!==3||baseline.roleId!==4||baseline.adminVerified!==true||!Array.isArray(baseline.permissions)||![24,2109,2118].every(x=>baseline.permissions.includes(x))||!/^[a-f0-9]{64}$/.test(baseline.usernameSha256??""))return fail("LINK_BASELINE_HOLD");
  const observed=Date.parse(baseline.observedAt),expires=Date.parse(baseline.expiresAt),t=now();
  if(!Number.isFinite(observed)||!Number.isFinite(expires)||observed>t+60000||t>=expires||expires-observed>24*3600000)return fail("LINK_BASELINE_EXPIRED");
  if(await usernameDigest()!==baseline.usernameSha256)return fail("LINK_IDENTITY_HOLD");
  if(visible?.linkedVisibleComplete!==true||visible?.linkedCandidateCount!==0||visible?.referenceSearchMatch!==true)return fail("LINK_CLIENT_SCOPE_HOLD");
  const rows=documents?.invoices?.filter(x=>String(x.id)===String(f.remoteInvoice));
  if(rows?.length!==1)return fail("LINK_INVOICE_HOLD");
  const inv=rows[0],zero=v=>typeof v==="number"||typeof v==="string"?/^(?:0+(?:\.0+)?)$/.test(String(v)):false;
  if(!zero(inv.summary_refund)||!zero(inv.summary_credit_note)||String(inv.client_id)!==String(i.clientId))return fail("LINK_INVOICE_SUMMARY_HOLD");
  const live=await readBranch();
  const refunds=canonicalLinkedRows(live.refunds,6),credits=canonicalLinkedRows(live.credits,5);
  if(refunds.length===0||credits.length===0||![refunds,credits].every(a=>a.some(r=>/^[1-9]\d{0,14}$/.test(r[2])&&r[2]!==String(baseline.staffId))))return fail("LINK_POSITIVE_CONTROL_HOLD");
  if(JSON.stringify(refunds)!==JSON.stringify(baseline.refunds)||JSON.stringify(credits)!==JSON.stringify(baseline.credits))return fail("LINK_BRANCH_BASELINE_CHANGED",{branchRefundCount:refunds.length,branchCreditCount:credits.length});
  if([...refunds,...credits].some(r=>r[7]===String(f.remoteInvoice)||r[8]===String(f.remoteInvoice)))return fail("LINK_CANDIDATE_HOLD");
  // This establishes a historical, bounded snapshot cross-check, not perpetual role coverage.
  return {linkedHistoricalCoverageMatch:true,linkedDocumentsVerified:false,linkedCoverageReason:"LINK_HISTORICAL_BASELINE_MATCH",branchRefundCount:refunds.length,branchCreditCount:credits.length};
 }catch{return fail("LINK_BRANCH_READ_HOLD");}
}
