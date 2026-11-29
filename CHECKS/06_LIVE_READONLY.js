(async()=>{
 'use strict';
 const result={phase:'OBL-03-LIVE-READONLY',checkedAt:new Date().toISOString(),businessWritesPerformed:false,treasuryIntegration:false};
 const auth=window.CustomerAuth?.getState?.();
 result.sessionPresent=Boolean(auth?.user?.id);result.sessionUserIsAnonymous=auth?.user?.is_anonymous===true;
 result.bundle={service:window.ObligationsService?.version||null,ui:window.ObligationsUI?.version||null};
 try{const r=await fetch('./version.json',{cache:'no-store'});result.manifestVersion=r.ok?(await r.json()).version:null;}catch{result.manifestVersion=null;}
 if(!result.sessionPresent||result.bundle.service!=='18.56.149-OBL03'||result.bundle.ui!=='18.56.149-OBL03'){result.status='STOP_SESSION_OR_FRONTEND_NOT_READY';console.log(JSON.stringify(result,null,2));return result;}
 const rows=window.PetatoeLocalization?.getRows?.()||[];
 const own=rows.filter(r=>r.key.startsWith('obligations.')||['sidebar.obligations','permissions.screen.obligations','translationCenter.module.obligations'].includes(r.key));
 result.translations={count:own.length,incomplete:own.filter(r=>!r.complete).length,obligationsRouteCorrect:own.filter(r=>r.key.startsWith('obligations.')).every(r=>r.screenKey==='obligations'&&r.moduleName==='obligations')};
 const allowed=await window.customerSupabase.rpc('obligations_can',{p_action:'view'});
 result.serverCanView=allowed.data===true&&!allowed.error;
 result.clientCanView=window.PermissionEngine?.can?.('obligations','view')===true;
 result.reads={};let sampledIds=[];
 for(const mode of ['dues','payments','all']){
  const started=performance.now();try{
   const data=await window.ObligationsService.list({mode,page:1,size:25,status:'all'});
   result.reads[mode]={ok:true,total:data.total,sampledRows:data.items.length,elapsedMs:Math.round(performance.now()-started),invalidAmounts:data.items.filter(r=>!Number.isFinite(Number(r.amount))).length};
   if(mode==='dues')sampledIds=[...new Set(data.items.map(r=>r.obligation_id))];
  }catch(e){result.reads[mode]={ok:false,errorCode:e.code||null,translationKey:e.translationKey||null,elapsedMs:Math.round(performance.now()-started)};}
 }
 if(result.serverCanView&&sampledIds.length){
  const base=await window.customerSupabase.from('obligations').select('id').in('id',sampledIds);
  result.sampledBaseVisibility={sampledMasters:sampledIds.length,ok:!base.error&&sampledIds.every(id=>base.data?.some(r=>r.id===id)),errorCode:base.error?.code||null};
 }else result.sampledBaseVisibility={status:sampledIds.length?'ACCESS_NOT_GRANTED':'EMPTY_SAMPLE_NO_SCOPE_PROOF'};
 result.status=result.serverCanView?(Object.values(result.reads).every(r=>r.ok)?'BASIC_READS_PASS_NORMAL_SCREENS_AND_WRITES_PENDING':'READ_FAILURE_REVIEW_REQUIRED'):(Object.values(result.reads).every(r=>r.errorCode==='42501')?'EXPECTED_ACCESS_DENIAL':'ACCESS_DENIAL_REVIEW_REQUIRED');
 result.notice='Sequential reads only. No screen rendering, write flow, complete scope, PDF/Excel rendering or concurrent Production performance proof.';
 console.log(JSON.stringify(result,null,2));return result;
})();
