// Research fixture only: do not import in production. Versioned GROSS_2DP concept.
export function grossInclusiveCandidate(lines,discountCents=0n){
 if(!Array.isArray(lines)||!lines.length||lines.length>200||typeof discountCents!=='bigint'||discountCents<0n)throw Error('INVALID_INPUT');
 let gross=0n;
 const items=lines.map(l=>{
  if(typeof l.grossUnitCents!=='bigint'||l.grossUnitCents<0n||l.grossUnitCents>1000000000n||!Number.isSafeInteger(l.quantity)||l.quantity<1||l.quantity>999999)throw Error('INVALID_LINE');
  const lineGross=l.grossUnitCents*BigInt(l.quantity);gross+=lineGross;return lineGross;
 });
 if(discountCents>gross)throw Error('DISCOUNT_EXCEEDS_GROSS');
 const final=gross-discountCents,net=(final*100n+57n)/115n,vat=final-net;
 let cumulative=0n,priorGross=0n,priorNet=0n;
 const allocations=items.map(line=>{
  cumulative+=line;
  const nextGross=gross===0n?0n:(final*cumulative+gross/2n)/gross;
  const nextNet=(nextGross*100n+57n)/115n;
  const g=nextGross-priorGross,n=nextNet-priorNet;
  priorGross=nextGross;priorNet=nextNet;
  return {gross:g,net:n,vat:g-n};
 });
 return {basis:'GROSS_2DP_CANDIDATE',gross,discount:discountCents,final,net,vat,allocations};
}
