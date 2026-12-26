// P09.26B: same-month non-stock multi-service contract, exact payable in 4DP.
// Accounting/supply day is preserved; the electronic issue date is independently verified.
import {verifyFixedDiscountJournals} from './fixed-discount-v3.mjs';
import {verifyPaidServiceJournals} from './paid-service-journal-verifier.mjs';
const SCALE=100000000000000n,CENT=SCALE/100n,STEP=SCALE/10000n,TOL=100000000n;
const amount=v=>{if(!["number","string"].includes(typeof v)||!/^\d{1,12}(?:\.\d{1,14})?$/.test(String(v)))throw Error("MULTI_AMOUNT");const [a,b=""]=String(v).split(".");return BigInt(a)*SCALE+BigInt(b.padEnd(14,"0"));};
const close=(a,b)=>a>=b?a-b<=TOL:b-a<=TOL;
const rounded=(v,step)=>(v+step/2n)/step*step;
const inverse=v=>(v*100n+57n)/115n;
const equivalent=(actual,exact)=>close(actual,exact)||actual===rounded(exact,STEP)||actual===rounded(exact,CENT);
const day=x=>typeof x==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const id=x=>/^[1-9]\d{0,14}$/.test(String(x));
export const generalPaidMarker=i=>i?.roundingContract==="EXPANDED_PAID_EXACT_4DP";
export const multiMarker=i=>i?.roundingContract==="MULTI_SERVICE_EXACT_4DP"||generalPaidMarker(i);
function multiMath(i){
 if(!multiMarker(i)||!Array.isArray(i.lines)||i.lines.length<(generalPaidMarker(i)?1:2)||i.lines.length>20||new Set(i.lines.map(l=>String(l.productId))).size!==i.lines.length)throw Error("MULTI_SCOPE");
 const net=amount(i.net),vat=amount(i.vat),gross=amount(i.gross);
 if([net,vat,gross].some(v=>v<=0n||v%CENT!==0n)||net+vat!==gross||rounded(net*15n/100n,CENT)!==vat||rounded(inverse(gross),CENT)!==net)throw Error("MULTI_TOTAL");
 let exact=0n,sum=0n,sumNet=0n,sumRounded=0n,changed=0;
 const lines=i.lines.map(l=>{
  if(!id(l.productId)||String(l.taxId)!=="1"||(generalPaidMarker(i)?(typeof l.stock!=="boolean"||!["1","2"].includes(l.expectedType)||l.stock&&l.expectedType!=="1"||!Object.hasOwn(l,"approvedUnitBasis")||(l.approvedUnitBasis!==null&&(!l.stock||!["189","270","275"].includes(String(l.productId))||l.approvedUnitBasis.templateId!==1||l.approvedUnitBasis.baseFactor!==1||l.approvedUnitBasis.retailFactorId!==0||l.approvedUnitBasis.buyFactorId!==0||l.approvedUnitBasis.priceBasis!=="crm_quantity_one_base_pack_gross_price_from_appointment"))):(l.stock!==false||l.expectedType!=="2"||l.approvedUnitBasis!==null))||!/^[1-9]\d{0,5}$/.test(String(l.quantity)))throw Error("MULTI_LINE");
  const q=BigInt(l.quantity),n=amount(l.netUnit),u=amount(l.grossUnit),original=n*115n/100n;
  if(n<=0n||n%CENT!==0n||u<=0n||u%STEP!==0n||rounded(inverse(u),CENT)!==n||rounded(inverse(u*q),CENT)!==n*q)throw Error("MULTI_PRICE");
  if(original!==u)changed++;
  exact+=original*q;sum+=u*q;sumNet+=n*q;sumRounded+=rounded(u*q,CENT);
  return {productId:String(l.productId),gross:u*q,vat:u*q-inverse(u*q)};
 });
 if(changed>1||rounded(exact,CENT)!==gross||sum!==gross||sumNet!==net||(sumRounded>gross?sumRounded-gross:gross-sumRounded)>CENT)throw Error("MULTI_ALLOCATION");
 return {net,vat,gross,exactNet:inverse(gross),exactVat:gross-inverse(gross),lines};
}
export function verifyMultiMath(i){try{multiMath(i);return true;}catch{return false;}}
function expected(plan){
 const i=plan?.intent,e=plan?.paymentEvents?.[0];
 if(plan?.schemaVersion!==2||i?.branchId!=="1"||i.headerDiscount!=null||!day(i.executionDate)||!day(i.issueDate)||i.invoiceDate!==i.issueDate||i.issueDate<i.executionDate||i.issueDate.slice(0,7)!==i.executionDate.slice(0,7)||plan.paymentEvents?.length!==1||e?.date!==i.executionDate||e?.treasuryId!=="2"||(generalPaidMarker(i)?!["bank","manual_payment_20"].includes(e.method):e.method!=="bank"))throw Error("MULTI_PLAN");
 const ex=multiMath(i);if(amount(e.amount)!==ex.gross)throw Error("MULTI_PAYMENT");return ex;
}
export function isMultiServiceV2(plan){try{expected(plan);return true;}catch{return false;}}
export function verifyMultiIssueDate(plan,inv){return isMultiServiceV2(plan)&&inv?.issue_date===plan.intent.issueDate&&typeof inv.submission_date==="string"&&/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(inv.submission_date)&&inv.submission_date.slice(0,10)>=plan.intent.issueDate&&inv.date===plan.intent.invoiceDate;}
export function verifyMultiTax(plan,header,tax){try{const ex=expected(plan),t=tax?.[0];return Array.isArray(tax)&&tax.length===1&&id(header.id)&&String(t.invoice_id)===String(header.id)&&String(t.tax_id)==="1"&&String(t.included)==="1"&&amount(t.value)===15n*SCALE&&equivalent(amount(t.invoice_value),ex.exactVat);}catch{return false;}}
export function verifyMultiArithmetic(plan,header,rows,tax){try{const ex=expected(plan);if(!verifyMultiIssueDate(plan,header)||!Array.isArray(rows)||rows.length!==ex.lines.length||amount(header.summary_total)!==ex.gross||amount(header.summary_paid)!==ex.gross||!equivalent(amount(header.summary_subtotal),ex.exactNet)||!verifyMultiTax(plan,header,tax))return false;return ex.lines.every(l=>{const found=rows.filter(r=>String(r.product_id)===l.productId);return found.length===1&&equivalent(amount(found[0].subtotal),l.gross)&&equivalent(amount(found[0].summary_tax1),l.vat);});}catch{return false;}}
export function verifyMultiJournals(plan,exp,ij,pj){if(!isMultiServiceV2(plan)||exp.net!==plan.intent.net||exp.vat!==plan.intent.vat||exp.gross!==plan.intent.gross||exp.executionDate!==plan.intent.executionDate)return {financialPostingVerified:false,reason:"MULTI_JOURNAL_SCOPE_HOLD"};if(ij?.date!==plan.intent.invoiceDate||pj?.date!==plan.paymentEvents[0].date)return {financialPostingVerified:false,reason:"MULTI_JOURNAL_DATE_HOLD"};const dates={...exp,invoiceDate:plan.intent.invoiceDate,paymentDate:plan.paymentEvents[0].date};const exact=verifyFixedDiscountJournals(dates,ij,pj);return exact.financialPostingVerified===true?exact:verifyPaidServiceJournals(dates,ij,pj);}

