(() => {
 'use strict';
 const $=id=>document.getElementById(id),screen='daftraCenter',t=k=>window.PetatoeLocalization?.t?.('daftra.engine.'+k)||k;
 const auth=()=>window.CustomerAuth?.getState?.(),who=()=>auth()?.profile?.id||null,can=a=>Boolean(who()&&window.PermissionEngine?.can?.(screen,a));
 let active=false,actor=null,seq=0,busy=false,model=null,message='',auto=false,timer=null,confirmAction=null,autoCursor=null,autoStopReason='';
 const INTERVAL=31000;
 const current=(s,u)=>active&&s===seq&&u===who()&&can('view');
 const online=()=>!auth()?.offline&&window.navigator?.onLine!==false;
 const visible=()=>document.visibilityState!=='hidden';
 const canRun=()=>active&&actor===who()&&can('view')&&can('edit')&&online()&&visible();
 const same=(a,b)=>Boolean(a&&b&&a.cycle===b.cycle&&a.next_page===b.next_page&&a.scope===b.scope&&a.complete===b.complete);
 const fmt=v=>v?new Date(v).toLocaleString('en-GB',{timeZone:'Asia/Riyadh'}):'—';
 const put=(id,val)=>{const e=$(id);if(e)e.textContent=val??'—';};
 function stop(reason='auto_paused'){
  auto=false;autoCursor=null;if(timer!==null){window.clearTimeout(timer);timer=null;}
  autoStopReason=reason;render();
 }
 function closeConfirm(){confirmAction=null;const d=$('daftraReadConfirm');if(d?.open)d.close();}
 function render(){
  if(!$('daftraReadSync'))return;
  const allowed=active&&actor===who()&&can('view'),edit=allowed&&can('edit')&&online()&&visible(),m=allowed?model:null,c=m?.cursor;
  for(const [id,enabled,hide] of [['daftraReadNext',edit&&c&&!c.complete&&!m.running&&!auto,!edit],['daftraReadRecent',edit&&c&&!m.running&&!auto,!edit],['daftraReadFull',edit&&c&&!m.running&&!auto,!edit],['daftraReadRefresh',allowed&&online()&&!auto,false],['daftraReadAuto',edit&&c&&!c.complete&&!m.running&&!auto,!edit],['daftraReadPause',edit&&auto,!allowed]]){const e=$(id);if(!e)continue;e.disabled=!enabled||(busy&&id!=='daftraReadPause');e.hidden=hide;}
  for(const [id,val] of [['daftraReadCached',m?.cached],['daftraReadSuccess',m?.completed],['daftraReadFailed',m?.failed],['daftraReadRunning',m?.running],['daftraReadLastProbe',fmt(m?.last_probe)],['daftraReadLastSync',fmt(c?.last_success)],['daftraReadCursor',c?`${t(c.scope)} · ${t(c.complete?'scan_done':'page')} ${c.next_page}${c.scope==='recent'?` · ${c.from_date} / ${c.to_date}`:''}`:'—'],['daftraReadTotal',c?.upstream_total]])put(id,val);
  const total=c?.upstream_total,known=Number.isSafeInteger(total)&&total>=0,done=known?(c.complete?total:Math.min(total,(c.next_page-1)*10)):null;
  const pct=known?(total===0?(c.complete?100:0):Math.floor(done/total*10000)/100):null;
  put('daftraReadProgressText',known?`${done} / ${total} (${pct}%)`:'—');put('daftraReadRemaining',known?total-done:'—');
  const progress=$('daftraReadProgress');if(progress){if(pct===null)progress.removeAttribute('value');else progress.value=pct;}
  // ETA estimates the pacing only; API duration and source changes may extend it.
  const seconds=known&&!c.complete?Math.ceil((total-done)/10)*31:0;
  put('daftraReadEta',known?(c.complete?'0':`${Math.ceil(seconds/60)} ${t('minutes')}`):'—');
  put('daftraReadAutoState',allowed?t(auto?(busy?'auto_working':'auto_waiting'):(autoStopReason|| (c?.complete?'auto_done':'auto_idle'))):'—');
  put('daftraReadStatus',allowed&&message?t(message):'');
  const body=$('daftraReadRows');body.replaceChildren();if(!m)return;
  for(const r of m.logs){const tr=document.createElement('tr');for(const v of [r.cycle,t(r.scope),r.page,t(r.state),t(r.result_code==='ok'?'read_ok':r.result_code),r.attempts,r.fetched,r.changed,fmt(r.started_at)]){const td=document.createElement('td');td.textContent=String(v);tr.append(td);}body.append(tr);}
 }
 async function read(){const {data,error}=await window.customerSupabase.rpc('daftra_p09_read_status');if(error||!data||!Array.isArray(data.logs)||!['full','recent'].includes(data.cursor?.scope)||!Number.isSafeInteger(data.cursor.cycle)||!Number.isSafeInteger(data.cursor.next_page)||typeof data.cursor.complete!=='boolean'||!['cached','completed','failed','running'].every(k=>Number.isSafeInteger(data[k])&&data[k]>=0))throw Error('read');return data;}
 function schedule(){
  if(!auto)return;if(!canRun()){stop('auto_context');return;}
  if(model?.cursor.complete){stop('auto_done');return;}
  timer=window.setTimeout(()=>{timer=null;if(!auto||!canRun()){stop('auto_context');return;}void run('next',true);},INTERVAL);render();
 }
 async function run(action,automatic=false){
  if(!active||actor!==who()||!can('view')||busy||!online()||!window.customerSupabase)return;
  if(action!=='refresh'&&(!canRun()||!model||model.running||(action==='next'&&model.cursor.complete)||(!automatic&&auto)))return;
  if(automatic&&(!auto||!same(autoCursor,model?.cursor))){stop('auto_changed');return;}
  const s=++seq,u=who(),expected=model?.cursor;busy=true;message='loading';render();let success=false;
  try{
   if(automatic){const fresh=await read();if(!current(s,u))return;model=fresh;if(!auto||!canRun()){stop(autoStopReason||'auto_context');return;}if(fresh.running||!same(expected,fresh.cursor)){stop('auto_changed');return;}}
   let data=null,error=null;
   if(action!=='refresh'){
    ({data,error}=await window.customerSupabase.functions.invoke('daftra-read-sync',{body:{action,cycle:expected.cycle,page:expected.next_page}}));if(!current(s,u))return;
    message=error||!data?.code?'unconfirmed':data.code==='ok'?'read_ok':data.code;
   }
   if(!current(s,u))return;const next=await read();if(!current(s,u))return;model=next;
   if(action==='refresh')message='loaded';
   if(automatic&&auto){
    const c=next.cursor,log=next.logs.find(r=>r.id===data?.id);
    success=!error&&data?.code==='ok'&&typeof data.id==='string'&&log?.state==='completed'&&log.result_code==='ok'&&log.cycle===expected.cycle&&log.page===expected.next_page&&c.cycle===expected.cycle&&c.scope===expected.scope&&c.next_page===(c.complete?expected.next_page:expected.next_page+1)&&!next.running;
    if(success){autoCursor=c;if(c.complete)stop('auto_done');}else stop('auto_error');
   }
  }catch{if(current(s,u)){model=null;message='unconfirmed';if(auto)stop('auto_error');}}
  finally{if(current(s,u)){busy=false;render();if(automatic&&auto&&success)schedule();}}
 }
 function startAuto(){if(!canRun()||busy||auto||!model||model.running||model.cursor.complete)return;auto=true;autoStopReason='';autoCursor=model.cursor;schedule();}
 function requestRestart(action){if(!canRun()||busy||auto||!model||model.running)return;const d=$('daftraReadConfirm');if(!d||typeof d.showModal!=='function'){message='unconfirmed';render();return;}confirmAction=action;try{d.showModal();}catch{confirmAction=null;message='unconfirmed';render();}}
 function onViewChanged(name){seq++;stop('auto_context');closeConfirm();active=name===screen;actor=who();busy=false;model=null;message='';autoStopReason='';render();if(active)run('refresh');}
 for(const [id,a] of [['daftraReadNext','next'],['daftraReadRefresh','refresh']])$(id)?.addEventListener('click',()=>run(a));
 for(const [id,a] of [['daftraReadRecent','recent'],['daftraReadFull','full']])$(id)?.addEventListener('click',()=>requestRestart(a));
 $('daftraReadAuto')?.addEventListener('click',startAuto);$('daftraReadPause')?.addEventListener('click',()=>stop('auto_paused'));
 $('daftraReadConfirmYes')?.addEventListener('click',()=>{const a=confirmAction;closeConfirm();if(a)run(a);});$('daftraReadConfirmNo')?.addEventListener('click',closeConfirm);$('daftraReadConfirm')?.addEventListener('close',()=>{confirmAction=null;});
 window.addEventListener('petatoe-language-changed',()=>{if(active)render();});
 window.addEventListener('customer-auth-ready',()=>{if(active)onViewChanged(screen);});
 window.addEventListener('kyum-navigation-permissions-applied',()=>{if(active){if(actor!==who()||!can('view'))onViewChanged(screen);else{if(!canRun()){stop('auto_context');closeConfirm();}render();}}});
 document.addEventListener?.('visibilitychange',()=>{if(!visible()){if(auto)stop('auto_context');closeConfirm();}else if(active)render();});
 window.addEventListener('offline',()=>{if(active){if(auto)stop('auto_context');closeConfirm();render();}});
 window.addEventListener('online',()=>{if(active)render();});
 window.addEventListener('pagehide',()=>{if(auto)stop('auto_context');closeConfirm();});
 window.DaftraReadSyncUI=Object.freeze({onViewChanged});
})();
