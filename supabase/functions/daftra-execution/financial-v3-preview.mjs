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
  return {...stop(twoDecimals?"MATH_MATCH_2DP":"MATH_MATCH_4DP_REMOTE_PRECISION_HOLD"),status:"PREVIEW_ONLY",mathVerified:true,pricePrecision:selected,requiresInvoiceLevelRounding:roundedLineGross!==grossBefore,quantitiesRecorded:base.quantitiesRecorded===true,quantityPending:base.quantityPending,totals:{currency:"SAR",netBeforeDiscount:fmt(netBefore),vatBeforeDiscount:fmt(vatBefore),grossBeforeDiscount:fmt(grossBefore),grossDiscount:fmt(discount),grossUnit2dpSum:fmt(unitCentsGross),grossUnit4dpExactSum:fmt(exactGross,4),grossUnit4dpRoundedSum:fmt(round(exactGross,100n)),sumIndividuallyRoundedLines:fmt(roundedLineGross),net:fmt(net),vat:fmt(vat),gross:fmt(total),expectedRemoteSubtotal:fmt(net+discount)},headerDiscountKind:discount>0n?"fixed_gross_amount":"none",remoteAcceptanceRequired:true,...(!twoDecimals&&discount===0n&&lines.length>1?{exactPayableCandidate:reviewExactPayable4dp(base,lines)}:{})};
 }catch{return stop("PRECISION_INPUT_HOLD");}
}

// P09.25E: alternative exact-payable candidate for a no-discount, multi-line preview.
// The remote API, electronic invoice, and posting are NOT established by arithmetic.
// This never grants issue authority, changes CRM prices, or supplies a dispatch plan.
export function reviewExactPayable4dp(base,lines){
 const hold=(reason)=>({status:"HOLD",reason,mathVerified:false,remotePrecisionVerified:false,remoteWriteSchemaVerified:false,financialApproved:false,dispatchAllowed:false,writeAttempts:0});
 const round=(n,d)=>(2n*n+d)/(2n*d);
 const fmt=(n,s=4)=>{const k=10n**BigInt(s);return (n<0n?"-":"")+`${(n<0n?-n:n)/k}.${String((n<0n?-n:n)%k).padStart(s,"0")}`;};
 const cents=v=>{if(!["number","string"].includes(typeof v)||!/^\d{1,10}(?:\.\d{1,2})?$/.test(String(v)))throw Error("AMOUNT");const [a,b=""]=String(v).split(".");return BigInt(a)*100n+BigInt(b.padEnd(2,"0"));};
 try{
  if(base?.reason!=="LINE_GROSS_ROUNDING_HOLD"||base.collectionAmountMatched!==true||!base.totals||!Array.isArray(lines)||lines.length<2||lines.length>20||lines.length!==base.lineCount||cents(base.totals.discountGross)!==0n)return hold("EXACT_PAYABLE_SCOPE_HOLD");
  const net=cents(base.totals.net),vat=cents(base.totals.vat),gross=cents(base.totals.gross);
  if(net<=0n||net+vat!==gross||vat!==round(net*15n,100n)||net!==cents(base.totals.beforeNet)||vat!==cents(base.totals.beforeVat)||gross!==cents(base.totals.beforeGross))return hold("EXACT_PAYABLE_TOTAL_HOLD");
  const seen=new Set(),rows=[];
  for(const l of lines){
   if(typeof l?.id!=="string"||!l.id||seen.has(l.id)||!/^[1-9]\d{0,5}$/.test(String(l.quantity)))return hold("EXACT_PAYABLE_LINE_HOLD");
   seen.add(l.id);const q=BigInt(l.quantity),n=cents(l.unit_price);
   if(n<=0n||cents(l.line_total)!==q*n)return hold("EXACT_PAYABLE_LINE_VALUE_HOLD");
   rows.push({id:l.id,q,n,g:n*115n});
  }
  if(rows.reduce((a,b)=>a+b.n*b.q,0n)!==net)return hold("EXACT_PAYABLE_NET_HOLD");
  const exact=rows.reduce((a,b)=>a+b.g*b.q,0n),delta=gross*100n-exact;
  if(delta===0n||delta>50n||delta< -50n||round(exact,100n)!==gross)return hold("EXACT_PAYABLE_RESIDUAL_HOLD");
  const ordered=rows.slice().sort((a,b)=>a.id<b.id?-1:a.id>b.id?1:0);
  for(const selected of ordered){
   if(delta%selected.q!==0n)continue;
   const proposed=rows.map(x=>({...x,proposed:x.g+(x.id===selected.id?delta/x.q:0n)}));
   if(proposed.some(x=>x.proposed<=0n||round(x.proposed,115n)!==x.n||round(x.proposed*x.q,115n)!==x.n*x.q))continue;
   if(proposed.reduce((a,b)=>a+b.proposed*b.q,0n)!==gross*100n||proposed.reduce((a,b)=>a+round(b.proposed*b.q,100n),0n)!==gross||round(gross*100n,115n)!==net)continue;
   const roundedLineVat=proposed.reduce((a,b)=>a+round(b.proposed*b.q*15n,11500n),0n);
   return {...hold("EXACT_PAYABLE_4DP_CANDIDATE_REMOTE_HOLD"),status:"PREVIEW_ONLY",mathVerified:true,quantitiesRecorded:base.quantitiesRecorded===true,originalExactGross:fmt(exact),adjustment:fmt(delta),candidateExactGross:fmt(gross*100n),sumRoundedGrossLines:fmt(gross,2),net:fmt(net,2),vat:fmt(vat,2),sumRoundedLineVat:fmt(roundedLineVat,2),roundedNetUnitsAndLinesPreserved:true,adjustedLineCount:1,candidateLines:proposed.map(x=>({lineId:x.id,quantity:String(x.q),originalGrossUnit:fmt(x.g),candidateGrossUnit:fmt(x.proposed)}))};
  }
  return hold("EXACT_PAYABLE_NO_SAFE_SINGLE_LINE_ALLOCATION");
 }catch{return hold("EXACT_PAYABLE_INPUT_HOLD");}
}
