/* P09.33D: exact minor-unit arithmetic for existing NET_2DP storage.
 * The server remains authoritative; this mirrors numeric(14,2) + VAT 15%.
 * Do not enable the separate gross-basis candidate for financial writes.
 */
(function(root){
 'use strict';
 const MAX=99999999999999n;
 const round=(n,d)=>(n+d/2n)/d;
 function units(value,scale=2){
   const s=String(value??'').trim().replace(/^\.(?=\d)/,'0.');
   if(!/^\d{1,12}(?:\.\d{0,12})?$/.test(s))return null;
   const [a,b='']=s.split('.'),base=10n**BigInt(scale);
   const n=BigInt(a)*base+BigInt((b.slice(0,scale)||'0').padEnd(scale,'0'));
   return n+(b.length>scale&&b[scale]>='5'?1n:0n);
 }
 function amount(cents){return Number(cents)/100}
 function decimal(cents){return String(cents/100n)+'.'+String(cents%100n).padStart(2,'0')}
 function minor(value){const n=units(value);return n!==null&&n<=MAX?Number(n):NaN}
 function lineMinor(price,quantity){
   const p=units(price),q=Number(quantity);
   if(p===null||p>MAX||!Number.isSafeInteger(q)||q<0||q>2147483647)return null;
   const n=p*BigInt(q);return n<=MAX?n:null;
 }
 function totals(lines,discountValue=0,discountType='amount'){
   const type=discountType==='percentage'?'percentage':'amount';
   let subtotal=0n,quantity=0,valid=Array.isArray(lines)&&lines.length>0;
   const lineTotals=[];
   for(const l of Array.isArray(lines)?lines:[]){
     const q=Number(l.quantity),line=lineMinor(l.unitPrice,q);
     if(line===null||q<1){valid=false;lineTotals.push(0);continue}
     subtotal+=line;quantity+=q;lineTotals.push(amount(line));
   }
   let requested=units(discountValue);
   if(requested===null||requested>MAX){valid=false;requested=0n}
   if(type==='percentage'&&requested>10000n)requested=10000n;
   const tax=round(subtotal*15n,100n),gross=subtotal+tax;
   if(subtotal>MAX||gross>MAX||!Number.isSafeInteger(quantity))valid=false;
   const wanted=type==='percentage'?round(gross*requested,10000n):requested;
   const discount=wanted>gross?gross:wanted,final=gross-discount;
   return {valid,quantity,lineTotals,subtotal:amount(subtotal),taxRate:15,tax:amount(tax),gross:amount(gross),discountType:type,discountValue:amount(requested),discount:amount(discount),final:amount(final)};
 }
 function netAfterVat(gross){
   const c=units(gross);if(c===null||c>MAX)return NaN;
   return amount(round(c*100n,115n));
 }
 const api=Object.freeze({minor,totals,netAfterVat,lineTotal:(price,q)=>amount(lineMinor(price,q)??0n),decimal});
 if(typeof module==='object'&&module.exports)module.exports=api;
 else Object.defineProperty(root,'PetatoeFinancialMath',{value:api,configurable:false,writable:false});
})(globalThis);
