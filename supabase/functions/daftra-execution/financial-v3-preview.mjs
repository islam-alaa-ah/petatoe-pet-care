// P09.20C1: exact fixed-amount, tax-inclusive financial preview. No issue authority or remote write.
export function reviewPrecisionContract(base,lines){
 const stop=(reason,extra={})=>({schemaVersion:3,status:"HOLD",reason,mathVerified:false,remotePrecisionVerified:false,remoteWriteSchemaVerified:false,dispatchAllowed:false,financialApproved:false,writeAttempts:0,...extra});
 const cents=v=>{if(!["number","string"].includes(typeof v)||!/^\d{1,10}(?:\.\d{1,2})?$/.test(String(v)))throw Error("AMOUNT");const [a,b=""]=String(v).split(".");return BigInt(a)*100n+BigInt(b.padEnd(2,"0"));};
 const fmt=(n,scale=2)=>{const d=10n**BigInt(scale);return `${n/d}.${String(n%d).padStart(scale,"0")}`;};
 const round=(n,d)=>(n*2n+d)/(d*2n);
 try{
  if(!["GROSS_DISCOUNT_MATH_MATCH","LINE_GROSS_ROUNDING_HOLD"].includes(base?.reason)||!base.totals||base.collectionAmountMatched!==true||!Array.isArray(lines)||lines.length!==base.lineCount||lines.length<1||lines.length>20)return stop("BASE_REVIEW_HOLD");
  const t=base.totals,netBefore=cents(t.beforeNet),vatBefore=cents(t.beforeVat),grossBefore=cents(t.beforeGross),discount=cents(t.discountGross),total=cents(t.gross);
  if(netBefore<=0n||grossBefore!==netBefore+vatBefore||vatBefore!==round(netBefore*15n,100n)||grossBefore-discount!==total||total<=0n||discount<0n||discount>0n&&lines.length!==1)return stop("FINANCIAL_SCOPE_HOLD");
  let netSum=0n,unitCentsGross=0n,exactGross=0n,roundedLineGross=0n;const seen=new Set();
  for(const l of lines){
   if(typeof l?.id!=="string"||!l.id||seen.has(l.id)||!["string","number"].includes(typeof l.quantity)||!/^[1-9]\d{0,5}$/.test(String(l.quantity)))return stop("LINE_SCOPE_HOLD");
   seen.add(l.id);const q=BigInt(l.quantity),n=cents(l.unit_price),g=n*115n;
   if(n<=0n||cents(l.line_total)!==n*q)return stop("LINE_VALUE_HOLD");
   netSum+=n*q;unitCentsGross+=round(g,100n)*q;exactGross+=g*q;roundedLineGross+=round(g*q,100n);
  }
  if(netSum!==netBefore||round(exactGross,100n)!==grossBefore)return stop("EXACT_TOTAL_HOLD");
  const net=round(total*100n,115n),vat=total-net;
  if(net!==cents(t.net)||vat!==cents(t.vat)||vat!==round(net*15n,100n))return stop("AFTER_DISCOUNT_VAT_HOLD");
  const twoDecimals=unitCentsGross===grossBefore&&base.reason==="GROSS_DISCOUNT_MATH_MATCH";
  const selected=twoDecimals?"UNIT_2DP":"UNIT_4DP_INVOICE_TOTAL_ROUNDING";
  return {...stop(twoDecimals?"MATH_MATCH_2DP":"MATH_MATCH_4DP_REMOTE_PRECISION_HOLD"),status:"PREVIEW_ONLY",mathVerified:true,pricePrecision:selected,requiresInvoiceLevelRounding:roundedLineGross!==grossBefore,quantitiesRecorded:base.quantitiesRecorded===true,quantityPending:base.quantityPending,totals:{currency:"SAR",netBeforeDiscount:fmt(netBefore),vatBeforeDiscount:fmt(vatBefore),grossBeforeDiscount:fmt(grossBefore),grossDiscount:fmt(discount),grossUnit2dpSum:fmt(unitCentsGross),grossUnit4dpExactSum:fmt(exactGross,4),grossUnit4dpRoundedSum:fmt(round(exactGross,100n)),sumIndividuallyRoundedLines:fmt(roundedLineGross),net:fmt(net),vat:fmt(vat),gross:fmt(total),expectedRemoteSubtotal:fmt(net+discount)},headerDiscountKind:discount>0n?"fixed_gross_amount":"none",remoteAcceptanceRequired:true};
 }catch{return stop("PRECISION_INPUT_HOLD");}
}
