const assert=require('node:assert/strict'),fs=require('node:fs'),m=require('../assets/js/financial-math.js');
let checks=0;const eq=(a,b)=>{assert.equal(a,b);checks++};
eq(m.totals([{unitPrice:'0.10',quantity:1}]).tax,.02);
eq(m.totals([{unitPrice:'0.30',quantity:1}]).tax,.05);
eq(m.totals([{unitPrice:'0.10',quantity:3}]).gross,.35);
eq(m.minor('1.005'),101);eq(m.minor('0.145'),15);
eq(m.totals([{unitPrice:'100.00',quantity:1}],'12.34','percentage').discount,14.19);
eq(m.totals([{unitPrice:'100.00',quantity:1}],120,'amount').final,0);
eq(m.totals([{unitPrice:'100.00',quantity:1}],120,'percentage').final,0);
eq(m.netAfterVat('10.00'),8.7);
eq(m.totals([{unitPrice:'8.70',quantity:1}]).gross,10.01);
eq(m.totals([{unitPrice:'8.69',quantity:1}]).gross,9.99);
eq(m.totals([{unitPrice:'0.005',quantity:3}]).subtotal,.03);
eq(m.totals([{unitPrice:'10.00',quantity:1.1}]).valid,false);
eq(m.totals([{unitPrice:'-1',quantity:1}]).valid,false);
eq(m.totals([{unitPrice:'1000000000000',quantity:1}]).valid,false);
eq(m.totals([{unitPrice:'999999999999.99',quantity:2}]).valid,false);
for(let unit=0;unit<=40000;unit+=1){for(const qty of [1,2,7]){
 const a=m.totals([{unitPrice:(unit/100).toFixed(2),quantity:qty}],'12.34','percentage');
 const n=BigInt(unit)*BigInt(qty),t=(n*15n+50n)/100n,g=n+t,d=(g*1234n+5000n)/10000n;
 eq(m.minor(a.subtotal),Number(n));eq(m.minor(a.tax),Number(t));eq(m.minor(a.discount),Number(d));eq(m.minor(a.final),Number(g-d));eq(a.valid,true);
}}
(async()=>{
 const {grossInclusiveCandidate:c}=await import('../scripts/p0933d-gross-basis-candidate.mjs');
 for(let i=0;i<=10000;i++){const r=c([{grossUnitCents:BigInt(i),quantity:1}]);eq(r.final,BigInt(i));eq(r.net+r.vat,r.final);eq(r.allocations[0].net+r.allocations[0].vat,r.final)}
 const example=c([{grossUnitCents:1000n,quantity:1},{grossUnitCents:2500n,quantity:3}],249n);
 eq(example.final,8251n);eq(example.allocations.reduce((s,x)=>s+x.gross,0n),example.final);eq(example.allocations.reduce((s,x)=>s+x.net,0n),example.net);eq(example.allocations.reduce((s,x)=>s+x.vat,0n),example.vat);
 for(const p of ['assets/js/installation-completion.js','assets/js/installations-module.js','assets/js/sales-invoices.js']){const s=fs.readFileSync(p,'utf8');new Function(s);eq(s.includes('PetatoeFinancialMath.totals'),true)}
 console.log('P0933D_FINANCIAL_MATH_PASS '+checks);
})().catch(e=>{console.error(e);process.exitCode=1});
