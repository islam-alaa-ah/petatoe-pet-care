// Versioned native inclusive VAT arithmetic. Not a dispatch contract or authorization.
export const GROSS_NATIVE_BASIS="GROSS_NATIVE_2DP_V1";
const MAX=99999999999999n,UNIT_MAX=1000000000n;
const id=v=>typeof v==="string"&&/^[1-9]\d{0,14}$/.test(v);
const ratio=(n,d)=>({numerator:n.toString(),denominator:d.toString()});
const dec=n=>(n/100n).toString()+"."+(n%100n).toString().padStart(2,"0");
function cents(v,limit=MAX){
 if(typeof v!=="string"||!/^(?:0|[1-9]\d{0,11})(?:\.\d{1,2})?$/.test(v))throw Error("GROSS_NATIVE_AMOUNT");
 const [a,b=""]=v.split("."),n=BigInt(a)*100n+BigInt(b.padEnd(2,"0"));
 if(n>limit)throw Error("GROSS_NATIVE_LIMIT");return n;
}
export function nativeGrossAmounts(lines,discountAmount="0.00"){
 if(!Array.isArray(lines)||lines.length<1||lines.length>20)throw Error("GROSS_NATIVE_LINES");
 const items=lines.map(l=>{
  if(!l||!id(l.productId)||!Number.isSafeInteger(l.quantity)||l.quantity<1||l.quantity>999999)throw Error("GROSS_NATIVE_LINE");
  const u=cents(l.grossUnit,UNIT_MAX);return {productId:l.productId,quantity:l.quantity,unit:u,gross:u*BigInt(l.quantity)};
 });
 if(new Set(items.map(l=>l.productId)).size!==items.length)throw Error("GROSS_NATIVE_DUPLICATE");
 const g=items.reduce((s,l)=>s+l.gross,0n),d=cents(discountAmount);
 if(g>MAX||d>g)throw Error("GROSS_NATIVE_TOTAL");
 const f=g-d,b=g||1n,n=(f*100n+57n)/115n;
 return {basis:GROSS_NATIVE_BASIS,taxRate:"15.00",taxIncluded:true,dispatchAllowed:false,financialApproved:false,
 grossBeforeDiscount:dec(g),discount:dec(d),gross:dec(f),net:dec(n),vat:dec(f-n),
 raw:{netBeforeDiscount:ratio(g,115n),net:ratio(f,115n),vat:ratio(f*15n,11500n)},
 lines:items.map(l=>({productId:l.productId,quantity:l.quantity,grossUnit:dec(l.unit),raw:{
 grossBeforeDiscount:ratio(l.gross,100n),discount:ratio(l.gross*d,b*100n),gross:ratio(l.gross*f,b*100n),net:ratio(l.gross*f,b*115n),vat:ratio(l.gross*f*15n,b*11500n)}}))};
}
function decimalRatio(v){
 if(typeof v!=="string"&&typeof v!=="number")throw Error("GROSS_NATIVE_REMOTE_AMOUNT");
 if(typeof v==="number"&&!Number.isFinite(v))throw Error("GROSS_NATIVE_REMOTE_AMOUNT");
 const m=String(v).match(/^(\d{1,12})(?:\.(\d{1,24}))?(?:[eE]([+-]?\d{1,2}))?$/);
 if(!m)throw Error("GROSS_NATIVE_REMOTE_AMOUNT");
 const e=Number(m[3]||0)-(m[2]||"").length;if(Math.abs(e)>40)throw Error("GROSS_NATIVE_REMOTE_AMOUNT");
 let n=BigInt(m[1]+(m[2]||"")),d=1n;
 if(e>=0)n*=10n**BigInt(e);else d=10n**BigInt(-e);return [n,d];
}
function matches(v,r,exact=false){
 const [a,b]=decimalRatio(v),n=BigInt(r.numerator),d=BigInt(r.denominator),delta=a*d-n*b;
 return exact?delta===0n:(delta<0n?-delta:delta)*1000000n<=b*d;
}
const exact=(v,s)=>matches(v,ratio(cents(s),100n),true);
export function verifyNativeGrossEvidence(lines,discountAmount,h,rows,taxes,journal){
 const fail=reason=>({amountsMatch:false,reason,dispatchAllowed:false,financialApproved:false});
 try{
  const p=nativeGrossAmounts(lines,discountAmount);
  // Daftra subtracts the gross discount for summary_total and reports the net
  // after discount plus that same gross discount in summary_subtotal.
  const headerSubtotal=ratio(BigInt(p.raw.net.numerator)*100n+cents(p.discount)*115n,11500n);
  if(!h||!id(String(h.id))||h.e_invoice_status!=="Valid"||String(h.branch_id)!=="1"||h.currency_code!=="SAR"||!(h.adjustment_value===null||h.adjustment_value===""||exact(h.adjustment_value,"0.00"))||!exact(h.summary_total,p.gross)||!exact(h.summary_discount,p.discount)||!matches(h.summary_subtotal,headerSubtotal))return fail("GROSS_NATIVE_HEADER");
  if(!Array.isArray(taxes)||taxes.length!==1||String(taxes[0].invoice_id)!==String(h.id)||String(taxes[0].tax_id)!=="1"||String(taxes[0].included)!=="1"||!exact(taxes[0].value,"15.00")||!matches(taxes[0].invoice_value,p.raw.vat))return fail("GROSS_NATIVE_TAX");
  if(!Array.isArray(rows)||rows.length!==p.lines.length)return fail("GROSS_NATIVE_ROWS");
  for(const l of p.lines){
   const found=rows.filter(r=>String(r.product_id)===l.productId),r=found[0];
   if(found.length!==1||String(r.invoice_id)!==String(h.id)||String(r.tax1)!=="1"||!(r.tax2===null||String(r.tax2)==="0")||!exact(r.quantity,dec(BigInt(l.quantity)*100n))||!exact(r.unit_price,l.grossUnit)||!matches(r.subtotal,l.raw.gross)||!matches(r.calculated_discount,l.raw.discount)||!matches(r.summary_tax1,l.raw.vat))return fail("GROSS_NATIVE_ROW");
  }
  // This verifies journal amounts only; caller must establish account identity/document binding.
  if(journal!==undefined&&(!journal||!exact(journal.receivableDebit,p.gross)||!matches(journal.salesCredit,p.raw.net)||!matches(journal.vatCredit,p.raw.vat)))return fail("GROSS_NATIVE_JOURNAL");
  return {amountsMatch:true,reason:"GROSS_NATIVE_AMOUNT_EVIDENCE_MATCH",journalAmountsMatch:journal!==undefined,dispatchAllowed:false,financialApproved:false};
 }catch{return fail("GROSS_NATIVE_INVALID");}
}

