import assert from 'node:assert/strict';
import {collectLinkedSnapshot,planLinkedChanges} from '../supabase/functions/daftra-read-sync/linked-delta.mjs';
export async function runLinkedDeltaTests(collectLinkedSnapshot,planLinkedChanges,assert){
 let n=0;const eq=(a,b)=>{assert.deepEqual(a,b);n++};
 const make=(id,type,parent,modified='2026-12-29 01:00:00',gross='12.34')=>({id:String(id),type:String(type),branch_id:'1',client_id:'7',draft:'0',source_id:null,source_type:null,subscription_id:String(parent),modified,summary_total:gross});
 const pages=(refunds,credits)=>async(kind,page)=>{const rows=kind==='refunds'?refunds:credits,member=kind==='refunds'?'RefundReceipt':'CreditNote';return {code:200,result:'successful',data:rows.slice((page-1)*10,page*10).map(r=>({[member]:r})),pagination:{page,page_count:Math.max(1,Math.ceil(rows.length/10)),total_results:rows.length}}};
 const original=await collectLinkedSnapshot(pages([make(100,6,30)],[make(101,5,31)]));
 const current=await collectLinkedSnapshot(pages([make(100,6,30),make(103,6,32)],[make(101,5,31,'2026-12-29 02:00:00','10.00')]));
 const diff=planLinkedChanges(original,current);eq(diff.added.map(x=>x.id),['103']);eq(diff.changed.map(x=>x.id),['101']);eq(diff.missing,[]);eq(diff.refreshInvoiceIds,['31','32']);
 eq(planLinkedChanges(current,current).refreshInvoiceIds,[]);
 const missing=await collectLinkedSnapshot(pages([],[make(101,5,31)]));const removed=planLinkedChanges(original,missing);eq(removed.missing.map(x=>x.id),['100']);eq(removed.refreshInvoiceIds,['30']);eq(removed.deletionConfirmed,false);
 const many=Array.from({length:12},(_,i)=>make(200+i,6,60+i));eq((await collectLinkedSnapshot(pages(many,[]))).rows.length,12);
 await assert.rejects(()=>collectLinkedSnapshot(pages([make(100,6,30),make(100,6,30)],[])),/DUPLICATE/);n++;
 await assert.rejects(()=>collectLinkedSnapshot(pages([{...make(100,6,30),branch_id:'2'}],[])),/ROW/);n++;
 await assert.rejects(()=>collectLinkedSnapshot(pages([{...make(100,6,30),summary_total:1.234}],[])),/ROW/);n++;
 await assert.rejects(()=>collectLinkedSnapshot(pages([{...make(100,6,30),modified:'2026-02-30 01:00:00'}],[])),/ROW/);n++;
 await assert.rejects(()=>collectLinkedSnapshot(async(kind,page)=>{const r=await pages(many,[])(kind,page);if(kind==='refunds'&&page===2)r.pagination.total_results++;return r}),/PAGINATION/);n++;
 let scan=0;await assert.rejects(()=>collectLinkedSnapshot(async(kind,page)=>{if(kind==='refunds'&&page===1)scan++;return pages(scan===1?[make(100,6,30)]:[make(103,6,32)],[])(kind,page)}),/CHANGED/);n++;
 assert.throws(()=>planLinkedChanges(original,{complete:false,rows:[]}),/SNAPSHOT/);n++;
 assert.throws(()=>planLinkedChanges(original,{...current,rows:[...current.rows,current.rows[0]]}),/DUPLICATE/);n++;
 eq(planLinkedChanges(null,current).refreshInvoiceIds,['30','31','32']);
 return n;
}
console.log('LINKED_DELTA_PASS',await runLinkedDeltaTests(collectLinkedSnapshot,planLinkedChanges,assert));
