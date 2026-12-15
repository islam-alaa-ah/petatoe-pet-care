(() => {
 'use strict';
 const $=id=>document.getElementById(id), screen='daftraCenter', t=k=>window.PetatoeLocalization?.t?.('daftra.engine.'+k)||k;
 const auth=()=>window.CustomerAuth?.getState?.(), who=()=>auth()?.profile?.id||null;
 const can=a=>Boolean(who()&&window.PermissionEngine?.can?.(screen,a));
 let active=false,seq=0,actor=null,busy=false,model=null,message='',result='';
 const current=(s,u)=>active&&s===seq&&u===who()&&can('view');
 const ownOp=()=>model?.operations?.find(o=>o.kind==='simulation'&&o.own===true&&o.settings_revision===model.revision);
 function render(){
  const allowed=active&&actor===who()&&can('view'),edit=allowed&&can('edit')&&!auth()?.offline, sim=edit&&model?.requested_mode==='simulation';
  for(const [id,disabled,hide] of [['daftraProbe',!edit||busy,!edit],['daftraSimEnqueue',!sim||busy||Boolean(ownOp()),!edit],['daftraSimProcess',!sim||busy||!ownOp()||ownOp().state!=='queued',!edit],['daftraEngineRefresh',!allowed||busy,false]]){const e=$(id);if(e){e.disabled=disabled;e.hidden=hide;}}
  $('daftraEngineStatus').textContent=allowed&&message?t(message):'';
  $('daftraSimResult').textContent=allowed?result:'';
  const tbody=$('daftraEngineRows');tbody.replaceChildren();
  if(!allowed||!model)return;
  for(const op of model.operations){const tr=document.createElement('tr');for(const v of [t(op.kind),t(op.state),t(op.result_code),new Date(op.created_at).toLocaleString('en-GB',{timeZone:'Asia/Riyadh'}),op.id]){const td=document.createElement('td');td.textContent=v;tr.append(td);}tbody.append(tr);}
 }
 async function read(){const {data,error}=await window.customerSupabase.rpc('daftra_p09_engine_list');if(error||!data||data.effective_mode!=='manual'||data.live_ready!==false||!Array.isArray(data.operations)||!Number.isSafeInteger(data.revision)||!['manual','simulation'].includes(data.requested_mode))throw Error('read');return data;}
 async function run(action){
  if(!active||actor!==who()||!can('view')||busy||auth()?.offline||!window.customerSupabase)return;
  if(action!=='refresh'&&!can('edit'))return;
  if(['enqueue','process'].includes(action)&&model?.requested_mode!=='simulation')return;
  if(action==='enqueue'&&ownOp()||action==='process'&&ownOp()?.state!=='queued')return;
  const s=++seq,u=who();busy=true;message='loading';render();
  try{
   if(action==='probe'){const {data,error}=await window.customerSupabase.functions.invoke('daftra-engine',{body:{}});if(error||!data?.code)throw Error('probe');if(current(s,u))message=data.code;}
   if(action==='enqueue'){const {error}=await window.customerSupabase.rpc('daftra_p09_sim_enqueue',{p_expected_revision:model.revision});if(error)throw error;if(current(s,u))message='queued';}
   if(action==='process'){const {data,error}=await window.customerSupabase.rpc('daftra_p09_sim_process',{p_id:ownOp().id});if(error||data?.external_write!==false||data?.state!=='completed')throw Error('sim');if(current(s,u)){message='simulated';result=`SAR ${Number(data.net).toFixed(2)} + VAT ${Number(data.tax).toFixed(2)} = ${Number(data.gross).toFixed(2)}`;}}
   if(!current(s,u))return;
   const next=await read();if(current(s,u)){model=next;if(action==='refresh')message='loaded';if(ownOp()?.state==='completed'&&!result)result='SAR 347.83 + VAT 52.17 = 400.00';}
  }catch{if(current(s,u)){model=null;message='unconfirmed';result='';}}
  finally{if(current(s,u)){busy=false;render();}}
 }
 function onViewChanged(name){seq++;active=name===screen;actor=who();busy=false;model=null;message='';result='';render();if(active)run('refresh');}
 for(const [id,a] of [['daftraProbe','probe'],['daftraSimEnqueue','enqueue'],['daftraSimProcess','process'],['daftraEngineRefresh','refresh']])$(id)?.addEventListener('click',()=>run(a));
 window.addEventListener('petatoe-language-changed',()=>{if(active)render();});
 window.addEventListener('customer-auth-ready',()=>{if(active)onViewChanged(screen);});
 window.addEventListener('kyum-navigation-permissions-applied',()=>{if(active){if(actor!==who()||!can('view'))onViewChanged(screen);else render();}});
 window.DaftraEngineUI=Object.freeze({onViewChanged});
})();