// The undiscounted XML sample rounds each line before aggregating the document.
// API and journal amounts are verified separately against unrounded fractions.
export function verifyNativeGrossXmlAmounts(lines, xml) {
  const result = (amountsMatch, reason, totals = {}) => ({
    amountsMatch, reason, ...totals, dispatchAllowed: false, financialApproved: false
  });
  try {
    const plan = nativeGrossAmounts(lines);
    if (!xml || xml.currency !== "SAR" || !Array.isArray(xml.lines) || xml.lines.length !== plan.lines.length ||
        !exact(xml.discount, "0.00") || !exact(xml.prepaid, "0.00") ||
        !(xml.payableRounding === null || exact(xml.payableRounding, "0.00"))) {
      return result(false, "GROSS_NATIVE_XML_SCOPE");
    }

    const netOf = gross => (gross * 100n + 57n) / 115n;
    let net = 0n;
    let vat = 0n;
    for (const line of plan.lines) {
      const rows = xml.lines.filter(row => row.productId === line.productId);
      const row = rows[0];
      const unitGross = cents(line.grossUnit);
      const lineGross = unitGross * BigInt(line.quantity);
      const lineNet = netOf(lineGross);
      const lineVat = lineGross - lineNet;
      if (rows.length !== 1 || !exact(row.quantity, dec(BigInt(line.quantity) * 100n)) ||
          !exact(row.baseQuantity, "1.00") || !exact(row.taxRate, "15.00") ||
          !exact(row.netUnit, dec(netOf(unitGross))) || !exact(row.net, dec(lineNet)) ||
          !exact(row.vat, dec(lineVat)) || !exact(row.gross, dec(lineGross))) {
        return result(false, "GROSS_NATIVE_XML_LINE");
      }
      net += lineNet;
      vat += lineVat;
    }

    if (![xml.lineExtension, xml.net, xml.taxable].every(value => exact(value, dec(net))) ||
        ![xml.vat, xml.categoryVat].every(value => exact(value, dec(vat))) ||
        ![xml.gross, xml.payable].every(value => exact(value, plan.gross))) {
      return result(false, "GROSS_NATIVE_XML_TOTAL");
    }
    return result(true, "GROSS_NATIVE_XML_AMOUNT_EVIDENCE_MATCH", {net: dec(net), vat: dec(vat), gross: plan.gross});
  } catch {
    return result(false, "GROSS_NATIVE_XML_INVALID");
  }
}
