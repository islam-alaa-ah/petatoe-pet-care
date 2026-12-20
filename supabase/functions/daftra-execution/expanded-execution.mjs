import {multiMarker,isMultiServiceV2,verifyMultiMath,verifyMultiIssueDate,verifyMultiTax,verifyMultiArithmetic,verifyMultiJournals} from './multi-service-v2.mjs';
import {collectionMarker,collectionContract} from './collection-v4.mjs';
// Expanded execution evidence. Only independent, fresh and complete store coverage can authorize stock proof.
export function canonicalStockCoverage(storeId,coverage){
 const eq=(a,b)=>String(a)===String(b),id=x=>["string","number"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
 if(!id(storeId)||coverage?.requisitions?.complete!==true||coverage?.movements?.complete!==true||!eq(coverage.requisitions.storeId,storeId)||!eq(coverage.movements.storeId,storeId))throw Error("COVERAGE_SCOPE");
 const reqFields=["id","staff_id","branch_id","store_id","to_store_id","type","status","order_type","order_id","date","currency_code"];
 const moveFields=["id","added_by","branch_id","store_id","product_id","order_id","ref_id","source_type","transaction_type","status","ignored","quantity","quantity2","unit_factor","unit_factor_id","cost","currency_code","currency_rate","received_date"];
 const canon=(rows,fields,ok)=>{if(!Array.isArray(rows)||rows.length>5000)throw Error("COVERAGE_ROWS");const seen=new Set();return rows.map(r=>{if(!r||!id(r.id)||seen.has(String(r.id))||!fields.every(k=>Object.hasOwn(r,k))||!eq(r.branch_id,1)||!ok(r))throw Error("COVERAGE_ROW");seen.add(String(r.id));return fields.map(k=>{const v=r[k];if(v===null)return null;if(!["string","number"].includes(typeof v)||String(v).length>200)throw Error("COVERAGE_VALUE");return String(v);});}).sort((a,b)=>Number(a[0])-Number(b[0]));};
 return {storeId:String(storeId),requisitions:canon(coverage.requisitions.rows,reqFields,r=>eq(r.store_id,storeId)||eq(r.type,3)&&eq(r.to_store_id,storeId)),movements:canon(coverage.movements.rows,moveFields,r=>eq(r.store_id,storeId)&&id(r.product_id))};
}
export function unitMatchesPlan(row,line){
 if(!row||!Object.hasOwn(row,"unit_factor")||!Object.hasOwn(row,"unit_factor_id"))return false;
 if(line?.approvedUnitBasis==null)return row.unit_factor===null&&row.unit_factor_id===null;
 return ["189","270","275"].includes(String(line.productId))&&line.approvedUnitBasis.templateId===1&&line.approvedUnitBasis.baseFactor===1&&line.approvedUnitBasis.retailFactorId===0&&row.unit_factor!==null&&row.unit_factor_id!==null&&String(row.unit_factor_id)==="0"&&Number(row.unit_factor)===1;
}
export function expandedCatalogMatches(plan,resources){
 const i=plan?.intent,e=plan?.paymentEvents?.[0],eq=(a,b)=>String(a)===String(b);
 const collection=collectionMarker(i);if(collection){try{collectionContract(plan);}catch{return false;}}
 if(plan.schemaVersion!==2||i?.branchId!=="1"||!["1:2","2:3"].includes(i.sourceId+":"+i.storeId)||i.routeName!==({"1":"VAN A - AXB 2558","2":"VAN B - SXB 6066"})[i.sourceId]||(!collection&&(plan.paymentEvents?.length!==1||e?.treasuryId!=="2"||!(e.method==="manual_payment_20"||(e.method==="bank"&&Array.isArray(i.lines)&&i.lines.length>0&&(i.roundingContract==="EXPANDED_PAID_EXACT_4DP"&&isMultiServiceV2(plan)||i.lines.every(l=>l.stock===false&&l.expectedType==="2"))))))||!Array.isArray(i.lines)||!i.lines.length||i.lines.length>20)return false;
 const one=(k,id)=>{const a=resources?.[k];if(a?.state!=="read_complete")return null;const r=a.rows.filter(x=>eq(x.id,id));return r.length===1&&eq(r[0].branch_id,1)?r[0]:null;};
 const tax=one("taxes",1),store=one("stores",i.storeId),source=one("sources",i.sourceId),gateways=(collection?plan.paymentEvents:[e]).map(e=>({e,t:one("treasuries",e.treasuryId),g:one("gateways",e.method==="cash"?1:e.method==="bank"?3:20)}));
 return !!(tax&&Number(tax.value)===15&&eq(tax.included,1)&&eq(tax.is_active,1)&&store&&eq(store.active,1)&&String(store.name).trim()===i.routeName&&source&&eq(source.status,1)&&String(source.name).trim()===i.routeName&&gateways.every(({e,g,t})=>t&&eq(t.active,1)&&g&&eq(g.active,1)&&eq(g.treasury_id,e.treasuryId)&&g.payment_gateway===e.method));
}
export async function verifyExpandedInputs(plan,ports,{absence}){
 try{
  const i=plan.intent,ids=[...new Set(i.lines.map(x=>x.productId))],stock=[...new Set(i.lines.filter(x=>x.stock===true).map(x=>x.productId))],products=[];
  if(ids.length>20)return false;
  for(let n=0;n<ids.length;n+=4){const group=await Promise.all(ids.slice(n,n+4).map(id=>ports.productUnit(id).catch(()=>null)));products.push(...group.filter(Boolean));}
  const preview={status:"PREVIEW_ONLY",...(multiMarker(i)?{roundingContract:i.roundingContract}:{}),branchId:i.branchId,storeId:i.storeId,sourceId:i.sourceId,dispatchAllowed:false,financialApproved:false,writeAttempts:0,net:Number(i.net),vat:Number(i.vat),gross:Number(i.gross),invoiceLines:i.lines.map(l=>({productId:l.productId,quantity:Number(l.quantity),grossUnit:Number(l.grossUnit),taxId:Number(l.taxId),storeId:Number(i.storeId),stock:l.stock})),itemBasis:i.lines.map(l=>({productId:l.productId,quantity:Number(l.quantity),netUnit:Number(l.netUnit),stock:l.stock,expectedType:l.expectedType,approvedUnitBasis:l.approvedUnitBasis}))};
  // Read stock after product/unit identity checks, not in parallel with them.
  const balance=absence&&stock.length?await ports.stockBalances(i.storeId,stock).catch(()=>null):null;
  const r=ports.reviewCandidate(preview,products,balance,{checkBalance:absence});
  return r?.status==="PREVIEW_ONLY"&&r.reason==="EXPANDED_CANDIDATE_MATCH"&&(!absence||stock.length===0||r.liveBalanceRead===true);
 }catch{return false;}
}
export async function verifyExpandedCoverage(policy,stores,{plan,usernameDigest,now=()=>Date.now(),invoice=null,chain=null}){
 try{
  const i=plan.intent,t=now(),obs=Date.parse(policy?.observedAt),exp=Date.parse(policy?.expiresAt);
  if(policy?.adminVerified!==true||policy.branchId!==1||policy.staffId!==3||policy.roleId!==4||typeof policy.usernameSha256!=="string"||await usernameDigest()!==policy.usernameSha256||!Number.isFinite(obs)||!Number.isFinite(exp)||obs>t+30000||exp<=t||exp-obs>900000||!Array.isArray(policy.stores)||policy.stores.length!==3||!Array.isArray(stores)||stores.length!==3)return null;
  const stock=i.lines.filter(x=>x.stock),expectedStock=stock.length>0;
  const allowedReq=invoice&&expectedStock&&chain?.stockEvidenceMatched===true?String(chain.requisitionId):null;
  const allowedMoves=allowedReq&&Array.isArray(chain.movementIds)?new Set(chain.movementIds.map(String)):new Set();
  if(invoice&&expectedStock&&(!allowedReq||allowedMoves.size<1||allowedMoves.size!==chain.movementIds.length))return null;
  let linkedCount=0;
  for(const storeId of ["1","2","3"]){
   const a=policy.stores.filter(x=>x.storeId===storeId),b=stores.filter(x=>x?.requisitions?.storeId===storeId);
   if(a.length!==1||b.length!==1||!Array.isArray(a[0].requisitions)||!Array.isArray(a[0].movements)||!a[0].requisitions.some(r=>r[1]!==null&&r[1]!=="3")||!a[0].movements.some(r=>r[1]!==null&&r[1]!=="3"))return null;
   const cur=canonicalStockCoverage(storeId,b[0]),base=a[0],target=storeId===i.storeId&&allowedReq!==null;
   // A newly issued stock document must be the only difference in complete store scans.
   // Do not infer absence from a filtered subset or accept concurrent unrelated changes.
   // Requisition order_type is index 7, not the status column.
   const invoiceLinks=invoice?cur.requisitions.filter(r=>r[7]==="3"&&r[8]===String(invoice.id)):[];
   linkedCount+=invoiceLinks.length;
   if(target){if(invoiceLinks.length!==1||invoiceLinks[0][0]!==allowedReq||base.requisitions.some(r=>r[0]===allowedReq)||base.movements.some(r=>allowedMoves.has(r[0]))||cur.movements.filter(r=>allowedMoves.has(r[0])).length!==allowedMoves.size)return null;}
   else if(invoiceLinks.length)return null;
   const req=target?cur.requisitions.filter(r=>r[0]!==allowedReq):cur.requisitions,mov=target?cur.movements.filter(r=>!allowedMoves.has(r[0])):cur.movements;
   if(JSON.stringify(req)!==JSON.stringify(base.requisitions)||JSON.stringify(mov)!==JSON.stringify(base.movements))return null;
  }
  if(invoice&&expectedStock&&linkedCount!==1)return null;
  return {independentCoverageVerified:true,...(allowedReq?{inventoryEvidence:{independentCoverageVerified:true,branchId:"1",storeId:i.storeId,remoteInvoice:String(invoice.id),requisitionId:allowedReq,stockJournalId:String(chain.journalId),stockCost:chain.cost,movementIds:[...allowedMoves].sort((a,b)=>Number(a)-Number(b)),stockLines:chain.stockLines}}:{})};
 }catch{return null;}
}
