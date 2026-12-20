import assert from 'node:assert/strict';
// Minimal DOM fixture executes the real workspace module and actual event handlers.
// No browser layout, real Supabase session or financial HTTP request is involved.
class Element {
 constructor(tag){this.tagName=tag;this.children=[];this.listeners={};this.textContent='';this.disabled=false;this.value='';}
 append(...items){this.children.push(...items);}
 replaceChildren(...items){this.children=items;}
 addEventListener(k,fn){this.listeners[k]=fn;}
 querySelectorAll(query){const tags=query.split(',');return this.children.flatMap(x=>[...(tags.includes(x.tagName)?[x]:[]),...x.querySelectorAll(query)]);}
 emit(k){if(!this.disabled)this.listeners[k]?.({target:this});}
}
const root=new Element('div'),title=new Element('h1'),events={};
let lang='en',uid='admin',ready=false,state='not_dispatched',confirm=true,allowed=true,mode='normal',contractId='contract-a',calls=[],checks=0;
let deferred=null,blockDetail=false;
const contract={id:'contract-a',number:'CTR-FIXTURE',name:'Fixture',customer_name:'Test',start:'2026-12-21',end:'2026-12-31',value:'115',status:'نشط'};
const receipt={id:'receipt-a',reference:'RECEIPT-FIXTURE',received_date:'2026-12-21',amount:'115',method:'bank'};
const detail=()=>({contract:{...contract,id:contractId},sessions:[],due_plan:[],invoices:[],changes:[]});
const finance=()=>({contract_id:contractId,receipts:[receipt],reviews:[],capture_ready:true,declared_received:115,remaining_against_declarations:0});
const dispatch=()=>({contract_id:contractId,ready,receipts:[{id:receipt.id,state,remote_id:state==='verified'?77:null}]});
globalThis.document={documentElement:{get lang(){return lang}},createElement:t=>new Element(t),getElementById:()=>title,querySelector:()=>root,querySelectorAll:()=>[]};
globalThis.MutationObserver=class{observe(){}};
Object.defineProperty(globalThis,'navigator',{configurable:true,value:{onLine:true}});
globalThis.window={CustomerAuth:{getState:()=>({user:uid?{id:uid}:null})},PermissionEngine:{canView:()=>allowed},CustomerPermissions:{currentRole:()=> 'super_admin'},KYUMNavigation:{current:()=>'',open:()=>{}},addEventListener:(k,fn)=>events[k]=fn,confirm:()=>{checks++;return confirm},customerSupabase:{
 rpc:async(name,args)=>{
  const d={
   p10_contract_workspace:{drafts:[],contracts:[{id:contractId,contract_number:'CTR-FIXTURE',contract_type:'A'}],booking_ready:false,financial_ready:ready},
   p10_contract_catalog:{services:[],teams:[]},p10_contract_admin_read:{templates:[],sessions:[],counts:{}},
   p10_contract_detail:detail(),p10_contract_financial_read:finance(),p10_contract_operational_read:{contract_id:contractId},
   p10_receipt_dispatch_read:dispatch(),p10_contract_value_amend_read:{contract_id:contractId}
  }[name];
  if(blockDetail&&name==='p10_contract_detail')return {error:{message:'read failed'}};
  assert.ok(d,name);return {data:d};
 },
 functions:{invoke:async(name,{body})=>{
  assert.equal(name,'daftra-execution');assert.deepEqual(Object.keys(body).sort(),['action','receiptId']);assert.equal(body.receiptId,receipt.id);calls.push(body.action);
  if(deferred&&body.action==='contract_receipt_status')await deferred;
  const reply=(s,more={})=>({data:{state:s,reason:'FIXTURE',retryAllowed:false,dispatchAllowed:false,financialPostingVerified:false,writeAttempts:0,...more}});
  if(body.action==='contract_receipt_status')return reply(state,{ready});
  if(body.action==='contract_receipt_preflight')return reply('held',{diagnostic:true,ready:false,remoteChecksPassed:true});
  if(body.action==='contract_receipt_send'){assert.equal(state,'not_dispatched');state=mode==='timeout'?'sent_unknown':'verified';if(mode==='timeout')throw Error('timeout');return reply(state,{writeAttempts:1});}
  if(body.action==='contract_receipt_recover'){assert.equal(state,'sent_unknown');state='verified';return reply(state);}
  assert.fail(body.action);
 }}
}};
await import('../assets/js/contracts-workspace.mjs');
const tick=async()=>{for(let i=0;i<5;i++)await new Promise(r=>setImmediate(r))};
const find=t=>root.querySelectorAll('button').find(b=>b.textContent===t);
const click=async t=>{const b=find(t);assert.ok(b,t);b.emit('click');await tick()};
async function open(){events['kyum-view-changed']({detail:{view:'contractsReceipts'}});await tick();const picker=root.querySelectorAll('select')[0];assert.ok(picker);picker.value=contractId;picker.emit('change');await tick();}
await open();assert.equal(find('Send receipt to Daftra').disabled,true);await click('Send receipt to Daftra');assert.deepEqual(calls,[]);
await click('Check Daftra readiness (read-only)');assert.deepEqual(calls,['contract_receipt_status','contract_receipt_preflight']);assert.equal(find('Send receipt to Daftra').disabled,true);
ready=true;await open();calls=[];confirm=false;await click('Send receipt to Daftra');assert.deepEqual(calls,['contract_receipt_status']);assert.equal(checks,1);
confirm=true;mode='timeout';calls=[];await click('Send receipt to Daftra');assert.deepEqual(calls,['contract_receipt_status','contract_receipt_send']);assert.equal(find('Send receipt to Daftra'),undefined);assert.ok(find('Reconcile without resending'));
calls=[];await click('Reconcile without resending');assert.deepEqual(calls,['contract_receipt_status','contract_receipt_recover']);assert.equal(find('Reconcile without resending'),undefined);assert.equal(find('Send receipt to Daftra'),undefined);
state='not_dispatched';mode='normal';lang='ar';await open();assert.ok(find('إرسال سند القبض إلى دفترة'));calls=[];let release;deferred=new Promise(r=>release=r);find('إرسال سند القبض إلى دفترة').emit('click');await tick();assert.deepEqual(calls,['contract_receipt_status']);assert.equal(find('إرسال سند القبض إلى دفترة').disabled,true);uid=null;events['kyum-permissions-refreshed']();release();deferred=null;await tick();assert.deepEqual(calls,['contract_receipt_status']);
uid='admin';lang='en';await open();calls=[];blockDetail=true;await click('Check status');assert.deepEqual(calls,['contract_receipt_status']);assert.equal(find('Send receipt to Daftra'),undefined);blockDetail=false;
console.log('P10_RECEIPT_WORKSPACE_DOM_FIXTURE_PASS');
