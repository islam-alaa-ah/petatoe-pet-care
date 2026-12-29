const assert=require('node:assert/strict'),fs=require('node:fs');
const src=fs.readFileSync('assets/js/installation-completion.js','utf8');
const fragment=src.slice(src.indexOf('  async function p0931Confirm('),src.indexOf('  function p0931Paint(w)'));
async function check(route,allowed,accepted){
 const calls=[];
 const ok=()=>true,noop=()=>{},w={route,ready:true,record:{id:'r',visitId:'v'},mode:{revision:6,generation:3,policy:{kind:'normal'}}};
 const service={confirmActualQuantitiesAndInvoice:async p=>calls.push(p)};
 const env={p0931Same:ok,p09RouteAllowed:()=>allowed,p0931Draft:()=>({batch:{receipts:[]},invoiceDate:'2026-12-29'}),p09ReviewText:a=>a,
  window:{InstallationsServiceSafe:service,DaftraInvoiceWorkspace:{confirm:()=>accepted,runInline:()=>calls.push('sent')},dispatchEvent:noop,
  customerSupabase:{functions:{invoke:async()=>{calls.push('customer');return {data:{status:'HOLD',reason:'CUSTOMER_NATIONAL_ADDRESS_REVIEW',remoteWrites:0,dispatchAllowed:false}}}}}},
  p0931Paint:noop,p0931CheckMode:ok,quantityWorkspaceDirty:false,p0931SavedMatches:ok,$:()=>({}),syncNoInvoiceOption:noop,p0931ExecutionLines:()=>[],p09NoInvoiceAllowed:ok,
  refreshCollectionRecoveryState:noop,quantityDecision:()=>({remaining:0}),CustomEvent:class {}};
 const confirm=new Function(...Object.keys(env),fragment+';return p0931Confirm')(...Object.values(env));
 await confirm(w);await confirm(w);
 if(!allowed||!accepted){assert.equal(calls.length,0);return}
 if(route==='no'){assert.equal(calls.length,1);assert.equal(calls[0].withoutInvoice,true);assert.equal(calls[0].invoiceNumber,'');assert.equal(w.execution.state,'complete')}
 else {assert.deepEqual(calls,['customer']);assert.equal(w.execution.reason,'CUSTOMER_NATIONAL_ADDRESS_REVIEW');assert.equal(w.execution.stage,1)}
}
(async()=>{for(const route of ['invoice','no'])for(const a of [false,true])for(const c of [false,true])await check(route,a,c);console.log('8 route scenarios passed')})().catch(e=>{console.error(e);process.exitCode=1});