export function unitMatchesPlan(row,line){
 if(!row||!Object.hasOwn(row,"unit_factor")||!Object.hasOwn(row,"unit_factor_id"))return false;
 if(line?.approvedUnitBasis==null)return row.unit_factor===null&&row.unit_factor_id===null;
 const b=line.approvedUnitBasis;
 if(!["189","270","275"].includes(String(line.productId))||b.templateId!==1||b.baseFactor!==1||b.retailFactorId!==0)return false;
 if(row.unit_factor!==null&&row.unit_factor_id!==null)return String(row.unit_factor_id)==="0"&&Number(row.unit_factor)===1;
 // Daftra serializes an implicit base pack with both factors null but explicit unit names.
 // Only accept the unique approved base factor, never a missing field or a partial factor.
 if(row.unit_factor!==null||row.unit_factor_id!==null||b.buyFactorId!==0||b.priceBasis!=="crm_quantity_one_base_pack_gross_price_from_appointment"||!Array.isArray(b.factors))return false;
 const base=b.factors.filter(x=>x.id===0&&x.factor===1&&typeof x.name==="string"&&x.name.length>0);
 return base.length===1&&b.factors.filter(x=>x.id===0).length===1&&b.factors.filter(x=>x.name===base[0].name).length===1&&row.unit_name===base[0].name&&row.unit_small_name===base[0].name;
}
