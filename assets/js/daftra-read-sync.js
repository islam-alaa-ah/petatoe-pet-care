(() => {
 'use strict';
 const $=id=>document.getElementById(id),screen='daftraCenter',t=k=>window.PetatoeLocalization?.t?.('daftra.engine.'+k)||k;
 const auth=()=>window.CustomerAuth?.getState?.(),who=()=>auth()?.profile?.id||null,can=a=>Boolean(who()&&window.PermissionEngine?.can?.(screen,a));
 let active=false,actor=null,seq=0,busy=false,model=null,message='';
 const current=(s,u)=>active&&s===seq&&u===who()&&can('view');
 const canRestart=c=>Boolean(c);
 const fmt=v=>v?new Date(v).toLocaleString('en-GB',{timeZone:'Asia/Riyadh'}):'—';
 function render(){
  if(!$('daftraReadSync'))return;
  const allowed=active&&actor===who()&&can('view'),edit=allowed&&can('edit')&&!auth()?.offline,m=allowed?model:null,c=m?.cursor;
  for(const [id,enabled,hide] of [['daftraReadNext',edit&&c&&!c.complete&&!m.running,!edit],['daftraReadRecent',edit&&canRestart(c)&&!m.running,!edit],['daftraReadFull',edit&&canRestart(c)&&!m.running,!edit],['daftraReadRefresh',allowed&&!auth()?.offline,false]]){const e=$(id);e.disabled=!enabled||busy;e.hidden=hide;}
  for(const [id,val] of [['daftraReadCached',m?.cached],['daftraReadSuccess',m?.completed],['daftraReadFailed',m?.failed],['daftraReadRunning',m?.running],['daftraReadLastProbe',fmt(m?.last_probe)],['daftraReadLastSync',fmt(c?.last_success)],['daftraReadCursor',c?`${t(c.scope)} · ${t(c.complete?'scan_done':'page')} ${c.next_page}${c.scope==='recent'?` · ${c.from_date} / ${c.to_date}`:''}`:'—'],['daftraReadTotal',c?.upstream_total]])$(id).textContent=val??'—';
  $('daftraReadStatus').textContent=allowed&&message?t(message):'';
  const body=$('daftraReadRows');body.replaceChildren();if(!m)return;
  for(const r of m.logs){const tr=document.createElement('tr');for(const v of [r.cycle,t(r.scope),r.page,t(r.state),t(r.result_code==='ok'?'read_ok':r.result_code),r.attempts,r.fetched,r.changed,fmt(r.started_at)]){const td=document.createElement('td');td.textContent=String(v);tr.append(td);}body.append(tr);}
 }
 async function read(){const {data,error}=await window.customerSupabase.rpc('daftra_p09_read_status');if(error||!data||!Array.isArray(data.logs)||!['full','recent'].includes(data.cursor?.scope)||!Number.isSafeInteger(data.cursor.cycle)||!Number.isSafeInteger(data.cursor.next_page)||typeof data.cursor.complete!=='boolean'||!['cached','completed','failed','running'].every(k=>Number.isSafeInteger(data[k])&&data[k]>=0))throw Error('read');return data;}
 async function run(action){
  if(!active||actor!==who()||!can('view')||busy||auth()?.offline||!window.customerSupabase)return;
  if(action!=='refresh'&&(!can('edit')||!model||model.running||(action==='next'?model.cursor.complete:!canRestart(model.cursor))))return;
  if(action!=='refresh'&&action!=='next'&&!window.confirm(t('restart_confirm')))return;
  const s=++seq,u=who();busy=true;message='loading';render();
  try{
   if(action!=='refresh'){const {data,error}=await window.customerSupabase.functions.invoke('daftra-read-sync',{body:{action,cycle:model.cursor.cycle,page:model.cursor.next_page}});if(!current(s,u))return;message=error||!data?.code?'unconfirmed':data.code==='ok'?'read_ok':data.code;}
   if(!current(s,u))return;const next=await read();if(current(s,u)){model=next;if(action==='refresh')message='loaded';}
  }catch{if(current(s,u)){model=null;message='unconfirmed';}}
  finally{if(current(s,u)){busy=false;render();}}
 }
 function onViewChanged(name){seq++;active=name===screen;actor=who();busy=false;model=null;message='';render();if(active)run('refresh');}
 for(const [id,a] of [['daftraReadNext','next'],['daftraReadRecent','recent'],['daftraReadFull','full'],['daftraReadRefresh','refresh']])$(id)?.addEventListener('click',()=>run(a));
 window.addEventListener('petatoe-language-changed',()=>{if(active)render();});
 window.addEventListener('customer-auth-ready',()=>{if(active)onViewChanged(screen);});
 window.addEventListener('kyum-navigation-permissions-applied',()=>{if(active){if(actor!==who()||!can('view'))onViewChanged(screen);else render();}});
 window.DaftraReadSyncUI=Object.freeze({onViewChanged});
})();
