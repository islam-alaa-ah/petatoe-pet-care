import {reviewFixedDiscountCandidate} from './fixed-discount-v3.mjs';
import {reviewPrecisionContract} from './financial-v3-preview.mjs';
// P09.20A: read-only gross discount and customer identity contract. No write authority.
export function reviewGrossDiscount(request,lines,visitLines,collection){
 const stop=(reason,extra={})=>({status:"HOLD",reason,dispatchAllowed:false,financialApproved:false,writeAttempts:0,...extra});
 const money=v=>{if(!["number","string"].includes(typeof v)||!/^\d{1,10}(?:\.\d{1,2})?$/.test(String(v)))throw Error("AMOUNT");const [a,b=""]=String(v).split(".");return BigInt(a)*100n+BigInt(b.padEnd(2,"0"));};
 const fmt=n=>`${n/100n}.${String(n%100n).padStart(2,"0")}`;
 const integer=v=>["number","string"].includes(typeof v)&&/^[1-9]\d{0,5}$/.test(String(v))?BigInt(v):null;
 const round=(n,d)=>(2n*n+d)/(2n*d);
 try{
  if(money(request.tax_rate)!==1500n||request.discount_type!=="amount")return stop("DISCOUNT_TYPE_OR_TAX_HOLD");
  const beforeNet=money(request.total_services_amount),beforeVat=money(request.tax_amount),discount=money(request.discount_amount),gross=money(request.final_amount),beforeGross=beforeNet+beforeVat;
  if(beforeNet<=0n||beforeVat!==round(beforeNet*15n,100n)||money(request.discount_value)!==discount||gross<=0n||discount>=beforeGross||beforeGross-discount!==gross)return stop("REQUEST_TOTAL_HOLD");
  if(!Array.isArray(lines)||lines.length<1||lines.length>20||!Array.isArray(visitLines)||visitLines.length!==lines.length)return stop("LINE_SCOPE_HOLD");
  const ids=new Set(),visitIds=new Set();let netSum=0n,grossSum=0n,pending=0,roundingHolds=0;
  for(const l of lines){
   if(typeof l.id!=="string"||!l.id||ids.has(l.id))return stop("LINE_ID_HOLD");
   ids.add(l.id);const v=visitLines.filter(x=>x.request_service_id===l.id);
   const qty=integer(l.quantity),unit=money(l.unit_price);
   if(v.length!==1||visitIds.has(v[0].request_service_id)||qty===null||unit<=0n||integer(v[0].scheduled_quantity)!==qty||money(l.line_total)!==qty*unit)return stop("LINE_AMOUNT_HOLD");
   visitIds.add(v[0].request_service_id);
   if(v[0].executed_quantity===null)pending++;
   else if(integer(v[0].executed_quantity)!==qty)return stop("QUANTITY_CHANGED_HOLD");
   const grossUnit=round(unit*115n,100n),lineGross=grossUnit*qty;
   if(round(lineGross*100n,115n)!==unit*qty)roundingHolds++;
   netSum+=unit*qty;grossSum+=lineGross;
  }
  if(netSum!==beforeNet)return stop("LINE_NET_TOTAL_HOLD");
  const net=round(gross*100n,115n),vat=gross-net;
  const totals={currency:"SAR",beforeNet:fmt(beforeNet),beforeVat:fmt(beforeVat),beforeGross:fmt(beforeGross),discountGross:fmt(discount),net:fmt(net),vat:fmt(vat),gross:fmt(gross),lineGross:fmt(grossSum),expectedRemoteSubtotal:fmt(net+discount)};
  const common={totals,lineCount:lines.length,quantityPending:pending,quantitiesRecorded:pending===0,roundingHolds,discountBasis:"gross_fixed_amount",remoteWriteSchemaVerified:false};
  const received=collection&&typeof collection.new_collected_at==="string"&&Number.isFinite(Date.parse(collection.new_collected_at))&&typeof collection.new_method==="string"&&collection.new_method.trim()&&money(collection.new_amount)===gross;
  common.collectionAmountMatched=Boolean(received);
  if(roundingHolds||grossSum!==beforeGross)return stop("LINE_GROSS_ROUNDING_HOLD",common);
  if(vat!==round(net*15n,100n))return stop("VAT_ROUNDING_HOLD",common);
  if(discount>0n&&lines.length!==1)return stop("MULTILINE_DISCOUNT_ALLOCATION_HOLD",common);
  if(!received)return stop("COLLECTION_AMOUNT_HOLD",common);
  return {...stop("GROSS_DISCOUNT_MATH_MATCH",common),status:"PREVIEW_ONLY",mathVerified:true};
 }catch{return stop("DISCOUNT_INPUT_HOLD");}
}

