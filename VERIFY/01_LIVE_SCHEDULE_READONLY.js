// Run once in the CRM console after publishing 18.56.148, while signed in as Qasim.
// Uses the full normal schedule read pipeline. No business writes or cache clearing.
(async () => {
  const phase='APPT-SCHEDULE-FIX-02-LIVE-READONLY';
  const emit=result=>{console.log(JSON.stringify(result,null,2));return result;};
  const moduleScript=[...document.scripts].find(s=>s.src.includes('/assets/js/installations-service.js'));
  const moduleVersion=moduleScript?new URL(moduleScript.src,location.href).searchParams.get('v'):null;
  const release=window.KYUM_RELEASE_VERSION||null;
  if(release!=='18.56.148'||moduleVersion!=='18.56.148-SCHEDULE02'){
    return emit({phase,release,moduleVersion,status:'UPDATED_RUNTIME_NOT_LOADED'});
  }
  const service=window.InstallationsService,client=window.customerSupabase;
  if(typeof service?.scheduleList!=='function'||typeof client?.auth?.getUser!=='function'){
    return emit({phase,status:'SERVICE_NOT_READY'});
  }
  let user;
  try{const r=await client.auth.getUser();if(r.error)throw r.error;user=r.data?.user;}
  catch(_){return emit({phase,status:'AUTH_CHECK_FAILED'});}
  if(!user?.id||user.is_anonymous===true)return emit({phase,status:'NAMED_SIGN_IN_REQUIRED'});
  const account=user.id==='422fd5a2-4f9c-483f-8c76-37f87c2f4cca'?'qasim':'other_signed_in_account';
  const started=performance.now();let timer,onUpdate,latestNetworkRows;
  const networkUpdate=new Promise(resolve=>{
    onUpdate=event=>{
      if(event.detail?.kind==='schedule'&&event.detail?.source==='network-background'){
        latestNetworkRows=event.detail.data;resolve(latestNetworkRows);
      }
    };
    window.addEventListener('appointments-data-updated',onUpdate);
  });
  const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(new Error('READ_WAIT_EXCEEDED_30000_MS')),30000);});
  try{
    const rows=await Promise.race([(async()=>{
      const initial=await service.scheduleList();
      if(Array.isArray(latestNetworkRows))return latestNetworkRows;
      return service.getReadStatus?.('schedule')?.source==='cache'?networkUpdate:initial;
    })(),timeout]);
    const current=await client.auth.getUser();
    if(current.error||current.data?.user?.id!==user.id)return emit({phase,account,status:'ACCOUNT_CHANGED_OR_AUTH_CHECK_FAILED'});
    if(!Array.isArray(rows))return emit({phase,account,status:'UNEXPECTED_SCHEDULE_RESPONSE'});
    return emit({phase,checkedAt:new Date().toISOString(),release,moduleVersion,account,
      scheduleEntries:rows.length,uniqueRequests:new Set(rows.map(r=>r.id).filter(Boolean)).size,
      elapsedMs:Math.round(performance.now()-started),readSource:service.getReadStatus?.('schedule')?.source||null,
      status:'SCHEDULE_PIPELINE_READ_PASS_SCREEN_AND_SCOPE_CHECKS_PENDING',
      notice:'Full schedule service read, including context lookups. Review the normal calendar and allowed customer/team data; write flows are not tested.'});
  }catch(error){return emit({phase,account,status:'SCHEDULE_PIPELINE_READ_FAILED',
    elapsedMs:Math.round(performance.now()-started),
    errorMessage:String(error?.message||'Schedule read failed').replace(/https?:\/\/\S+/g,'[URL]').slice(0,300)});
  }finally{clearTimeout(timer);window.removeEventListener('appointments-data-updated',onUpdate);}
})();
