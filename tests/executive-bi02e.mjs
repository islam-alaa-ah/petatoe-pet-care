import assert from 'node:assert/strict';
import '../assets/js/daftra-executive-core.js';
const C=globalThis.PetatoeExecutiveCore;
let n=0;const eq=(a,b)=>{assert.deepEqual(a,b);n++};
const bounds={left:20,right:380,top:50,bottom:650};
for(const a of [{left:20,right:40,top:50,bottom:70},{left:360,right:380,top:630,bottom:650},{left:160,right:200,top:300,bottom:340}]){
 for(const [w,h] of [[340,160],[600,900],[120,35]]){
  const p=C.tooltipPlacement(a,bounds,w,h);
  eq(p.left>=28&&p.top>=58&&p.left+p.width<=372&&p.top+p.height<=642,true);
 }
}
const v={id:'v',installation_request_id:'r',status:'مؤكدة',scheduled_date:'2026-12-23'};
const s={id:'s',installation_request_id:'r',installation_execution_visit_id:'v',status:'صادرة',source_type:'installation',is_without_invoice:true,invoice_amount:100,final_amount:115};
let c=C.collectionCohort([v],[s],[{installation_request_id:'r',amount_collected:115.01}],2026);
eq([c.covered,c.overpaid,c.excess,c.due],[1,1,1,0]);eq(c.value-c.paid,c.due-c.excess);
c=C.collectionCohort([v],[s],[],2026);eq([c.excluded,c.reasons.missingCollection],[1,1]);
c=C.collectionCohort([v,{...v,id:'other'}],[s],[],2026);eq([c.excluded,c.reasons.multipleVisits],[2,2]);
const p={version:1,from:'2026-01-01',through:'2026-12-23',cacheFrom:'2025-09-30',cacheThrough:'2026-12-23',readSyncAt:'2026-12-23T09:37:12Z',days:[{report_date:'2026-12-23',matched:1107,excluded:359,without_invoice:149,linked_net:45292764,without_gross:6127274,excluded_gross:17637979}]};
const profit=C.profitEstimate(p,{expenses:51293395,from:p.from,through:p.through},2026);
eq(profit.amount,126643);eq(profit.partial,true);eq(profit.excluded,359);eq(profit.withoutGross,6127274);
eq(C.profitEstimate(p,{expenses:51293395,from:p.from,through:'2026-12-31'},2026),null);
console.log('BI02E_PASS '+n);
