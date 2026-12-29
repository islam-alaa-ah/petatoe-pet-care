import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
const svc=read('assets/js/installations-service.js'),mod=read('assets/js/installations-module.js'),sch=read('assets/js/installation-scheduling.js');
const start=svc.indexOf('  async function withContractMarkers('),end=svc.indexOf('  const readRequestEditOptions=',start);
assert.ok(start>=0&&end>start);
const block=svc.slice(start,end);
const id='00000000-0000-4000-8000-000000000001';
const source={id,quotationNumber:'',totalServicesAmount:800,taxAmount:120,discountAmount:230,finalAmount:690,collection:{amountCollected:0,collectionStatus:'غير محصل',paymentMethod:''}};
const marker={request_id:id,contract_number:'CTR-FIXTURE',ordinal:2,session_count:9};
function harness({reply={data:[marker]},screens=['installationSchedule'],lang='ar'}={}){
 const calls=[];const window={PetatoeReadBatch:{captureOwner:()=>1,assertOwner:()=>{}},PetatoeLocalization:{getLanguage:()=>lang}};
 const db=()=>({rpc:async(n,args)=>{calls.push({n,args});if(reply instanceof Error)throw reply;return reply}});
 const appointmentCan=screen=>screens.includes(screen),appointmentNamespace=async()=> 'user:fixture',appointmentPermissionFingerprint=()=> 'fixture';
 const appointmentCachedRead=async cfg=>{calls.push({cfg});return cfg.fetcher()};
 const requestEditDetail=async()=>JSON.parse(JSON.stringify(source));
 const document={documentElement:{lang}};
 const api=new Function('window','db','appointmentCan','appointmentNamespace','appointmentPermissionFingerprint','appointmentCachedRead','requestEditDetail','document','console',block+'\nreturn {readRequestEditDetail,contractLabel,contractCollectionStatusLabel:typeof contractCollectionStatusLabel==="function"?contractCollectionStatusLabel:null};')(window,db,appointmentCan,appointmentNamespace,appointmentPermissionFingerprint,appointmentCachedRead,requestEditDetail,document,{warn(){}});
 return {api,calls};
}
let count=0;const eq=(a,b,label)=>{assert.deepEqual(a,b,label);count++};
const h=harness(),row=await h.api.readRequestEditDetail(id);
eq(row.contractMarker,{number:'CTR-FIXTURE',ordinal:2,count:9},'detail must include verified contract');
eq(h.calls[1].args.p_screen,'installationSchedule','uses allowed appointment screen');
eq(row.collection,source.collection,'must not alter receipt evidence or payment state');
eq(h.api.contractLabel(row),'عقد CTR-FIXTURE · جلسة 2/9');
eq(h.api.contractCollectionStatusLabel(row,'غير محصل'),'جلسة عقد — السداد من العقد');
eq(h.api.contractCollectionStatusLabel({...row,collection:{amountCollected:100}},'جزئي'),'جزئي — سداد العقد منفصل');
eq(h.calls[0].cfg.parts,['request',id,'contract-marker-v2'],'separate from stale cache');
const list=harness({screens:['installationRequests']});await list.api.readRequestEditDetail(id);eq(list.calls[1].args.p_screen,'installationRequests');
const missing=harness({reply:{data:[]}}),plain=await missing.api.readRequestEditDetail(id);
eq(plain.contractMarkerState,'verified');eq(missing.api.contractLabel(plain),'');eq(missing.api.contractCollectionStatusLabel(plain,'غير محصل'),'غير محصل');
for(const reply of [{error:{message:'denied'}},new Error('network'),{data:[{...marker,ordinal:0}]}]){
 const bad=harness({reply}),r=await bad.api.readRequestEditDetail(id);eq(r.contractMarkerState,'unavailable');eq(bad.api.contractLabel(r),'تعذر التحقق من ارتباط العقد');eq(r.collection,source.collection);
}
const en=harness({lang:'en'}),er=await en.api.readRequestEditDetail(id);eq(en.api.contractCollectionStatusLabel(er,'Uncollected'),'Contract session — payment handled on contract');
eq(en.api.contractLabel(er),'Contract CTR-FIXTURE · Session 2/9');
for(const ui of [mod,sch]){eq(ui.includes('contractCollectionStatusLabel?.(row,'),true);eq(ui.includes('المبلغ المحصل لهذا الموعد'),true)}
eq(sch.includes('money(Number(row.totalServicesAmount||0)+Number(row.taxAmount||0))'),true,'gross before discount uses subtotal plus VAT');
console.log('P10 appointment detail checks passed: '+count);
