// Internal diagnostic only. No invoice, payment or accounting adjustment is authorized.
const S=1000000n;
function dec(x){if(typeof x!=='string'||!/^\d{1,12}(?:\.\d{1,6})?$/.test(x))return null;const [a,b='']=x.split('.');return BigInt(a)*S+BigInt(b.padEnd(6,'0'));}
function cents(x){const d=dec(x);return d===null||d%10000n!==0n?null:d/10000n;}
const round=(n,d)=>(n+d/2n)/d;
const fmt=n=>n<0n?'-'+fmt(-n):`${n/100n}.${String(n%100n).padStart(2,'0')}`;
// Largest remainder, deterministic by validated line ID, never exceeding line base.
function allocate(total,rows,base){if(base===0n)return rows.map(()=>0n);const parts=rows.map((r,i)=>({i,id:r.id,n:total*r.base/base,rem:total*r.base%base}));let left=total-parts.reduce((a,p)=>a+p.n,0n);for(const p of [...parts].sort((a,b)=>a.rem===b.rem?(a.id<b.id?-1:a.id>b.id?1:0):a.rem>b.rem?-1:1)){if(left===0n)break;p.n++;left--;}return parts.map(p=>p.n);}
export function reviewVatRounding(s,e){
 const result={code:'P09_VAT_ROUNDING_REVIEW',status:'HOLD',candidate:null,reason:null,adjustmentApplied:false,dispatchAllowed:false};
 const hold=reason=>({...result,reason});
 if(s.quantityState!=='executed_recorded')return hold('QUANTITIES_NOT_FINAL');
 if(!e.complete||!e.taxMatched||Number(s.taxRate)!==15||!e.sourceMatched||!e.storeMatched||e.itemMatches!==s.lines?.length)return hold('RESOURCE_MAPPING_UNVERIFIED');
 if(s.existingInvoice||s.priorRequestInvoice!==false)return hold('LOCAL_INVOICE_EXISTS_OR_UNVERIFIED');
 const net=cents(s.net),gross=cents(s.gross),discount=cents(s.requestDiscount);
 if(net===null||gross===null||gross<net||discount===null)return hold('AUTHORITATIVE_AMOUNTS_INVALID');
 if(!Array.isArray(s.lines)||!Array.isArray(s.lineDetails)||!s.lines.length||s.lines.length!==s.lineDetails.length)return hold('LINES_UNVERIFIED');
 const rows=[],seen=new Set();
 for(let i=0;i<s.lines.length;i++){const l=s.lines[i],d=s.lineDetails[i],q=dec(d?.quantity),p=dec(d?.unitNet),cap=dec(d?.requestedQuantity);if(!l?.active||!l.candidateId||d?.candidateId!==l.candidateId||typeof d.lineId!=='string'||!d.lineId||seen.has(d.lineId)||q===null||q<=0n||q!==dec(l.quantity)||cap===null||q>cap||p===null)return hold('LINES_UNVERIFIED');seen.add(d.lineId);rows.push({id:d.lineId,base:round(q*p,S*S/100n),full:q===cap});}
 const base=rows.reduce((a,r)=>a+r.base,0n);
 if(discount>0n&&(s.singleVisit!==true||rows.some(r=>!r.full)))return hold('DISCOUNT_SCOPE_UNVERIFIED');
 if(discount>base||base-discount!==net)return hold('NET_DISCOUNT_RECONCILIATION_REQUIRED');
 const shares=allocate(discount,rows,base);
 const lines=rows.map((r,i)=>{const n=r.base-shares[i],t=round(n*15n,100n);return {lineId:r.id,baseNet:fmt(r.base),discountNet:fmt(shares[i]),net:fmt(n),tax:fmt(t),gross:fmt(n+t)};});
 const tax=lines.reduce((a,l)=>a+cents(l.tax),0n),calcGross=net+tax,delta=gross-calcGross;
 const collection=cents(s.collection?.amount);
 const candidate={authority:'crm_group_financials',allocation:'proportional_net_largest_remainder_candidate',net:fmt(net),gross:fmt(gross),authoritativeTax:fmt(gross-net),calculatedTax:fmt(tax),calculatedGross:fmt(calcGross),grossDifference:fmt(delta),collectionDifference:collection===null?null:fmt(collection-gross),lines};
 return {...result,status:delta===0n?'MATCHED_CANDIDATE':'ROUNDING_REVIEW_REQUIRED',reason:delta===0n?null:'LINE_TAX_TOTAL_DIFFERS',candidate};
}
