// P09.06G: exact arithmetic for explicitly normalized evidence, not a Daftra payload.
// Amounts in integer halalas; rate in basis points. No inferred unit factors or discount order.
const integer=(x,max=99999999999999n)=>{if(typeof x!=='string'||!/^\d{1,14}$/.test(x)||BigInt(x)>max)throw Error('INTEGER');return BigInt(x);};
const round=(n,d)=>(n+d/2n)/d;
function discount(base,d){if(!d||!['fixed','percent'].includes(d.type))throw Error('DISCOUNT');const v=integer(d.value,d.type==='percent'?10000n:99999999999999n);const n=d.type==='fixed'?v:round(base*v,10000n);if(n>base)throw Error('DISCOUNT');return n;}
// Explicit policy: line discounts first, header discount allocated by largest remainder, VAT per net line.
export function reviewNormalizedDiscounts(p){try{
 if(p?.policy!=='LINE_THEN_HEADER_NET_VAT15'||!Array.isArray(p.lines)||p.lines.length<1||p.lines.length>100)throw Error('POLICY');
 const seen=new Set();const rows=p.lines.map(l=>{if(typeof l.id!=='string'||!l.id||seen.has(l.id))throw Error('ID');seen.add(l.id);const base=integer(l.baseCents);const ld=discount(base,l.discount);return {id:l.id,base,ld,remaining:base-ld};});
 const total=rows.reduce((a,l)=>a+l.remaining,0n),hd=discount(total,p.headerDiscount);
 const shares=rows.map((l,i)=>({i,id:l.id,value:total?hd*l.remaining/total:0n,remainder:total?hd*l.remaining%total:0n}));let left=hd-shares.reduce((a,l)=>a+l.value,0n);
 for(const l of [...shares].sort((a,b)=>a.remainder===b.remainder?(a.id<b.id?-1:a.id>b.id?1:0):a.remainder>b.remainder?-1:1)){if(!left)break;l.value++;left--;}
 const lines=rows.map((l,i)=>{const net=l.remaining-shares[i].value,vat=round(net*15n,100n);return {id:l.id,net,vat,header:shares[i].value,discount:l.ld+shares[i].value};});
 const net=lines.reduce((a,l)=>a+l.net,0n),vat=lines.reduce((a,l)=>a+l.vat,0n),gross=net+vat;
 const matches=net===integer(p.expectedNetCents)&&vat===integer(p.expectedVatCents)&&gross===integer(p.expectedGrossCents);
 return {status:matches?'MATCHED_CANDIDATE':'HOLD',reason:matches?'NORMALIZED_ARITHMETIC_MATCH':'TOTAL_MISMATCH',netCents:String(net),vatCents:String(vat),grossCents:String(gross),lines:lines.map(l=>({id:l.id,netCents:String(l.net),vatCents:String(l.vat),headerDiscountCents:String(l.header),discountCents:String(l.discount)})),dispatchAllowed:false};
 }catch{return {status:'HOLD',reason:'NORMALIZED_EVIDENCE_INVALID',dispatchAllowed:false};}}
// Exact physical quantity comparison; factors are explicitly base units per displayed unit.
// Caller must eventually bind the approved factors to trusted catalog evidence. No such binding exists yet.
export function reviewNormalizedUnits(a,b){try{const dec=x=>{if(typeof x!=='string'||!/^\d{1,12}(?:\.\d{1,6})?$/.test(x))throw Error('DEC');const [i,f='']=x.split('.');const n=BigInt(i)*1000000n+BigInt(f.padEnd(6,'0'));if(n<=0n)throw Error('DEC');return n;};
 if(!a||!b||typeof a.productId!=='string'||!a.productId||a.productId!==b.productId||typeof a.baseUnitId!=='string'||!a.baseUnitId||a.baseUnitId!==b.baseUnitId||![a,b].every(x=>typeof x.unitId==='string'&&x.unitId&&x.factorBasis==='BASE_PER_UNIT'))throw Error('UNIT');
 const af=dec(a.factor),bf=dec(b.factor);if(a.unitId===b.unitId&&af!==bf)throw Error('FACTOR');const aq=dec(a.quantity)*af,bq=dec(b.quantity)*bf;
 return {status:bq===aq?'EQUAL_CANDIDATE':bq<aq?'PARTIAL_CANDIDATE':'HOLD',reason:bq>aq?'QUANTITY_EXCEEDS_ORIGINAL':'NORMALIZED_QUANTITY_ONLY',unitEvidenceVerified:false,dispatchAllowed:false};
 }catch{return {status:'HOLD',reason:'UNIT_EVIDENCE_INVALID',unitEvidenceVerified:false,dispatchAllowed:false};}}
// Live diagnostic consumes only the existing server-built VAT candidate. No browser-supplied evidence.
export function reviewAdvancedFinancials(s,invoice,collection){
 const v=invoice?.vatRoundingReview,c=v?.candidate;const out={buildTag:'P09_06G_ADVANCED_FINANCIAL_REVIEW',status:'HOLD',reason:v?.reason??'VAT_CANDIDATE_UNAVAILABLE',discountArithmeticMatched:false,localHistoryMatched:collection?.localHistoryMatched===true,compoundDiscountVerified:false,unitEvidenceVerified:false,collectionEventsVerified:false,ledgerAdvanceAllowed:false,financialActivationApproved:false,dispatchAllowed:false,localConfirmationAllowed:false,writeAttempts:0};
 try{if(v?.status!=='MATCHED_CANDIDATE'||!c||s?.quantityState!=='executed_recorded')return out;
 const cents=x=>{if(typeof x!=='string'||!/^\d{1,12}\.\d{2}$/.test(x))throw Error('CENTS');return String(BigInt(x.replace('.','')));};
 const totalDiscount=c.lines.reduce((a,l)=>a+BigInt(cents(l.discountNet)),0n);
 const p={policy:'LINE_THEN_HEADER_NET_VAT15',lines:c.lines.map(l=>({id:l.lineId,baseCents:cents(l.baseNet),discount:{type:'fixed',value:'0'}})),headerDiscount:{type:'fixed',value:String(totalDiscount)},expectedNetCents:cents(c.net),expectedVatCents:cents(c.authoritativeTax),expectedGrossCents:cents(c.gross)};
 const r=reviewNormalizedDiscounts(p);const matched=r.status==='MATCHED_CANDIDATE'&&r.lines.every((l,i)=>l.id===c.lines[i].lineId&&l.headerDiscountCents===cents(c.lines[i].discountNet)&&l.netCents===cents(c.lines[i].net)&&l.vatCents===cents(c.lines[i].tax));
 return {...out,status:matched?'REVIEW_REQUIRED':'HOLD',reason:matched?'LOCAL_DISCOUNT_VAT_MATCH_PROVISIONAL':'LOCAL_ALLOCATION_MISMATCH',discountArithmeticMatched:matched};
 }catch{return {...out,reason:'LOCAL_ARITHMETIC_EVIDENCE_INVALID'};}}
