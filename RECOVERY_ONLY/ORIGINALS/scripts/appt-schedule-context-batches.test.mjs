import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {runInNewContext} from 'node:vm';

const source=await readFile(new URL('../assets/js/installations-service.js',import.meta.url),'utf8');
const baseline=process.argv[2]?await readFile(process.argv[2],'utf8'):null;
const select='id,neighborhood_id,customer_map_url,customer_order_number,quotation_id,notes,total_services_amount,tax_amount,discount_amount,final_amount,customer:customers(location_notes)';
const uuid=(prefix,n)=>`${prefix}0000000-0000-0000-0000-${String(n).padStart(12,'0')}`;
const entries=Array.from({length:628},(_,i)=>{
 const n=i+1;return {id:uuid('1',n),neighborhood_id:uuid('2',n),quotation_id:uuid('3',n),
 customer_map_url:`https://maps.example.invalid/${n}`,customer_order_number:`CO${n}`,notes:`Note ${n}`,
 total_services_amount:100+n,tax_amount:n%2?15:null,discount_amount:n%3?5:null,final_amount:110+n,
 customer:{location_notes:`Location ${n}`}};
});

function harness({text=source,visible=()=>true,fail=null,noLinks=false}={}){
 const rows=entries.map(r=>noLinks?{...r,neighborhood_id:null,quotation_id:null}:r);
 const calls=[],persists=[];let active=0,maxActive=0;
 const counts={};
 const tables={installation_requests:rows,installation_neighborhoods:rows.map((r,i)=>({id:r.neighborhood_id,name:`Area ${i+1}`})),
 quotations:rows.map((r,i)=>({id:r.quotation_id,quotation_number:`Q${i+1}`}))};
 function from(table){
  let columns='*',filter=null;
  const q={select(s){columns=s;return q;},in(field,ids){filter={field,ids:[...ids]};return q;},order(){return q;},
   then(resolve,reject){return (async()=>{
    counts[table]=(counts[table]||0)+1;
    const url=new URL(`https://project.supabase.co/rest/v1/${table}`);url.searchParams.set('select',columns);
    if(filter)url.searchParams.set(filter.field,`in.(${filter.ids.join(',')})`);
    const info={table,columns,filter,urlLength:url.href.length};calls.push(info);
    active++;maxActive=Math.max(maxActive,active);
    try{
     await Promise.resolve();
     if(url.href.length>8192)return {data:null,error:{message:'Bad Request'},status:400};
     if(fail&&table===fail.table&&counts[table]===fail.batch)return {data:null,error:{message:fail.message||'Permission denied',code:fail.code||'42501'},status:403};
     let data=tables[table]||[];
     if(filter)data=data.filter(r=>filter.ids.includes(r[filter.field]));
     if(table==='installation_requests')data=data.filter(visible);
     return {data,error:null,status:200};
    }finally{active--;}
   })().then(resolve,reject);}};
  return q;
 }
 const client={from,rpc:async name=>{
  assert.equal(name,'get_installation_schedule_global');
  return {error:null,data:rows.map((r,i)=>({id:r.id,request_number:`R${i+1}`,customer_name:visible(r)?`Customer ${i+1}`:'',customer_phone:'',customer_masked:!visible(r),
   team_id:null,scheduled_date:'2026-11-29',scheduled_time:'09:00',total_services_amount:r.total_services_amount,can_operate:visible(r),services:[]}))};
 }};
 const window={customerSupabase:client,CustomerPermissions:{requireAction:()=>true},
  KYUMSmartCache:{set:async(...args)=>{persists.push(args);return {updatedAt:123,recordCount:args[1]?.length};}},
  dispatchEvent(){},addEventListener(){}};
 const hooked=text.replace('  window.InstallationsService={','  window.__scheduleBatchTest={scheduleContextSnapshot,scheduleList,fetchAndPersistAppointment};\n  window.InstallationsService={');
 assert.notEqual(hooked,text);
 runInNewContext(hooked,{window,navigator:{onLine:true},console,CustomEvent:class{constructor(type,init){this.type=type;this.detail=init?.detail;}},setTimeout,clearTimeout,URL});
 return {window,calls,persists,client,get maxActive(){return maxActive;}};
}
const normalizeMap=m=>JSON.parse(JSON.stringify([...m.entries()].sort((a,b)=>a[0].localeCompare(b[0]))));
let checks=0;
async function test(name,fn){await fn();checks++;console.log('PASS '+name);}

