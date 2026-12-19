// P09.19G: super-admin-only read probe. No reservation, dispatch, activation or financial writes.
const probeError=e=>["HTTP_OR_FORMAT_HOLD","RESPONSE_HOLD","STOCK_PAGES_HOLD","STOCK_ROW_HOLD","STOCK_PAGE_CHANGED","STOCK_COUNT_HOLD","STOCK_BRANCH_ROWS_HOLD","STOCK_BRANCH_SCOPE_HOLD","STOCK_BRANCH_COUNT_HOLD","ID_HOLD","PAGINATION_HOLD","COVERAGE_SCOPE","COVERAGE_ROWS","COVERAGE_ROW","COVERAGE_VALUE","PRODUCT_UNIT_HTTP_HOLD","PRODUCT_UNIT_SCHEMA_HOLD","PRODUCT_UNIT_DETAIL_HOLD","BALANCE_HTTP_HOLD","BALANCE_SCHEMA_HOLD","BALANCE_PAGE_HOLD","BALANCE_ROW_HOLD","BALANCE_COUNT_HOLD","OAUTH_HOLD","BODY","SIZE","PROBE_ROUTE_DENIED","PROBE_LIMIT_HOLD"].includes(e?.message)?e.message:"READ_ERROR_HOLD";
export function createAcceptanceProbe({authenticate,isAdmin,transport:defaultTransport,transportFor,canonicalCoverage,reviewCandidate,digest,now=()=>new Date().toISOString()}){
 const fixed={dispatchAllowed:false,financialApproved:false,inventoryPostingVerified:false,localConfirmationAllowed:false,writeAttempts:0};
 const result=(reason,http=200,extra={})=>({http,data:{buildTag:"P0919G_ACCEPTANCE_PROBE_R3",status:"HOLD",reason,...fixed,...extra}});
 const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 const ids=["189","270","275","253","254"],stockIds=ids.slice(0,3);
 const factors=[{id:0,factor:1,name:"عبوه"},{id:1,factor:12,name:"شده"},{id:2,factor:144,name:"كرتونة"}];
 return async (body,token)=>{
  if(typeof token!=="string"||!/^Bearer [^\s]+$/.test(token))return result("AUTH_REQUIRED",401);
  if(!body||typeof body!=="object"||Array.isArray(body)||Object.keys(body).sort().join(",")!=="action,storeId"||body.action!=="acceptance_probe"||!["1","2","3"].includes(body.storeId))return result("INPUT_HOLD",400);
  let actor;
  try{actor=await authenticate(token);if(!uuid(actor)||await isAdmin(actor)!==true)return result("DENIED",403);}catch{return result("DENIED",403);}
  const storeId=body.storeId,observedFrom=now();
  try{
   const {transport,trace}=transportFor?transportFor():{transport:defaultTransport,trace:()=>[]};
   const coverage=async()=>{
    const raw=await transport.readStockCoverage(storeId),x=canonicalCoverage(storeId,raw);
    if(x?.storeId!==storeId||!Array.isArray(x.requisitions)||!Array.isArray(x.movements))throw Error("COVERAGE");
    const sha256=await digest(JSON.stringify(x));
    if(typeof sha256!=="string"||!/^[a-f0-9]{64}$/.test(sha256))throw Error("DIGEST");
    return {readComplete:true,requisitionCount:x.requisitions.length,movementCount:x.movements.length,branchMovementCount:Number.isSafeInteger(raw.branchMovementCount)?raw.branchMovementCount:null,requisitionOtherStaff:x.requisitions.some(r=>r[1]!==null&&r[1]!=="3"),movementOtherStaff:x.movements.some(r=>r[1]!==null&&r[1]!=="3"),sha256};
   };
   const balances=async()=>{
    const b=await transport.readCurrentStockBalances(storeId,stockIds);
    if(b?.readComplete!==true||b.storeId!==storeId||!Array.isArray(b.rows)||b.rows.length>stockIds.length)throw Error("BALANCE");
    const seen=new Set(),out={readComplete:true,present:0,positive:0,zero:0,negative:0,missing:0};
    for(const r of b.rows){if(!stockIds.includes(r.productId)||r.storeId!==storeId||seen.has(r.productId)||!["string","number"].includes(typeof r.balance)||!/^[-]?\d{1,12}(?:\.\d{1,12})?$/.test(String(r.balance))||!Number.isFinite(Number(r.balance)))throw Error("BALANCE_ROW");seen.add(r.productId);out.present++;const n=Number(r.balance);out[n>0?"positive":n===0?"zero":"negative"]++;}
    out.missing=stockIds.length-seen.size;return out;
   };
   const products=async()=>{
    const checks=[];
    for(const productId of ids){
     try{
      const stock=stockIds.includes(productId),expectedType=stock?"1":"2";
      const approvedUnitBasis=stock?{templateId:1,baseFactor:1,retailFactorId:0,buyFactorId:0,priceBasis:"crm_quantity_one_base_pack_gross_price_from_appointment",factors}:null;
      const p={status:"PREVIEW_ONLY",branchId:"1",storeId,sourceId:storeId==="3"?"2":"1",dispatchAllowed:false,financialApproved:false,writeAttempts:0,net:100,vat:15,gross:115,invoiceLines:[{productId,quantity:1,grossUnit:115,taxId:1,storeId:Number(storeId),stock}],itemBasis:[{productId,quantity:1,netUnit:100,stock,expectedType,approvedUnitBasis}]};
      const r=reviewCandidate(p,[await transport.readProductUnitIdentity(productId)],null,{checkBalance:false});
      checks.push({productId,readComplete:true,matched:r?.status==="PREVIEW_ONLY"&&r.reason==="EXPANDED_CANDIDATE_MATCH"});
     }catch(e){checks.push({productId,readComplete:false,matched:false,diagnostic:probeError(e)});}
    }
    return checks;
   };
   const work=await Promise.allSettled([coverage(),balances(),storeId==="1"?products():Promise.resolve(null)]);
   if(await isAdmin(actor)!==true)return result("DENIED",403);
   const c=work[0].status==="fulfilled"?work[0].value:{readComplete:false,diagnostic:probeError(work[0].reason)};
   const b=work[1].status==="fulfilled"?work[1].value:{readComplete:false,diagnostic:probeError(work[1].reason)};
   const checks=work[2].status==="fulfilled"?work[2].value:null;
   const ready=c.readComplete===true&&c.requisitionOtherStaff===true&&c.movementOtherStaff===true&&b.readComplete===true&&(storeId!=="1"||Array.isArray(checks)&&checks.length===ids.length&&checks.every(x=>x.matched===true));
   return result(ready?"INTERNAL_READ_COMPLETE":"INTERNAL_READ_HOLD",200,{status:ready?"READ_ONLY":"HOLD",storeId,observedFrom,observedTo:now(),coverage:c,balances:b,productChecks:checks,transportDiagnostics:trace(),independentCoverageVerified:false,acceptanceApproved:false});
  }catch{return result("INTERNAL_READ_HOLD");}
 };
}
