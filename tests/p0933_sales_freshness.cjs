const assert=require('node:assert/strict');
const fs=require('node:fs');

async function runFixtures(assert,service,registry,reports,ui){
 let checks=0;const eq=(a,b)=>{assert.equal(a,b);checks++};
 const pending=()=>{let resolve;const promise=new Promise(a=>resolve=a);return {promise,resolve};};
 const inject=(src,code)=>{const end=src.lastIndexOf('})();');if(end<0)throw Error('IIFE missing');return src.slice(0,end)+code+'\n'+src.slice(end);};
 const fakeEvent=function(type,init={}){this.type=type;this.detail=init.detail};
 let owner='user-a',allowed=true,view='salesInvoices',events=[],cache=new Map(),writes=0,removes=0,blockedWrite=null,failRemove=false;
 const nav={onLine:true},key=(ns,k)=>ns+'::'+k;
 const win={
  CustomerAuth:{getState:()=>({user:owner?{id:owner}:null,profile:owner?{id:owner,role:'manager'}:null,offline:false})},
  CustomerPermissions:{requireAction:()=>allowed,canAction:()=>allowed},PermissionEngine:{can:()=>allowed},
  KYUMNavigation:{current:()=>view},KYUMOfflineSessionStore:{currentUserId:()=> 'obsolete-user'},
  KYUMDataAccessScope:{resolve:async()=>({mode:'all',representativeIds:[]})},
  PetatoeReadBatch:{captureOwner:()=>owner,assertOwner:(o,ns)=>{if(o!==owner||ns!=='user:'+owner)throw Object.assign(Error('session changed'),{code:'READ_SESSION_CHANGED'})}},
  KYUMSmartCache:{
   get:async(k,o)=>cache.has(key(o.namespace,k))?{hit:true,data:cache.get(key(o.namespace,k)),metadata:{updatedAt:1}}:null,
   set:async(k,d,o)=>{if(blockedWrite)await blockedWrite.promise;cache.set(key(o.namespace,k),d);writes++;return {updatedAt:1,recordCount:d.length};},
   removePrefix:async(prefix,o)=>{if(failRemove)throw Error('mock cache failure');for(const k of cache.keys())if(k.startsWith(key(o.namespace,prefix)))cache.delete(k);removes++;}
  },
  dispatchEvent:e=>{events.push(e)},addEventListener:()=>{}
 };
 const doc={visibilityState:'visible',getElementById:()=>null,addEventListener:()=>{}};
 const silent={warn:()=>{},error:()=>{},log:()=>{}};
 new Function('window','navigator','document','CustomEvent','console',inject(service,'window.fixture={makeContext,fetchAndPersist,loadWorkspace,activeContexts,readCached,epoch:()=>cacheEpoch};'))(win,nav,doc,fakeEvent,silent);
 const api=win.SalesInvoicesService,svc=win.fixture;
 const make=async()=>svc.makeContext('list','view',['registry']);
 const before=await make();svc.activeContexts.set('list',{context:before});
 const source=pending();let started=false;
 const stale=svc.fetchAndPersist('list',before,async()=>{started=true;return source.promise},{emit:true});
 const staleOutcome=stale.then(()=>null,e=>e.code);
 eq(started,true);
 const barrier=api.invalidateCache();
 eq(api.acceptsUpdate({kind:'list',contextKey:before.key,namespace:before.namespace,epoch:before.epoch}),false);
 source.resolve([{id:'old'}]);eq(await staleOutcome,'READ_SESSION_CHANGED');
 await barrier;eq(writes,0);eq(events.length,0);eq(removes,1);
 const fresh=await make();svc.activeContexts.set('list',{context:fresh});
 const freshRows=await svc.fetchAndPersist('list',fresh,async()=>[{id:'new'}],{emit:true});
 eq(freshRows[0].id,'new');eq(events.length,1);eq(api.acceptsUpdate(events[0].detail),true);
 eq(api.acceptsUpdate({...events[0].detail,namespace:'user:other'}),false);
 eq(api.acceptsUpdate({...events[0].detail,epoch:before.epoch}),false);
 eq((await svc.readCached(fresh)).data[0].id,'new');
 blockedWrite=pending();const writeStarted=pending();
 const oldSet=win.KYUMSmartCache.set;
 win.KYUMSmartCache.set=async(...args)=>{writeStarted.resolve();return oldSet(...args)};
 const racing=svc.fetchAndPersist('list',fresh,async()=>[{id:'during'}],{emit:true});
 const racingOutcome=racing.then(()=>null,e=>e.code);
 await writeStarted.promise;
 const first=api.invalidateCache(),second=api.invalidateCache();let ready=false;
 const newContext=make().then(x=>{ready=true;return x;});
 await Promise.resolve();eq(ready,false);
 blockedWrite.resolve();eq(await racingOutcome,'READ_SESSION_CHANGED');await first;await second;
 blockedWrite=null;win.KYUMSmartCache.set=oldSet;
 const after=await newContext;eq(after.epoch,svc.epoch());eq(await svc.readCached(after),null);
 cache.set(key(after.namespace,after.key),[{id:'obsolete'}]);failRemove=true;
 await api.invalidateCache();const failed=await make();eq(await svc.readCached(failed),null);
 failRemove=false;await api.invalidateCache();
 const prior=await make();svc.activeContexts.set('list',{context:prior});const other=pending();
 const changing=svc.fetchAndPersist('list',prior,()=>other.promise,{emit:true});
 const changingOutcome=changing.then(()=>null,e=>e.code);
 owner='user-b';other.resolve([{id:'private-a'}]);eq(await changingOutcome,'READ_SESSION_CHANGED');
 eq(api.acceptsUpdate({kind:'list',contextKey:prior.key,namespace:'user:b',epoch:prior.epoch}),false);
 let registryReads=[],rendered=0,resetCount=0,notices=[];
 const registryStart=registry.indexOf('  function resetList()'),registryEnd=registry.indexOf('\n  function manualCustomerMatches',registryStart);
 assert(registryStart>=0&&registryEnd>registryStart);
 const body=registry.slice(registryStart,registryEnd);
 const registryTest=new Function('window','navigator','readOwner','canRead','listVisible','status','t','uiMessage','cacheStatusMessage','render','refreshReturnActions',
 'let rows=[],listOwner=null,listReadSeq=0,listDirty=false,returnSeq=0,returnWorkspace=null,returnOwner=null,returnRun=null;\n'+body+'\nreturn {load,financialChanged,rows:()=>rows,owner:()=>listOwner};')(
 {SalesInvoicesService:{list:async options=>{const q=pending();registryReads.push({q,options});return q.promise},getReadStatus:()=>({source:'network'}),invalidateCache:async()=>{resetCount++}}},nav,()=>owner,()=>allowed&&Boolean(owner),()=>view==='salesInvoices',s=>notices.push(s),(k,v)=>v,e=>String(e),()=>'',()=>{rendered++},()=>{rendered++});
 view='salesInvoices';owner='user-a';const loadA=registryTest.load();eq(registryReads[0].options.force,true);
 owner='user-b';const loadB=registryTest.load();registryReads[1].q.resolve([{id:'B'}]);await loadB;
 registryReads[0].q.resolve([{id:'A'}]);await loadA;eq(registryTest.rows()[0].id,'B');eq(registryTest.owner(),'user-b');
 await registryTest.financialChanged({detail:{actorId:'user-a'}});eq(resetCount,0);eq(registryTest.rows()[0].id,'B');
 await registryTest.financialChanged({detail:{actorId:'user-b'}});eq(resetCount,1);eq(registryTest.rows().length,0);
 eq(registryReads[2].options.force,true);registryReads[2].q.resolve([{id:'B-fresh'}]);for(let i=0;i<6;i++)await Promise.resolve();eq(registryTest.rows()[0].id,'B-fresh');
 allowed=false;await registryTest.load();eq(registryTest.rows().length,0);allowed=true;
 owner='user-a';view='salesReports';events=[];
 new Function('window','navigator','document','CustomEvent','console',inject(reports,'window.reportFixture={userId,cacheKey,cacheNamespace,writeCache,readCache,invalidateReport,reportCurrent,epoch:()=>reportEpoch};'))(win,nav,doc,fakeEvent,silent);
 const rep=win.reportFixture;eq(rep.userId(),'user-a');eq(rep.cacheNamespace('user-a'),'user:user-a');
 const re=rep.epoch();await rep.writeCache([{row_id:'A'}],'user-a',re);eq((await rep.readCache('user-a'))[0].row_id,'A');
 owner='user-b';eq(rep.reportCurrent('user-a',re),false);await rep.writeCache([{row_id:'not B'}],'user-a',re);eq(await rep.readCache('user-b'),null);
 await rep.writeCache([{row_id:'B'}],'user-b',re);eq((await rep.readCache('user-b'))[0].row_id,'B');
 const oldReportEpoch=rep.epoch();blockedWrite=pending();const rw=rep.writeCache([{row_id:'stale'}],'user-b',oldReportEpoch);
 const ri=rep.invalidateReport('user-b');eq(rep.reportCurrent('user-b',oldReportEpoch),false);
 blockedWrite.resolve();await rw;await ri;blockedWrite=null;
 eq(await rep.readCache('user-b'),null);eq((await rep.readCache('user-a'))[0].row_id,'A');
 failRemove=true;await rep.invalidateReport('user-a');eq(await rep.readCache('user-a'),null);failRemove=false;
 allowed=false;eq(rep.reportCurrent('user-b',rep.epoch()),false);allowed=true;
 const pubStart=ui.indexOf(' const publishFinancialChange='),pubEnd=ui.indexOf('\n const words=',pubStart);
 assert(pubStart>=0&&pubEnd>pubStart);
 const pub=new Function('window','actor','CustomEvent',ui.slice(pubStart,pubEnd)+'\nreturn publishFinancialChange;')(win,()=>owner,fakeEvent);
 events=[];pub('user-a','issue');pub('user-b','unknown');eq(events.length,0);
 pub('user-b','issue');pub('user-b','refund');pub('user-b','later_collection');eq(events.length,3);
 eq(events[0].type,'petatoe-sales-financial-changed');eq(events[1].type,'petatoe-refund-released');eq(events[2].detail.actorId,'user-b');
 eq(ui.includes("if(done){publishFinancialChange(op.actor,'issue')"),true);
 eq(ui.includes("if(row)publishFinancialChange(who,'issue')"),true);
 eq(ui.split("publishFinancialChange(owner,'refund')").length-1,2);
 eq(ui.includes("data.reason==='LATER_RECEIPT_LINKED'&&data.pending===false"),true);
 eq(ui.includes("publishFinancialChange(owner,'later_collection')"),true);
 eq(reports.includes('if (!reportCurrent(owner,epoch)) throw new Error("READ_SESSION_CHANGED")'),true);
 eq(registry.includes('window.SalesInvoicesService.acceptsUpdate(d)'),true);
 for(const c of [service,registry,reports,ui]){new Function(c);checks++;}
 return checks;
}

const paths=['assets/js/sales-invoices-service.js','assets/js/sales-invoices.js','assets/js/sales-reports.js','assets/js/daftra-invoice-workspace.js'];
runFixtures(assert,...paths.map(path=>fs.readFileSync(path,'utf8'))).then(n=>console.log('P0933_SALES_FRESHNESS_PASS '+n)).catch(e=>{console.error(e);process.exitCode=1;});
