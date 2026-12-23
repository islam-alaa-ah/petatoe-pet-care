import assert from 'node:assert/strict';
import '../assets/js/daftra-reconciliation-core.js';
const C=globalThis.PetatoeReconciliationCore;
const row=(id,comparison,gross_difference)=>({id,identity:'number_candidate',comparison,gross_difference,gross:100,source:'historical',report_date:'2026-01-01'});
const rows=[row('a','amount_difference',0.01),row('b','amount_difference',-0.01),row('c','amount_difference',0.02),row('d','amount_difference',-1),row('e','date_and_amount_difference',0.01),row('f','exact',0),row('g','amount_difference',null)];
let n=0;const eq=(a,b)=>{assert.deepEqual(a,b);n++};
const s=C.summarize(rows);eq(s.oneHalalah,2);eq(s.largerAmount,2);eq(s.amount,5);eq(s.differences,6);eq(s.exact,1);eq(rows.filter(C.exception).length,6);eq(C.exact(rows[0]),false);eq(C.oneHalalah(rows[4]),false);eq(C.oneHalalah(rows[6]),false);
const f={month:0,source:'',state:'one_halalah',search:'',min:'',max:''};eq(C.filter(rows,f).map(r=>r.id),['a','b']);eq(C.filter(rows,{...f,state:'larger_amount'}).map(r=>r.id),['c','d']);eq(C.filter(rows,{...f,state:'difference'}).length,6);eq(C.filter(rows,{...f,state:'exact'}).length,1);console.log('BI03C_REVIEW_PASS '+n);