export function normalizeCustomerContactText(value){
 return typeof value==="string"?value.normalize("NFC").replace(/[\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]/gu,"").trim().replace(/\s+/gu," "):"";
}

export function normalizeCustomerPhone(value,loose=false){
 if(typeof value!=="string"||!value.trim())return "";
 let x=normalizeCustomerContactText(value).replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776));
 x=loose?x.replace(/[^0-9]/g,""):x.replace(/[\s()-]/g,"");
 if(/^\+?9665\d{8}$/.test(x))return x.replace(/^\+/,"");
 if(/^009665\d{8}$/.test(x))return x.slice(2);
 if(/^05\d{8}$/.test(x))return "966"+x.slice(1);
 if(/^5\d{8}$/.test(x))return "966"+x;
 return "";
}

export function parseCustomerCoveragePage(body,page,per=100){
 const bad=()=>{throw Error("CUSTOMER_PAGE_HOLD");},num=v=>["number","string"].includes(typeof v)&&/^\d{1,8}$/.test(String(v))?Number(v):NaN;
 const fields=["id","business_name","first_name","last_name","phone1","phone2","branch_id","suspend"];
 if(!body||typeof body!=="object"||Array.isArray(body)||body.success===false||body.result==="failed"||Number(body.code)>=400)bad();
 const p=body.pagination??body,total=num(p.total),pages=num(p.last_page);
 if(!Number.isSafeInteger(total)||pages!==Math.max(1,Math.ceil(total/per))||pages>20||num(p.current_page)!==page||num(p.per_page)!==per||page>pages||!Array.isArray(body.data)||body.data.length!==Math.min(per,total-(page-1)*per)||(total===0?(p.from!==null||p.to!==null):(num(p.from)!==(page-1)*per+1||num(p.to)!==(page-1)*per+body.data.length)))bad();
 const rows=body.data.map(r=>{
  if(!r||typeof r!=="object"||Array.isArray(r)||!fields.every(k=>Object.hasOwn(r,k))||!/^[1-9]\d{0,14}$/.test(String(r.id))||String(r.branch_id)!=="1"||!["0","1"].includes(String(r.suspend))||!["business_name","first_name","last_name","phone1","phone2"].every(k=>r[k]===null||typeof r[k]==="string"&&r[k].length<=500))bad();
  return Object.fromEntries(fields.map(k=>[k,r[k]]));
 });
 return {rows,total,pages};
}

