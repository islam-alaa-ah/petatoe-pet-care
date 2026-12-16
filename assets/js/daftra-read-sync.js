(() => {
 'use strict';
 const $=id=>document.getElementById(id),screen='daftraCenter',t=k=>window.PetatoeLocalization?.t?.('daftra.engine.'+k)||k;
 const auth=()=>window.CustomerAuth?.getState?.(),who=()=>auth()?.profile?.id||null,can=a=>Boolean(who()&&window.PermissionEngine?.can?.(screen,a));
 let active=false,actor=null,seq=0,busy=false,model=null,message='',timer=null,confirmAction=null;
 const online=()=>!auth()?.offline&&window.navigator?.onLine!==false,visible=()=>document.visibilityState!=='hidden';
 const current=(s,u)=>active&&s===seq&&u===who()&&can('view');
 const fmt=v=>v?new Date(v).toLocaleString('en-GB',{timeZone:'Asia/Riyadh'}):'—';
 const put=(id,val)=>{const e=$(id);if(e)e.textContent=val??'—';};
 const statusKey=b=>b?.stale_running?'bg_stale':b?.state==='hold'?'bg_hold':b?.state==='armed'&&b?.next_attempt_at?'bg_backoff':({armed:'bg_armed',running:'bg_running',paused:'bg_paused',complete:'bg_complete'}[b?.state]||'bg_unknown');
 const retryable=b=>['upstream_rate','upstream_http','upstream_timeout','upstream_network','dispatch_failed','dispatch_timeout'].includes(b?.last_result);
 function clear(){if(timer!==null){clearTimeout(timer);timer=null;}}
 function closeConfirm(){confirmAction=null;const d=$('daftraReadConfirm');if(d?.open)d.close();}
 function render(){if(!$('daftraReadSync'))return;const allowed=active&&actor===who()&&can('view'),edit=allowed&&can('edit')&&online(),m=allowed?model:null,c=m?.cursor,b=m?.background;
  const working=b&&['armed','running'].includes(b.state), resumable=b?.managed&&!c?.complete&&(b.state==='paused'||(b.state==='hold'&&retryable(b))),ready=b?.scheduler_ready;
  for(const [id,enabled,hide] of [['daftraReadNext',edit&&ready&&resumable&&!m.running,!edit],['daftraReadRecent',edit&&ready&&b&&!working&&!m.running,!edit],['daftraReadFull',edit&&ready&&b&&!working&&!m.running,!edit],['daftraReadRefresh',allowed&&online(),false],['daftraReadAuto',edit&&ready&&resumable&&!m.running,!edit],['daftraReadPause',edit&&working,!allowed]]){const e=$(id);if(e){e.disabled=!enabled||busy;e.hidden=hide;}}
  for(const [id,val] of [['daftraReadCached',m?.cached],['daftraReadSuccess',m?.completed],['daftraReadFailed',m?.failed],['daftraReadRunning',m?.running],['daftraReadLastProbe',fmt(m?.last_probe)],['daftraReadLastSync',fmt(c?.last_success)],['daftraReadCursor',c?`${t(c.scope)} · ${t(c.complete?'scan_done':'page')} ${c.next_page}${b?.managed?` · ${b.window_from||'…'} / ${b.window_to}`:''}`:'—'],['daftraReadTotal',c?.upstream_total]])put(id,val);
  const total=c?.upstream_total,known=Number.isSafeInteger(total)&&total>=0,done=known?Math.min(total,m.cycle_fetched):null,pct=known?(total===0?(c.complete?100:0):Math.floor(done/total*10000)/100):null;
  put('daftraReadProgressText',known?`${done} / ${total} (${pct}%)`:'—');put('daftraReadRemaining',known?total-done:'—');const p=$('daftraReadProgress');if(p){if(pct===null)p.removeAttribute('value');else p.value=pct;}
  put('daftraReadEta',known?(c.complete?'0':`${Math.ceil(Math.ceil((total-done)/(b?.batch_size||10))*(b?.interval||31)/60)} ${t('minutes')}`):'—');
  put('daftraReadAutoState',allowed&&b?`${t(statusKey(b))}${b.last_result&&b.state==='hold'?' · '+t(b.last_result):''}`:'—');put('daftraReadStatus',allowed&&message?t(message):'');
  const rows=$('daftraReadRows');if(!rows)return;rows.replaceChildren();if(!m)return;for(const r of m.logs){const tr=document.createElement('tr');for(const v of [r.cycle,t(r.scope),r.page,t(r.state),t(r.result_code==='ok'?'read_ok':r.result_code),r.attempts,r.fetched,r.changed,fmt(r.started_at)]){const td=document.createElement('td');td.textContent=String(v);tr.append(td);}rows.append(tr);}
 }
 async function read(){const {data,error}=await window.customerSupabase.rpc('daftra_p09_bg_ui_status');if(error||!data?.background||!Array.isArray(data.logs)||!Number.isSafeInteger(data.cycle_fetched)||!Number.isSafeInteger(data.background.revision))throw Error('read');return data;}
 function schedule(){clear();if(active&&can('view')&&online()&&visible())timer=setTimeout(()=>void run('refresh'),10000);}
 async function run(action){if(!active||actor!==who()||!can('view')||busy||!online()||!window.customerSupabase)return;if(action!=='refresh'&&(!can('edit')||!model))return;clear();const s=++seq,u=who();busy=true;message=action==='refresh'?'':'loading';render();try{if(action!=='refresh'){const {error}=await window.customerSupabase.rpc('daftra_p09_bg_control',{p_action:action,p_revision:model.background.revision});if(!current(s,u))return;message=error?'bg_control_failed':'bg_command_ok';}const next=await read();if(!current(s,u))return;model=next;}catch{if(current(s,u)){model=null;message='unconfirmed';}}finally{if(current(s,u)){busy=false;render();schedule();}}}
 function restart(action){if(!can('edit')||busy||!model)return;const d=$('daftraReadConfirm');if(!d||typeof d.showModal!=='function')return;confirmAction=action;try{d.showModal();}catch{confirmAction=null;}}
 function onViewChanged(name){window.DaftraOperationalReview?.onViewChanged?.(name);seq++;clear();closeConfirm();active=name===screen;actor=who();busy=false;model=null;message='';render();if(active)void run('refresh');}
 for(const [id,a] of [['daftraReadNext','once'],['daftraReadRefresh','refresh'],['daftraReadAuto','resume'],['daftraReadPause','pause']])$(id)?.addEventListener('click',()=>void run(a));
 for(const [id,a] of [['daftraReadRecent','start_recent'],['daftraReadFull','start_full']])$(id)?.addEventListener('click',()=>restart(a));
 $('daftraReadConfirmYes')?.addEventListener('click',()=>{const a=confirmAction;closeConfirm();if(a)void run(a);});$('daftraReadConfirmNo')?.addEventListener('click',closeConfirm);$('daftraReadConfirm')?.addEventListener('close',()=>{confirmAction=null;});
 window.addEventListener('petatoe-language-changed',()=>{if(active)render();});window.addEventListener('customer-auth-ready',()=>{if(active)onViewChanged(screen);});window.addEventListener('kyum-navigation-permissions-applied',()=>{if(active){if(actor!==who()||!can('view'))onViewChanged(screen);else render();}});
 document.addEventListener('visibilitychange',()=>{if(!visible()){clear();closeConfirm();}else if(active)void run('refresh');});window.addEventListener('offline',()=>{clear();if(active)render();});window.addEventListener('online',()=>{if(active)void run('refresh');});window.addEventListener('pagehide',clear);
 window.DaftraReadSyncUI=Object.freeze({onViewChanged});
})();
