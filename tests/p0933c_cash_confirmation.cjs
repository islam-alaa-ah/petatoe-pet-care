const fs=require('node:fs'),assert=require('node:assert/strict');const ui=fs.readFileSync('assets/js/installation-completion.js','utf8'),service=fs.readFileSync('assets/js/installations-service.js','utf8');const cut=ui.slice(ui.indexOf('  function p0931GrossUnits('),ui.indexOf('  function p0933ApplyPricePlan('));const {p0933PricePlan:p,p0933NetChoices:c}=new Function(cut+';return {p0933PricePlan,p0933NetChoices}')();const lines=['315.997','25.001','15.1','59.9955','10'].map((gross,i)=>({gross,quantity:i===2?2:1}));const plan=p(lines,'no');assert.ok(plan);assert.equal((plan.reduce((s,x,i)=>s+x.cents*BigInt(lines[i].quantity),0n)*115n+50n)/100n,44119n);assert.ok(plan.every(x=>Math.abs(x.lineDifference)<=1));assert.equal(p(lines,'invoice'),null);assert.equal(p([{gross:'10',quantity:1}],'no'),null);assert.equal(p([{gross:'115',quantity:1}],'invoice')[0].net,'100.00');assert.equal(c('bad',1,'no').length,0);assert.equal(c('10',0,'no').length,0);assert.ok(ui.includes('requestEditDetail(w.record.id,{financialReadback:true})'));assert.ok(ui.includes('P0933_SERVICE_SAVE_READBACK_HOLD'));assert.ok(service.includes('verify();const detail=await requestEditDetail(requestId);verify();'));console.log('P0933C_CASH_CONFIRMATION_PASS 11');
;(async()=>{
 const start=service.indexOf('  async function readRequestEditDetail('),end=service.indexOf('  const readRequestEditOptions=',start);
 assert.ok(start>=0&&end>start);
 let actor='a',offline=false,permitted=true,hash='1',networkCalls=0,cacheCalls=0,networkFailure=false,mutate=null;
 const window={CustomerAuth:{getState:()=>({user:{id:actor},offline})},PetatoeReadBatch:{captureOwner:()=>actor,assertOwner:(owner,ns)=>{if(owner!==actor||ns!=='user:'+actor)throw Error('READ_SESSION_CHANGED')}}},navigator={onLine:true};
 const f=new Function('window','navigator','appointmentCachedRead','requestEditDetail','ensureAppointmentOnline','requireAnyAppointmentAction','appointmentPermissionFingerprint',service.slice(start,end)+';return readRequestEditDetail;')(window,navigator,async()=>{cacheCalls++;return{id:'r',collection:{amountCollected:202}}},async id=>{networkCalls++;if(networkFailure)throw Error('network');if(mutate)mutate();return{id,collection:{amountCollected:451}}},()=>{if(!navigator.onLine)throw Error('offline')},()=>{if(!permitted)throw Error('denied')},()=>hash);
 assert.equal((await f('r')).collection.amountCollected,202);
 assert.equal((await f('r',{financialReadback:true})).collection.amountCollected,451);
 assert.equal(cacheCalls,1);assert.equal(networkCalls,1);
 networkFailure=true;await assert.rejects(()=>f('r',{financialReadback:true}),/network/);networkFailure=false;assert.equal(cacheCalls,1);
 navigator.onLine=false;await assert.rejects(()=>f('r',{financialReadback:true}),/offline/);navigator.onLine=true;
 mutate=()=>{actor='b'};await assert.rejects(()=>f('r',{financialReadback:true}),/SESSION/);actor='a';mutate=()=>{hash='2'};await assert.rejects(()=>f('r',{financialReadback:true}),/SESSION/);mutate=null;
 permitted=false;await assert.rejects(()=>f('r',{financialReadback:true}),/denied/);permitted=true;
 console.log('P0933C_FRESH_READBACK_PASS 10');
})().catch(e=>{console.error(e);process.exitCode=1});
