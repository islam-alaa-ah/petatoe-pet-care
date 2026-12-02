// Run only after opening Schedule & Distribution in the normal signed-in app.
// Backend reads and the existing local cache refresh only. No queue or financial command.
(async()=>{
  const expected='18.56.157-SCHEDULE03',service=window.InstallationsService,helper=window.PetatoeReadBatch;
  const result={phase:'APPT-SCHEDULE-FIX-03-LIVE-READONLY',checkedAt:new Date().toISOString(),helperVersion:helper?.version||null,serviceVersion:service?.readVersion||null,view:window.KYUMNavigation?.current?.()||null};
  const output=()=>{console.log(JSON.stringify(result,null,2));return result;};
  if(result.helperVersion!==expected||result.serviceVersion!==expected){result.status='RELEASE_FILES_NOT_MATCHED_REFRESH_APP_FIRST';return output();}
  if(result.view!=='installationSchedule'||document.visibilityState==='hidden'){result.status='OPEN_SCHEDULE_SCREEN_FIRST';return output();}
  const auth=window.CustomerAuth?.getState?.()||{},owner=auth.user?.id;
  if(!owner||auth.profile?.id!==owner||auth.profile?.is_active===false||auth.user?.is_anonymous===true){result.status='NORMAL_SIGNED_IN_SESSION_REQUIRED';return output();}
  const start=Date.now();
  try{
    if(!service.getReadStatus?.('schedule'))await service.scheduleList();
    await service.refreshActiveContexts();
    if(window.CustomerAuth?.getState?.().user?.id!==owner){result.status='SESSION_CHANGED_DURING_READ';return output();}
    const read=service.getReadStatus?.('schedule'),updatedAt=Number(read?.metadata?.updatedAt||read?.updatedAt||0),count=read?.metadata?.recordCount;
    result.read={source:read?.source||null,stale:read?.stale===true,recordCount:Number.isSafeInteger(count)?count:null,freshNetworkRead:read?.source==='network'&&read?.stale!==true&&updatedAt>=start};
    result.elapsedMs=Date.now()-start;result.status=result.read.freshNetworkRead?'FRESH_SCHEDULE_READ_PASS_SCREEN_AND_SCOPE_REVIEW_PENDING':'FRESH_SCHEDULE_READ_NOT_PROVEN';
  }catch(error){result.elapsedMs=Date.now()-start;result.errorCode=/^[A-Z0-9_]{1,64}$/.test(String(error?.code||''))?String(error.code):'UNKNOWN';const status=Number(error?.status);result.errorStatus=status>=100&&status<=599?status:null;result.status='SCHEDULE_READ_FAILED';}
  result.notice='No customer names, identifiers, financial values or credentials are included. Review the calendar and the account’s permitted data separately.';
  return output();
})();