export function reviewCustomerIdentity(local,linkedId,coverage,duplicateApproval=null){
 const result=(reason,extra={})=>({reason,searchComplete:false,creationAllowed:false,linkAllowed:false,customerAbsenceProven:false,writeAttempts:0,...extra});
 const name=v=>normalizeCustomerContactText(v).toLowerCase();
 try{
  const a=normalizeCustomerPhone(local.phone),b=normalizeCustomerPhone(local.normalized_phone),secondary=normalizeCustomerPhone(local.secondary_phone),primary=a||b,identity=name(local.customer_name);
  if(!primary||!identity||a&&b&&a!==b||[[local.phone,a],[local.normalized_phone,b],[local.secondary_phone,secondary]].some(([raw,n])=>raw!=null&&String(raw).trim()&&!n)||linkedId!==null&&!/^[1-9]\d{0,14}$/.test(String(linkedId)))return result("LOCAL_IDENTITY_HOLD");
  if(coverage?.readComplete!==true||!Array.isArray(coverage.rows)||coverage.rows.length!==coverage.total||coverage.rows.length>2000)return result("CUSTOMER_SEARCH_INCOMPLETE");
  const seen=new Set(),matches=[],names=[],possible=[];const phones=new Set([primary,secondary].filter(Boolean));
  for(const r of coverage.rows){
   if(!r||!/^[1-9]\d{0,14}$/.test(String(r.id))||seen.has(String(r.id))||String(r.branch_id)!=="1"||!["0","1"].includes(String(r.suspend))||!["business_name","first_name","last_name","phone1","phone2"].every(k=>Object.hasOwn(r,k)&&(r[k]===null||typeof r[k]==="string")))return result("CUSTOMER_SEARCH_INCOMPLETE");
   seen.add(String(r.id));const n=[name(r.business_name),name([r.first_name,r.last_name].filter(Boolean).join(" "))],valid=n.includes(identity),raw=[r.phone1,r.phone2],strict=raw.map(x=>normalizeCustomerPhone(x)),loose=raw.map(x=>normalizeCustomerPhone(x,true));
   const hit=loose.some(x=>x&&phones.has(x));
   if(valid)names.push(String(r.id));
   if(hit){possible.push(String(r.id));if(valid&&strict.includes(primary)&&String(r.suspend)==="0"&&!loose.some((x,i)=>x&&phones.has(x)&&strict[i]!==x))matches.push(String(r.id));}
  }
  const common={searchComplete:true,scannedCount:seen.size,phoneCandidateCount:possible.length,nameCandidateCount:names.length,verifiedCandidateCount:matches.length};
  // An explicit server-side reviewed selection is valid only for the exact
  // complete candidate group that was independently approved. Never infer it
  // from the request body or a phone/name similarity heuristic.
  if(duplicateApproval!==null&&duplicateApproval!==undefined){
   const approved=duplicateApproval,primaryId=String(approved?.primaryId??"");
   const held=()=>result(linkedId===null?"IDENTITY_OR_DUPLICATE_REVIEW":"LINK_IDENTITY_HOLD",common);
   if(!/^[1-9]\d{0,14}$/.test(primaryId)||!Array.isArray(approved?.rows)||approved.rows.length<2||approved.rows.length>20)return held();
   const ids=approved.rows.map(row=>Array.isArray(row)?row[0]:null);
   if(new Set(ids).size!==ids.length||!ids.includes(primaryId)||ids.some(id=>typeof id!=="string"||!/^[1-9]\d{0,14}$/.test(id)))return held();
   const exactIds=actual=>actual.length===ids.length&&ids.every(id=>actual.includes(id));
   if(!exactIds(matches)||!exactIds(possible)||!exactIds(names))return held();
   const group=coverage.rows.filter(r=>ids.includes(String(r.id)));
   if(group.some(r=>name(r.business_name)!==identity||![primary,secondary].filter(Boolean).every(ph=>[r.phone1,r.phone2].map(x=>normalizeCustomerPhone(x)).includes(ph))))return held();
   const canonical=canonicalCustomerCoverage({readComplete:true,total:group.length,rows:group});
   if(JSON.stringify(canonical.rows)!==JSON.stringify(approved.rows))return held();
   if(linkedId!==null)return String(linkedId)===primaryId?result("LINK_IDENTITY_MATCH",{...common,reviewedDuplicate:true}):held();
   return result("EXISTING_LINK_REVIEW_READY",{...common,reviewedDuplicate:true});
  }
  if(linkedId!==null)return result(matches.length===1&&possible.length===1&&matches[0]===String(linkedId)?"LINK_IDENTITY_MATCH":"LINK_IDENTITY_HOLD",common);
  if(possible.length===1&&matches.length===1)return result("EXISTING_LINK_REVIEW_READY",common);
  if(possible.length||names.length)return result("IDENTITY_OR_DUPLICATE_REVIEW",common);
  return result("CUSTOMER_CREATION_REVIEW_READY",{...common,absenceProvisional:true});
 }catch{return result("CUSTOMER_SEARCH_INCOMPLETE");}
}

export function canonicalCustomerCoverage(coverage){
 const fields=["id","business_name","first_name","last_name","phone1","phone2","branch_id","suspend"];
 if(coverage?.readComplete!==true||!Number.isSafeInteger(coverage.total)||!Array.isArray(coverage.rows)||coverage.rows.length!==coverage.total||coverage.total>2000)throw Error("CUSTOMER_COVERAGE_HOLD");
 const seen=new Set(),rows=[];
 for(const r of coverage.rows){
  if(!r||!fields.every(k=>Object.hasOwn(r,k))||!/^[1-9]\d{0,14}$/.test(String(r.id))||seen.has(String(r.id))||String(r.branch_id)!=="1"||!["0","1"].includes(String(r.suspend))||!fields.slice(1,6).every(k=>r[k]===null||typeof r[k]==="string"&&r[k].length<=500))throw Error("CUSTOMER_COVERAGE_ROW_HOLD");
  seen.add(String(r.id));rows.push(fields.map(k=>r[k]===null?null:String(r[k])));
 }
 rows.sort((a,b)=>Number(a[0])-Number(b[0]));
 return {version:1,branchId:"1",total:coverage.total,rows};
}

