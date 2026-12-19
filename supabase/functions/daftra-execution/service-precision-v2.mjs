// P09.25C: inclusive VAT precision for the existing single-service v2 contract.
// Daftra stores inverse-tax components at higher precision. No change to invoice price or amount.
import {verifyFixedDiscountJournals} from './fixed-discount-v3.mjs';
const SCALE=100000000000000n, CENT=SCALE/100n, TOL=100000000n;
const amount=v=>{if(!["string","number"].includes(typeof v)||!/^\d{1,12}(?:\.\d{1,14})?$/.test(String(v)))throw Error("SERVICE_PRECISION_AMOUNT");const [a,b=""]=String(v).split(".");return BigInt(a)*SCALE+BigInt(b.padEnd(14,"0"));};
const close=(a,b)=>(a>=b?a-b:b-a)<=TOL;
const cents=v=>(v+CENT/2n)/CENT;
const round4=v=>{const step=SCALE/10000n;return (v+step/2n)/step*step;};
function expectedServiceAmounts(plan){
 const i=plan?.intent,l=i?.lines?.[0],e=plan?.paymentEvents?.[0];
 if(plan?.schemaVersion!==2||i?.branchId!=="1"||i.lines?.length!==1||l?.stock!==false||l.expectedType!=="2"||l.taxId!=="1"||l.approvedUnitBasis!==null||i.headerDiscount!=null||!/^[1-9]\d{0,5}$/.test(String(l.quantity))||plan.paymentEvents?.length!==1||e?.treasuryId!=="2"||!["bank","manual_payment_20"].includes(e.method))throw Error("SERVICE_PRECISION_SCOPE");
 const net=amount(i.net),vat=amount(i.vat),gross=amount(i.gross),netUnit=amount(l.netUnit),grossUnit=amount(l.grossUnit),qty=BigInt(l.quantity);
 const exactNet=(gross*100n+57n)/115n,exactVat=gross-exactNet;
 if([net,vat,gross,netUnit,grossUnit].some(x=>x<=0n||x%CENT!==0n)||net+vat!==gross||grossUnit*qty!==gross||netUnit*qty!==net||cents(exactNet)!==net/CENT||cents(exactVat)!==vat/CENT||amount(e.amount)!==gross)throw Error("SERVICE_PRECISION_TOTAL");
 return {net,vat,gross,exactNet,exactVat};
}
export function isSingleServiceV2Precision(plan){try{expectedServiceAmounts(plan);return true;}catch{return false;}}
export function verifySingleServiceV2Tax(plan,header,tax){
 try{const ex=expectedServiceAmounts(plan),t=tax?.[0];
 return Array.isArray(tax)&&tax.length===1&&/^[1-9]\d{0,14}$/.test(String(header?.id))&&String(t.invoice_id)===String(header.id)&&String(t.tax_id)==="1"&&String(t.included)==="1"&&amount(t.value)===15n*SCALE&&(amount(t.invoice_value)===round4(ex.exactVat)||close(amount(t.invoice_value),ex.exactVat));}catch{return false;}
}
export function verifySingleServiceV2Arithmetic(plan,header,rows,tax){
 try{const ex=expectedServiceAmounts(plan),line=rows?.[0];return Array.isArray(rows)&&rows.length===1&&amount(header.summary_total)===ex.gross&&amount(header.summary_paid)===ex.gross&&close(amount(header.summary_subtotal),ex.exactNet)&&amount(line.subtotal)===ex.gross&&close(amount(line.summary_tax1),ex.exactVat)&&verifySingleServiceV2Tax(plan,header,tax);}catch{return false;}
}
export function verifySingleServiceV2Journals(plan,expected,ij,pj){
 if(!isSingleServiceV2Precision(plan)||expected.net!==plan.intent.net||expected.vat!==plan.intent.vat||expected.gross!==plan.intent.gross)return {financialPostingVerified:false,reason:"SERVICE_V2_PRECISION_SCOPE_HOLD"};
 const result=verifyFixedDiscountJournals(expected,ij,pj);
 return result.financialPostingVerified===true?{...result,reason:"SERVICE_V2_PRECISE_JOURNALS_MATCH"}:result;
}