await test('empty IDs perform no reads',async()=>{const h=harness();assert.equal((await h.window.__scheduleBatchTest.scheduleContextSnapshot([])).size,0);assert.equal(h.calls.length,0);});
await test('duplicate and falsey IDs are removed',async()=>{const h=harness();const result=await h.window.__scheduleBatchTest.scheduleContextSnapshot([entries[0].id,entries[0].id,null,'',undefined]);assert.equal(result.size,1);assert.equal(h.calls[0].filter.ids.length,1);});
await test('all 628 contexts and related lookups return through bounded URLs',async()=>{
 const h=harness();const result=await h.window.__scheduleBatchTest.scheduleContextSnapshot(entries.map(r=>r.id));
 assert.equal(result.size,628);assert.equal(h.calls.length,27);assert(h.calls.every(c=>c.filter.ids.length<=75&&c.urlLength<4096));assert(h.maxActive<=2);
 for(const r of entries){const actual=result.get(r.id);assert.equal(actual.neighborhoodName,`Area ${entries.indexOf(r)+1}`);assert.equal(actual.quotationNumber,`Q${entries.indexOf(r)+1}`);assert.equal(actual.finalAmount,r.final_amount);assert.equal(actual.taxAmount,Number(r.tax_amount||0));assert.equal(actual.customerLocationNotes,r.customer.location_notes);}
});
await test('one unbounded GET reproduces the URI-limit failure model',async()=>{const h=harness();const r=await h.client.from('installation_requests').select(select).in('id',entries.map(r=>r.id));assert.equal(r.status,400);assert(h.calls[0].urlLength>24000);console.log('MODEL unbounded URL characters',h.calls[0].urlLength);});
await test('scope-filtered rows stay absent from context mapping',async()=>{const visible=r=>Number(r.id.slice(-12))%3===0;const h=harness({visible});const result=await h.window.__scheduleBatchTest.scheduleContextSnapshot(entries.map(r=>r.id));assert.equal(result.size,209);for(const [id]of result)assert(visible({id}));});
await test('missing optional links keep existing default values and skip reads',async()=>{const h=harness({noLinks:true});const result=await h.window.__scheduleBatchTest.scheduleContextSnapshot([entries[0].id]);assert.equal(result.get(entries[0].id).quotationNumber,'');assert.equal(result.get(entries[0].id).neighborhoodName,'');assert.equal(h.calls.length,1);});
await test('middle request failure stops without persisting partial workspace',async()=>{
 const h=harness({fail:{table:'installation_requests',batch:2}});
 await assert.rejects(h.window.__scheduleBatchTest.fetchAndPersistAppointment('schedule',{key:'test-schedule',namespace:'user:test'},()=>h.window.__scheduleBatchTest.scheduleList()),/تعذر تحميل أحدث بيانات طلبات الجدولة/);
 assert.equal(h.persists.length,0);assert.equal(h.calls.filter(c=>c.table==='installation_requests').length,2);
});
for(const [table,message]of [['installation_neighborhoods','تعذر تحميل الأحياء الحالية'],['quotations','تعذر تحميل عروض السعر الحالية']])await test(table+' errors retain the correct failure',async()=>{
 const h=harness({fail:{table,batch:2}});await assert.rejects(h.window.__scheduleBatchTest.scheduleContextSnapshot(entries.map(r=>r.id)),new RegExp(message));
});
await test('full schedule pipeline keeps all rows, financial fields and notes',async()=>{
 const h=harness();const result=await h.window.__scheduleBatchTest.fetchAndPersistAppointment('schedule',{key:'test-schedule',namespace:'user:test'},()=>h.window.__scheduleBatchTest.scheduleList());
 assert.equal(result.length,628);assert.equal(h.persists.length,1);assert.equal(h.persists[0][1].length,628);
 assert.equal(result[627].quotationNumber,'Q628');assert.equal(result[627].neighborhoodName,'Area 628');assert.equal(result[627].requestNotes,'Note 628');assert.equal(result[0].grossServicesAmount,116);assert.equal(result[0].finalAmount,111);
});
await test('full schedule retains masked rows while respecting missing private context',async()=>{
 const h=harness({visible:r=>Number(r.id.slice(-12))%3===0});const result=await h.window.__scheduleBatchTest.scheduleList();assert.equal(result.length,628);
 assert.equal(result[0].customerMasked,true);assert.equal(result[0].customerName,'');assert.equal(result[0].customerLocationNotes,'');assert.equal(result[2].customerMasked,false);
});
await test('only schedule context reads changed; business RPCs and other code are untouched',async()=>{
 if(!baseline)return;
 const legacy=harness({text:baseline});await assert.rejects(legacy.window.__scheduleBatchTest.scheduleContextSnapshot(entries.map(r=>r.id)),/Bad Request/);
 const short=entries.slice(0,20).map(r=>r.id);const oldResult=await legacy.window.__scheduleBatchTest.scheduleContextSnapshot(short);const next=await harness().window.__scheduleBatchTest.scheduleContextSnapshot(short);assert.deepEqual(normalizeMap(next),normalizeMap(oldResult));
 const withoutContext=s=>s.replace(/  (?:const SCHEDULE_CONTEXT_BATCH_SIZE=75;[\s\S]*?)?  async function scheduleContextSnapshot[\s\S]*?(?=  async function scheduleList\()/,'');
 // Compare stable prefixes/suffixes directly; no write or attachment method is changed.
 const beforeStart=baseline.indexOf('  async function scheduleContextSnapshot');const afterStart=source.indexOf('  const SCHEDULE_CONTEXT_BATCH_SIZE');
 assert.equal(source.slice(0,afterStart),baseline.slice(0,beforeStart));
 assert.equal(source.slice(source.indexOf('  async function scheduleList()')),baseline.slice(baseline.indexOf('  async function scheduleList()')));
 const rpcCalls=s=>[...s.matchAll(/\.rpc\([^;]+/g)].map(m=>m[0]);assert.deepEqual(rpcCalls(source),rpcCalls(baseline));
});
console.log(JSON.stringify({status:'PASS',checks,batchSize:75,rowsCovered:628,productionEndpointVerified:false}));