export function createAppointmentPreflight({authenticate,isAdmin,readScope,readCustomers,digest=async value=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(value))),b=>b.toString(16).padStart(2,"0")).join("")}){
 const fixed={dispatchAllowed:false,financialApproved:false,customerCreationAllowed:false,customerLinkAllowed:false,localConfirmationAllowed:false,writeAttempts:0};
 const out=(reason,http=200,extra={})=>({http,data:{buildTag:"P0920BC2_R2_APPOINTMENT_PREFLIGHT",status:"HOLD",reason,...extra,...fixed}});
 const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 return async(body,token)=>{
  if(typeof token!=="string"||!/^Bearer [^\s]+$/.test(token))return out("AUTH_REQUIRED",401);
  if(!body||typeof body!=="object"||Array.isArray(body)||Object.keys(body).sort().join(",")!=="action,requestNumber"||body.action!=="appointment_preflight"||typeof body.requestNumber!=="string"||!/^INS-\d{4}-\d{6}$/.test(body.requestNumber))return out("INPUT_HOLD",400);
  try{
   const actor=await authenticate(token);if(!uuid(actor)||await isAdmin(actor)!==true)return out("DENIED",403);
   let a;try{a=await readScope(body.requestNumber,actor);}catch{return out("APPOINTMENT_SCOPE_READ_HOLD");}
   if(a?.requestNumber!==body.requestNumber||a?.scopeReady!==true)return out("APPOINTMENT_SCOPE_HOLD");
   const discount=reviewGrossDiscount(a.request,a.lines,a.visitLines,a.collection);
   const precision=reviewPrecisionContract(discount,a.lines);
   const fixedDiscount=reviewFixedDiscountCandidate(precision,a.lines);
   let customer;try{
    const observedFrom=new Date().toISOString(),coverage=await readCustomers(),canonical=canonicalCustomerCoverage(coverage);
    const sha256=await digest(JSON.stringify(canonical));
    if(typeof sha256!=="string"||!/^[a-f0-9]{64}$/.test(sha256))throw Error("COVERAGE_DIGEST_HOLD");
    customer={...reviewCustomerIdentity(a.customer,a.linkedId,coverage,a.duplicateApproval),coverage:{version:1,total:canonical.total,sha256,observedFrom,observedTo:new Date().toISOString(),independentCoverageVerified:false}};
   }catch{customer={reason:"CUSTOMER_SEARCH_INCOMPLETE",searchComplete:false,creationAllowed:false,linkAllowed:false,customerAbsenceProven:false,writeAttempts:0};}
   if(await isAdmin(actor)!==true)return out("DENIED",403);
   let b;try{b=await readScope(body.requestNumber,actor);}catch{return out("APPOINTMENT_SCOPE_RECHECK_HOLD");}if(b?.scopeReady!==true||JSON.stringify(a)!==JSON.stringify(b))return out("APPOINTMENT_SCOPE_CHANGED");
   // Only after the authorized scope is re-read unchanged may the wizard
   // display its own customer fields and a verified linked account ID.
   const profile={};
   for(const key of ["customer_number","customer_name","phone","secondary_phone","customer_type","email","appointment_address","customer_address","city","district","region"]){
    const value=a.customer?.[key];if(typeof value==="string"&&value.length<=500)profile[key]=value;
   }
   if(customer.searchComplete===true&&customer.reason==="LINK_IDENTITY_MATCH"&&/^[1-9]\d{0,14}$/.test(String(a.linkedId)))profile.daftraId=String(a.linkedId);
   return out("READ_ONLY_APPOINTMENT_REVIEW",200,{status:"READ_ONLY",requestNumber:body.requestNumber,discount,precision,fixedDiscount,customer:{...customer,profile}});
  }catch{return out("APPOINTMENT_READ_HOLD");}
 };
}
