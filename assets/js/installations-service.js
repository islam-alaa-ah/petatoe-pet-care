(function(){
  function db(){if(!window.customerSupabase) throw new Error('اتصال Supabase غير جاهز.');return window.customerSupabase}
  function notifyEvent(eventKey,requestId,visitId,metadata,occurrenceKey){try{return window.NotificationCenterService?.emit?.(eventKey,{requestId:requestId||null,visitId:visitId||null,metadata:metadata||{},occurrenceKey:occurrenceKey||null})}catch(e){console.warn('[Notifications]',e);return null}}
  function appointmentT(key,fallback,vars={}){const value=window.PetatoeLocalization?.t?.(key,vars);return value&&value!==`[${key}]`?value:(fallback||key)}
  async function hasExecutionVisit(requestId){if(!requestId)return false;const {data,error}=await db().from('installation_execution_visits').select('id').eq('installation_request_id',requestId).limit(1);return !error&&Array.isArray(data)&&data.length>0}
  async function fetchPaged(factory,pageSize=500){const all=[];for(let start=0;;start+=pageSize){const {data,error}=await factory(start,start+pageSize-1);if(error)throw error;const page=data||[];all.push(...page);if(page.length<pageSize)break}return all}
  function requireAction(action,screen='installationRequests'){const p=window.CustomerPermissions;if(p?.requireAction && !p.requireAction(screen,action,{silent:true})) throw new Error('ليس لديك صلاحية لتنفيذ هذا الإجراء.');}
  const APPOINTMENTS_CACHE_PREFIX='appointments:v1:data:';
  const APPOINTMENTS_SCOPE_KEY='appointments:v1:scope';
  const APPOINTMENTS_CACHE_TTL_MS=5*60*1000;
  const APPOINTMENTS_CACHE_STALE_MAX_MS=45*24*60*60*1000;
  const APPOINTMENTS_SCOPE_TTL_MS=60*1000;
  const APPOINTMENTS_SCOPE_STALE_MAX_MS=365*24*60*60*1000;
  const APPOINTMENTS_CACHE_SCHEMA_VERSION=1;
  const APPOINTMENT_SCREENS=['installationsOverview','installationRequestNew','installationRequests','installationSchedule','installationExecution','installationCompletion','installationExceptions','installationReports','installationSettings'];
  const appointmentReadStatus={};
  const appointmentActiveContexts=new Map();
  const appointmentRefreshes=new Map();
  const appointmentScopeMemory=new Map();
  const EXECUTION_QUEUE_ENTITY='installation_execution';
  const EXECUTION_SELECTION_CANONICAL_RPC='select_installation_execution_visit'; // Invoked server-side by sync_installation_execution_transition.
  const FINANCIAL_GROUP_INVOICE_CANONICAL_RPC='confirm_installation_execution_group_and_create_invoice_v5'; // Invoked server-side by confirm_installation_execution_and_create_invoice_safe_v1.
  const SAFE_EXECUTION_TRANSITIONS=Object.freeze(['select','on_route','map_opened','arrived','start']);
  const EXECUTION_TRANSITION_ORDER=Object.freeze({select:0,on_route:1,map_opened:2,arrived:3,start:4});

  function appointmentOnlineRequired(){return 'هذه العملية تحتاج اتصالًا بالإنترنت.'}
  function ensureAppointmentOnline(){if(navigator.onLine===false)throw new Error(appointmentOnlineRequired());}
  function currentAppointmentUserId(){return window.CustomerAuth?.getState?.().user?.id||window.KYUMOfflineSessionStore?.currentUserId?.()||window.CustomerAuth?.getState?.().profile?.id||null}
  function currentAppointmentProfile(){const auth=window.CustomerAuth?.getState?.()||{},userId=currentAppointmentUserId();return auth.profile||window.KYUMOfflineSessionStore?.loadProfile?.(userId)||{};}
  async function appointmentNamespace(){
    const userId=currentAppointmentUserId();
    if(userId)return `user:${userId}`;
    if(navigator.onLine!==false){
      try{const result=await db().auth?.getUser?.(),id=result?.data?.user?.id;if(id)return `user:${id}`;}catch(_){}
    }
    throw new Error(appointmentOnlineRequired());
  }
  function appointmentPermissionRows(rows){
    return (Array.isArray(rows)?rows:[]).filter(row=>APPOINTMENT_SCREENS.includes(String(row?.screenKey||row?.screen_key||''))).map(row=>({
      screenKey:String(row?.screenKey||row?.screen_key||''),
      canView:Boolean(row?.can_view??row?.canView),canAdd:Boolean(row?.can_add??row?.canAdd),canEdit:Boolean(row?.can_edit??row?.canEdit),canDelete:Boolean(row?.can_delete??row?.canDelete),canExport:Boolean(row?.can_export??row?.canExport)
    })).sort((a,b)=>a.screenKey.localeCompare(b.screenKey));
  }
  function appointmentPermissionFingerprint(){
    const auth=window.CustomerAuth?.getState?.()||{},profile=currentAppointmentProfile(),role=String(profile?.role||window.CustomerPermissions?.currentRole?.()||'viewer');
    const snapshot=window.PermissionEngine?.snapshot?.();let rows=appointmentPermissionRows(snapshot?.rows||[]);
    if(!rows.length&&role!=='super_admin')rows=appointmentPermissionRows(window.KYUMOfflineSessionStore?.loadPermissions?.(currentAppointmentUserId())||[]);
    return window.KYUMSmartCache?.hashValue?.({role,rows})||`role-${encodeURIComponent(role)}`;
  }
  function appointmentCan(screen,action='view'){
    const pe=window.PermissionEngine?.can?.(screen,action);if(pe!==undefined&&pe!==null)return pe===true;
    const cp=window.CustomerPermissions?.canScreen?.(screen,action);if(cp!==undefined&&cp!==null)return cp===true;
    return window.CustomerPermissions?.canAction?.(screen,action)===true;
  }
  function requireAnyAppointmentAction(actions=[]){if((actions||[]).some(([screen,action])=>appointmentCan(screen,action)))return true;throw new Error('ليس لديك صلاحية عرض هذه البيانات.');}
  function appointmentToken(parts=[]){return (parts||[]).map(value=>encodeURIComponent(String(value??'').trim()||'*')).join('|');}
  function normalizeAppointmentScope(snapshot={}){
    const repIds=[...new Set((snapshot.representativeIds||[]).filter(Boolean).map(String))].sort();
    const customerRepIds=[...new Set((snapshot.customerRepresentativeIds||[]).filter(Boolean).map(String))].sort();
    const teamIds=[...new Set((snapshot.teamIds||[]).filter(Boolean).map(String))].sort();
    return {role:String(snapshot.role||'viewer'),accessMode:String(snapshot.accessMode||'own'),representativeIds:repIds,customerAccessMode:String(snapshot.customerAccessMode||'own'),customerRepresentativeIds:customerRepIds,teamIds,representativeId:String(snapshot.representativeId||''),bindingTeamId:String(snapshot.bindingTeamId||''),technicianName:String(snapshot.technicianName||'').trim()};
  }
  async function readAppointmentScopeCache(namespace){
    if(!window.KYUMSmartCache)return null;
    const hit=await window.KYUMSmartCache.get(APPOINTMENTS_SCOPE_KEY,{namespace,allowStale:true,allowStaleAnyAge:true,staleMaxMs:APPOINTMENTS_SCOPE_STALE_MAX_MS});
    return hit?.hit?hit:null;
  }
  async function persistAppointmentScope(namespace,snapshot){
    if(!window.KYUMSmartCache)return null;
    return window.KYUMSmartCache.set(APPOINTMENTS_SCOPE_KEY,snapshot,{namespace,ttlMs:APPOINTMENTS_SCOPE_TTL_MS,staleMaxMs:APPOINTMENTS_SCOPE_STALE_MAX_MS,source:'supabase-scope',schemaVersion:APPOINTMENTS_CACHE_SCHEMA_VERSION});
  }
  async function fetchAppointmentScopeOnline(namespace){
    ensureAppointmentOnline();
    const profile=currentAppointmentProfile(),userId=currentAppointmentUserId(),role=String(profile?.role||window.CustomerPermissions?.currentRole?.()||'viewer');
    if(!userId)throw new Error(appointmentOnlineRequired());
    let snapshot;
    if(role==='super_admin')snapshot=normalizeAppointmentScope({role,accessMode:'all',representativeIds:[],customerAccessMode:'all',customerRepresentativeIds:[],teamIds:[],representativeId:profile?.representative_id||''});
    else{
      const [profileResult,repsResult,teamsResult,bindingResult,customerProfileResult,customerRepsResult]=await Promise.all([
        db().from('installation_data_access_profiles').select('access_mode,updated_at').eq('user_id',userId).maybeSingle(),
        db().from('installation_data_access_representatives').select('representative_id').eq('user_id',userId),
        db().from('installation_team_access').select('installation_team_id').eq('user_id',userId),
        db().from('installation_user_technician_bindings').select('installation_team_id,technician_name,updated_at').eq('user_id',userId).maybeSingle(),
        db().from('user_data_access_profiles').select('access_mode,updated_at').eq('user_id',userId).maybeSingle(),
        db().from('user_data_access_representatives').select('representative_id').eq('user_id',userId)
      ]);
      const errors=[profileResult.error,repsResult.error,teamsResult.error,bindingResult.error,customerProfileResult.error,customerRepsResult.error].filter(error=>error&&error.code!=='PGRST116');
      if(errors.length)throw new Error('تعذر تحديث نطاق الوصول للمواعيد: '+String(errors[0]?.message||errors[0]));
      const accessMode=String(profileResult.data?.access_mode||'own').trim().toLowerCase(),customerAccessMode=String(customerProfileResult.data?.access_mode||'own').trim().toLowerCase();
      const representativeIds=[profile?.representative_id,...(repsResult.data||[]).map(row=>row.representative_id)].filter(Boolean),customerRepresentativeIds=[profile?.representative_id,...(customerRepsResult.data||[]).map(row=>row.representative_id)].filter(Boolean);
      snapshot=normalizeAppointmentScope({role,accessMode,representativeIds,customerAccessMode,customerRepresentativeIds,teamIds:(teamsResult.data||[]).map(row=>row.installation_team_id),representativeId:profile?.representative_id||'',bindingTeamId:bindingResult.data?.installation_team_id||'',technicianName:bindingResult.data?.technician_name||''});
    }
    const previous=await readAppointmentScopeCache(namespace).catch(()=>null),previousHash=previous?.data?window.KYUMSmartCache?.hashValue?.(normalizeAppointmentScope(previous.data)):null,nextHash=window.KYUMSmartCache?.hashValue?.(snapshot);
    if(previousHash&&nextHash&&previousHash!==nextHash&&window.KYUMSmartCache)await window.KYUMSmartCache.removePrefix(APPOINTMENTS_CACHE_PREFIX,{namespace});
    await persistAppointmentScope(namespace,snapshot);
    appointmentScopeMemory.set(namespace,{snapshot,loadedAt:Date.now()});
    return snapshot;
  }
  async function appointmentScopeSnapshot({force=false}={}){
    const namespace=await appointmentNamespace(),memo=appointmentScopeMemory.get(namespace);
    if(!force&&memo&&Date.now()-memo.loadedAt<APPOINTMENTS_SCOPE_TTL_MS)return memo.snapshot;
    if(navigator.onLine!==false)return fetchAppointmentScopeOnline(namespace);
    const cached=await readAppointmentScopeCache(namespace);
    if(cached?.data){const snapshot=normalizeAppointmentScope(cached.data);appointmentScopeMemory.set(namespace,{snapshot,loadedAt:Date.now()});return snapshot;}
    throw new Error('لا توجد بيانات نطاق مواعيد محفوظة لهذا المستخدم. افتح إدارة المواعيد مرة واحدة أثناء الاتصال بالإنترنت.');
  }
  function appointmentScopeFingerprint(snapshot){return window.KYUMSmartCache?.hashValue?.(normalizeAppointmentScope(snapshot))||appointmentToken([snapshot?.role,snapshot?.accessMode,...(snapshot?.representativeIds||[]),snapshot?.customerAccessMode,...(snapshot?.customerRepresentativeIds||[]),...(snapshot?.teamIds||[]),snapshot?.bindingTeamId,snapshot?.technicianName]);}
  async function appointmentContext(kind,actions,parts=[]){
    requireAnyAppointmentAction(actions);
    const namespace=await appointmentNamespace(),scope=await appointmentScopeSnapshot(),permissionHash=appointmentPermissionFingerprint(),scopeHash=appointmentScopeFingerprint(scope),contextToken=appointmentToken(parts);
    return {kind,actions,parts,namespace,permissionHash,scopeHash,scope,contextToken,key:`${APPOINTMENTS_CACHE_PREFIX}${permissionHash}:${scopeHash}:${kind}:${contextToken}`};
  }
  function setAppointmentReadStatus(kind,source,metadata=null,stale=false){appointmentReadStatus[kind]={source,stale:Boolean(stale),metadata:metadata||null,updatedAt:Number(metadata?.updatedAt||Date.now())};return appointmentReadStatus[kind];}
  function appointmentCacheStatusMessage(kind){
    const state=appointmentReadStatus[kind];if(state?.source!=='cache')return '';
    const tr=(key,fallback,vars={})=>{const value=window.PetatoeLocalization?.t?.(key,vars);return value&&!/^\[.+\]$/.test(value)?value:fallback;};
    const updatedAt=Number(state?.metadata?.updatedAt||state?.updatedAt||0);if(!updatedAt)return tr('shared.cache.local','يتم عرض آخر بيانات محفوظة محليًا.');
    const minutes=Math.max(0,Math.floor((Date.now()-updatedAt)/60000));if(minutes<1)return tr('shared.cache.lessMinute','يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ أقل من دقيقة.');
    if(minutes<60)return tr('shared.cache.minutes',`يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ ${minutes} دقيقة.`,{count:minutes});
    const hours=Math.floor(minutes/60);if(hours<24)return tr('shared.cache.hours',`يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ ${hours} ساعة.`,{count:hours});
    const days=Math.floor(hours/24);return tr('shared.cache.days',`يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ ${days} يوم.`,{count:days});
  }
  function emitAppointmentUpdate(kind,context,data,source){window.dispatchEvent?.(new CustomEvent('appointments-data-updated',{detail:{kind,contextKey:context?.key||'',namespace:context?.namespace||'',data,source,updatedAt:Date.now()}}));}
  function isCurrentAppointmentUpdate(detail){
    const entry=appointmentActiveContexts.get(detail?.contextKey);
    return Boolean(entry&&entry.kind===detail.kind&&detail.namespace===entry.context.namespace&&detail.namespace===`user:${currentAppointmentUserId()||''}`&&entry.context.permissionHash===appointmentPermissionFingerprint()&&entry.actions.some(([screen])=>screen===window.KYUMNavigation?.current?.()));
  }

  // Separate cache key: old app versions continue to see the original array contract.
  const APPOINTMENT_DELTA_KINDS=new Set(['requests','completion','schedule','execution','exceptions']);
  function usesAppointmentManifest(context){return APPOINTMENT_DELTA_KINDS.has(context.kind)&&context.scope?.role==='super_admin'&&currentAppointmentProfile()?.role==='super_admin'&&typeof window.KYUMSyncEngine?.syncManifest==='function';}
  const appointmentDeltaKey=context=>context.key+':manifest-v1';
  async function readAppointmentDelta(context){
    const hit=await window.KYUMSmartCache?.get(appointmentDeltaKey(context),{namespace:context.namespace,allowStale:true,staleMaxMs:APPOINTMENTS_CACHE_STALE_MAX_MS});
    return hit?.hit&&hit.data?.version===1&&Array.isArray(hit.data.rows)?{...hit,data:hit.data.rows,bundle:hit.data}:null;
  }
  function validateAppointmentManifestRows(kind,rows,ids){
    if(!Array.isArray(rows)||!Array.isArray(ids))return false;
    const wanted=new Set(ids),seen=new Set(),covered=new Set();
    for(const row of rows){const id=String(row?.id||''),key=kind==='completion'?row?.rowKey:kind==='schedule'||kind==='execution'?(row?.scheduleEntryId||row?.visitId||id):id;if(!wanted.has(id)||typeof key!=='string'||!key||seen.has(key))return false;seen.add(key);covered.add(id);}
    return covered.size===wanted.size;
  }
  async function fetchAppointmentManifest(kind,digest){
    const {data,error}=await db().rpc(['requests','completion'].includes(kind)?'appointment_delta_manifest_p0924':'workspace_delta_manifest_p0924b',{p_kind:kind,p_known_digest:digest});
    if(error)throw error;
    return data;
  }
  function sortAppointmentManifestRows(kind,rows){
    if(kind==='schedule'||kind==='execution')return rows.sort((a,b)=>String(a.scheduledDate||'9999').localeCompare(String(b.scheduledDate||'9999'))||String(a.scheduledTime||'99:99').localeCompare(String(b.scheduledTime||'99:99'))||String(a.requestNumber||'').localeCompare(String(b.requestNumber||''))||Number(a.visitNo||0)-Number(b.visitNo||0)||String(a.scheduleEntryId||a.id).localeCompare(String(b.scheduleEntryId||b.id)));
    if(kind==='exceptions')return rows.sort((a,b)=>String(b.lastStatusChangedAt||'').localeCompare(String(a.lastStatusChangedAt||''))||String(a.id).localeCompare(String(b.id)));
    return rows.sort((a,b)=>String(kind==='completion'?b.completedAt:b.createdAt).localeCompare(String(kind==='completion'?a.completedAt:a.createdAt))||String(a.rowKey||a.id).localeCompare(String(b.rowKey||b.id)));
  }
  async function persistAppointmentDelta(context,bundle){
    return window.KYUMSmartCache?.set(appointmentDeltaKey(context),bundle,{namespace:context.namespace,ttlMs:APPOINTMENTS_CACHE_TTL_MS,staleMaxMs:APPOINTMENTS_CACHE_STALE_MAX_MS,source:'supabase',schemaVersion:1});
  }
  async function scopedAppointmentBatch(ids,column,factory){
    return ids===null?window.PetatoeReadBatch.all(factory):window.PetatoeReadBatch.byIds(ids,batch=>factory().in(column,batch));
  }
  async function scopedScheduleBase(ids){
    if(ids===null)return window.PetatoeReadBatch.jsonArray(()=>db().rpc('get_installation_schedule_global'),{requiredKeys:['id']});
    const data=[];
    for(let i=0;i<ids.length;i+=75){
      const x=await window.PetatoeReadBatch.jsonArray(()=>db().rpc('workspace_delta_rows_p0924b',{p_kind:'schedule',p_ids:ids.slice(i,i+75)}),{requiredKeys:['id']});
      if(x.error)return x;data.push(...x.data);
    }
    return {data,error:null};
  }
  async function fetchScopedAppointmentPages(factory,ids,column,pageSize=500){
    if(ids===null)return fetchPaged(factory,pageSize);
    if(!Array.isArray(ids))throw Error('APPOINTMENT_DELTA_SCOPE_INVALID');
    const all=[],unique=[...new Set(ids)];
    for(let i=0;i<unique.length;i+=75){const batch=unique.slice(i,i+75);all.push(...await fetchPaged((from,to)=>factory(from,to).in(column,batch),pageSize));}
    return all;
  }
  async function persistAppointmentWorkspace(context,data,source='supabase'){
    if(!window.KYUMSmartCache)return null;
    return window.KYUMSmartCache.set(context.key,data,{namespace:context.namespace,ttlMs:APPOINTMENTS_CACHE_TTL_MS,staleMaxMs:APPOINTMENTS_CACHE_STALE_MAX_MS,source,schemaVersion:APPOINTMENTS_CACHE_SCHEMA_VERSION});
  }
  async function readAppointmentWorkspace(context){
    if(!window.KYUMSmartCache)return null;
    if(usesAppointmentManifest(context)){const delta=await readAppointmentDelta(context);if(delta)return delta;}
    const hit=await window.KYUMSmartCache.get(context.key,{namespace:context.namespace,allowStale:true,staleMaxMs:APPOINTMENTS_CACHE_STALE_MAX_MS});
    return hit?.hit?hit:null;
  }

  const APPOINTMENT_DEPENDENT_REPORTS=new Set(['operationalReport','summaryReport']);
  function useDependentReport(context){return APPOINTMENT_DEPENDENT_REPORTS.has(context.kind)&&context.scope?.role==='super_admin'&&currentAppointmentProfile()?.role==='super_admin'&&typeof window.KYUMSyncEngine?.syncDependentSnapshot==='function'&&!!window.KYUMSmartCache;}
  async function fetchDependentReport(context,fetcher,assertContext){
    // Keep localized report text and browser timezone separate across retained snapshots.
    const locale=window.PetatoeLocalization?.getLanguage?.()||document.documentElement?.lang||'ar',zone=Intl.DateTimeFormat().resolvedOptions().timeZone||'';
    const scopeKey=context.key+':dependent:v1:'+encodeURIComponent(locale)+':'+encodeURIComponent(zone);
    const assertScope=()=>{assertContext();if(currentAppointmentProfile()?.role!=='super_admin'||!appointmentCan('installationReports','view'))throw Object.assign(Error('READ_SESSION_CHANGED'),{code:'READ_SESSION_CHANGED'});};
    return window.KYUMSyncEngine.syncDependentSnapshot({entity:'appointment_live_reports',namespace:context.namespace,scopeKey,kind:context.kind,assertScope,cacheOptions:{ttlMs:APPOINTMENTS_CACHE_TTL_MS,staleMaxMs:APPOINTMENTS_CACHE_STALE_MAX_MS,schemaVersion:1},
      fetchSignature:async()=>{const r=await db().rpc('workspace_report_signature_p0924b',{p_kind:context.kind});if(r.error)throw r.error;return r.data;},fetchPayload:()=>fetcher()});
  }
  async function fetchAndPersistAppointment(kind,context,fetcher,{emit=false}={}){
    ensureAppointmentOnline();const owner=window.PetatoeReadBatch.captureOwner(),flightKey=`${context.namespace}:${context.key}`;window.PetatoeReadBatch.assertOwner(owner,context.namespace);if(appointmentRefreshes.has(flightKey))return appointmentRefreshes.get(flightKey);
    const operation=(async()=>{
      const assertContext=()=>{window.PetatoeReadBatch.assertOwner(owner,context.namespace);if(context.namespace!==`user:${currentAppointmentUserId()||''}`||context.permissionHash!==appointmentPermissionFingerprint())throw Error(appointmentT('users.error.sessionExpired','Your sign-in session changed; reopen the screen.'));};
      let data,meta,mode='full',changedRows=null;
      if(usesAppointmentManifest(context)){
        try{
          const cached=await readAppointmentDelta(context);assertContext();
          const result=await window.KYUMSyncEngine.syncManifest({entity:'appointments_'+kind,namespace:context.namespace,scopeKey:context.key,kind,cached:cached?.bundle,
            fetchManifest:async digest=>{assertContext();const manifest=await fetchAppointmentManifest(kind,digest);assertContext();return manifest;},
            fetchRows:async (ids,full)=>{assertContext();const rows=await fetcher(full&&kind!=='completion'?null:ids);assertContext();return rows;},
            validateRows:(rows,ids)=>validateAppointmentManifestRows(kind,rows,ids),sortRows:rows=>sortAppointmentManifestRows(kind,rows),
            commit:async bundle=>{assertContext();meta=await persistAppointmentDelta(context,bundle);assertContext();}
          });
          data=result.rows;mode=result.mode;changedRows=result.changedRows;
        }catch(error){
          assertContext();
          if(error?.code==='42501'||error?.status===401||error?.status===403)throw error;
          console.warn('[Appointments] verified delta unavailable, using full refresh:',error);
          data=await fetcher(null);assertContext();
          meta=await persistAppointmentDelta(context,{version:1,rows:data,manifest:null,fullObservedAt:null});
          mode='full-fallback';
        }
      }else if(useDependentReport(context)){
        try{data=await fetchDependentReport(context,fetcher,assertContext);mode='conditional-report';}
        catch(error){assertContext();if(error?.code==='42501'||error?.status===401||error?.status===403||error?.code==='READ_SESSION_CHANGED')throw error;data=await fetcher();mode='full-fallback';}
        assertContext();meta=await persistAppointmentWorkspace(context,data,'supabase');
      }else{data=await fetcher();assertContext();meta=await persistAppointmentWorkspace(context,data,'supabase');}
      assertContext();window.KYUMSyncEngine?.reportSuccess?.('appointments_read');setAppointmentReadStatus(kind,'network',{updatedAt:meta?.updatedAt||Date.now(),recordCount:Array.isArray(data)?data.length:meta?.recordCount??null,syncMode:mode,changedRows},false);
      if(emit)emitAppointmentUpdate(kind,context,data,'network-background');return data;
    })();
    appointmentRefreshes.set(flightKey,operation);try{return await operation;}finally{appointmentRefreshes.delete(flightKey);}
  }
  // Workspace reads must await current server data while online. Keep cache-first only
  // for auxiliary dialog/detail lookups, and preserve explicit callers' force choices.
  const APPOINTMENT_NETWORK_WORKSPACES=new Set(['requests','options','schedule','scheduleTeams','technicianSuggestions','technicians','scheduleDayLocks','execution','executionIdentity','completion','exceptions','operationalReport','summaryReport','historicalMonthlySummary','historicalInvoiceReport','historicalServiceSalesAnalysis']);
  async function appointmentCachedRead({kind,actions,parts=[],fetcher,force=APPOINTMENT_NETWORK_WORKSPACES.has(kind)}){
    const owner=window.PetatoeReadBatch.captureOwner();
    const context=await appointmentContext(kind,actions,parts),cached=await readAppointmentWorkspace(context);for(const [key,entry]of appointmentActiveContexts){if(entry.kind===kind&&key!==context.key)appointmentActiveContexts.delete(key);}appointmentActiveContexts.set(context.key,{kind,actions,parts,context,fetcher});window.PetatoeReadBatch.assertOwner(owner,context.namespace);
    if(cached&&(!force||navigator.onLine===false)){setAppointmentReadStatus(kind,'cache',cached.metadata||null,Boolean(cached.stale));if(navigator.onLine!==false)fetchAndPersistAppointment(kind,context,fetcher,{emit:true}).catch(error=>{console.warn(`[Appointments] ${kind} background refresh skipped:`,error);window.KYUMSyncEngine?.reportFailure?.('appointments_read',error);});return cached.data;}
    if(navigator.onLine===false)throw new Error('لا توجد بيانات محفوظة لهذه الشاشة. افتحها مرة واحدة أثناء الاتصال بالإنترنت.');
    try{const result=await fetchAndPersistAppointment(kind,context,fetcher,{emit:false});window.PetatoeReadBatch.assertOwner(owner,context.namespace);return result;}catch(error){window.PetatoeReadBatch.assertOwner(owner,context.namespace);window.KYUMSyncEngine?.reportFailure?.('appointments_read',error);if((APPOINTMENT_DELTA_KINDS.has(kind)||APPOINTMENT_DEPENDENT_REPORTS.has(kind)||['historicalMonthlySummary','historicalInvoiceReport','historicalServiceSalesAnalysis'].includes(kind))&&context.scope?.role==='super_admin'&&(error?.code==='42501'||error?.status===401||error?.status===403||error?.code==='READ_SESSION_CHANGED'||context.permissionHash!==appointmentPermissionFingerprint()||currentAppointmentProfile()?.role!=='super_admin'))throw error;if(force&&cached){setAppointmentReadStatus(kind,'cache',cached.metadata||null,true);return cached.data}throw error}
  }
  async function invalidateAppointmentCache(){
    const namespace=await appointmentNamespace().catch(()=>null);if(namespace&&window.KYUMSmartCache)await window.KYUMSmartCache.removePrefix(APPOINTMENTS_CACHE_PREFIX,{namespace});
    Object.keys(appointmentReadStatus).forEach(key=>delete appointmentReadStatus[key]);appointmentActiveContexts.clear();
  }
  function appointmentOnlineWrite(fn){return async function(...args){ensureAppointmentOnline();const result=await fn(...args);await invalidateAppointmentCache();return result;};}
  function appointmentOnlineRead(fn){return async function(...args){ensureAppointmentOnline();return fn(...args);};}
  async function refreshActiveAppointmentContexts(){
    if(navigator.onLine===false)return;
    const visible=window.KYUMNavigation?.current?.();
    const entries=[...appointmentActiveContexts.values()].filter(entry=>document.visibilityState!=='hidden'&&entry.actions.some(([screen])=>screen===visible));
    if(!entries.length)return;
    const errors=[];
    await appointmentScopeSnapshot({force:true});
    for(const entry of entries){
      try{
        if(entry.context.namespace!==await appointmentNamespace()){appointmentActiveContexts.delete(entry.context.key);continue;}
        const next=await appointmentContext(entry.kind,entry.actions,entry.parts);
        if(next.key!==entry.context.key){await window.KYUMSmartCache?.remove?.(entry.context.key,{namespace:entry.context.namespace});appointmentActiveContexts.delete(entry.context.key);appointmentActiveContexts.set(next.key,{...entry,context:next});}
        await fetchAndPersistAppointment(entry.kind,next,entry.fetcher,{emit:true});
      }catch(error){errors.push(error);console.warn('[Appointments] context refresh failed:',error);}
    }
    if(errors.length)throw errors[0];
  }
  function completionWorkspaceError(message){const raw=String(message||'').trim();if(!raw.includes('Collected amount cannot exceed appointment total'))return null;const key='appointments.completion.validation.collectionExceedsFinal',translated=window.PetatoeLocalization?.t?.(key);if(translated&&!/^\[.+\]$/.test(translated))return translated;return window.PetatoeLocalization?.effectiveLanguage?.()==='en'?'Unable to save: the collected amount exceeds the final appointment total after the service, price, or discount changes. Review the collected amount before saving.':'تعذر الحفظ: المبلغ المحصل أكبر من الإجمالي النهائي بعد تعديل الخدمات أو الأسعار أو الخصم. راجع قيمة التحصيل قبل الحفظ.'}
  function normalize(row){return {id:row.id,requestNumber:row.request_number,customerOrderNumber:row.customer_order_number||'',customerId:row.customer_id,customerName:row.customer?.customer_name||'',customerPhone:row.customer?.phone||'',customerLocationNotes:row.customer?.location_notes||'',quotationId:row.quotation_id,quotationNumber:row.quotation?.quotation_number||'',representativeId:row.representative_id,representativeName:row.representative?.full_name||'',teamId:row.installation_team_id||'',teamName:row.team?.name||'',scheduledDate:row.scheduled_date||'',scheduledTime:row.scheduled_time||'',timeSlot:row.time_slot||'',status:row.status||'بانتظار المراجعة',priority:row.priority||'عادية',technicianName:row.assigned_technician_name||'',assignmentNotes:row.assignment_notes||'',installationAddress:row.installation_address||'',customerMapUrl:row.customer_map_url||'',neighborhoodId:row.neighborhood_id||'',city:row.customer?.city||'',district:row.customer?.district||'',description:row.description||'',notes:row.notes||'',totalServicesCount:Number(row.total_services_count||0),totalServicesAmount:Number(row.total_services_amount||0),discountType:row.discount_type||'amount',discountValue:Number(row.discount_value??row.discount_amount??0),discountAmount:Number(row.discount_amount||0),taxRate:Number(row.tax_rate??15),taxAmount:Number(row.tax_amount||0),finalAmount:Number(row.final_amount||row.total_services_amount||0),services:row.services||[],animals:row.animals||[],collection:row.collection||null,createdAt:row.created_at||'',updatedAt:row.updated_at||''}}
  async function list(ids=null){requireAction('view');const [data,serviceRows]=await Promise.all([fetchScopedAppointmentPages((from,to)=>db().from('installation_requests').select('*,customer:customers(id,customer_number,customer_name,phone,address,location_notes),quotation:quotations!installation_requests_quotation_id_fkey(id,quotation_number),representative:sales_representatives(id,full_name),team:installation_teams(id,name)').order('created_at',{ascending:false}).order('id').range(from,to),ids,'id'),fetchScopedAppointmentPages((from,to)=>db().from('installation_request_services').select('installation_request_id,quantity,unit_price,line_total,service:installation_service_types(id,name)').range(from,to),ids,'installation_request_id',1000)]);const byRequest=new Map();serviceRows.forEach(x=>{const arr=byRequest.get(x.installation_request_id)||[];arr.push({serviceTypeId:x.service?.id||'',serviceName:x.service?.name||'',quantity:Number(x.quantity||0),unitPrice:Number(x.unit_price||0),lineTotal:Number(x.line_total||0)});byRequest.set(x.installation_request_id,arr)});return data.map(row=>normalize({...row,services:byRequest.get(row.id)||[]}))}
  async function loadInstallationCustomers(){
    const attempts=['id,customer_number,customer_name,phone,address,google_maps_url,neighborhood_id,location_notes','id,customer_number,customer_name,phone,address,google_maps_url,neighborhood_id','id,customer_number,customer_name,phone,address,google_maps_url','id,customer_number,customer_name,phone,address'];
    let lastError=null;
    for(const select of attempts){
      try{const rows=await fetchPaged((from,to)=>db().from('customers').select(select).order('customer_name').range(from,to));return rows.map(row=>({...row,google_maps_url:row.google_maps_url||'',neighborhood_id:row.neighborhood_id||''}));}
      catch(error){lastError=error;const message=String(error?.message||'').toLowerCase();if(!(message.includes('column')||message.includes('schema cache')||message.includes('does not exist')))throw error;}
    }
    throw lastError||new Error('تعذر تحميل بيانات العملاء.');
  }

  async function saveCustomerLocationDefaults(customerId,neighborhoodId,googleMapsUrl='',locationNotes=undefined){
    if(!customerId||!neighborhoodId)return false;
    const {error}=await db().rpc('save_customer_appointment_location_defaults',{
      p_customer_id:customerId,
      p_neighborhood_id:neighborhoodId,
      p_google_maps_url:String(googleMapsUrl||'').trim()||null
    });
    if(error)throw new Error('تعذر حفظ حي العميل: '+error.message);
    if(locationNotes!==undefined){
      const {error:notesError}=await db().rpc('save_customer_appointment_location_notes',{
        p_customer_id:customerId,
        p_location_notes:String(locationNotes||'').trim()||null
      });
      if(notesError)throw new Error('تعذر حفظ ملاحظات الموقع في بيانات العميل: '+notesError.message);
    }
    return true;
  }

  async function customerAppointmentDefaults(customerId){
    if(!customerId)return null;
    const {data,error}=await db().rpc('get_customer_appointment_defaults',{p_customer_id:customerId});
    if(error)throw new Error('تعذر تحميل آخر بيانات العميل: '+error.message);
    const x=data||{};
    return {neighborhoodId:x.neighborhood_id||'',neighborhoodName:x.neighborhood_name||'',customerMapUrl:x.google_maps_url||'',locationNotes:x.location_notes||'',address:x.address||'',quotationId:x.quotation_id||'',notes:x.notes||'',discountType:x.discount_type||'amount',discountValue:Number(x.discount_value??x.discount_amount??0),services:(x.services||[]).map(a=>({serviceTypeId:a.service_type_id||'',serviceName:a.service_name||'',quantity:Number(a.quantity||1),unitPrice:Number(a.unit_price||0)})),animals:(x.animals||[]).map(a=>({petName:a.pet_name||'',petType:a.pet_type||'',breed:a.breed||'',petSize:a.pet_size||'',quantity:Number(a.quantity||1)})),collection:x.collection&&Object.keys(x.collection).length?{amountCollected:Number(x.collection.amount_collected||0),collectionStatus:x.collection.collection_status||'غير محصل',paymentMethod:x.collection.payment_method||'',appointmentStatus:x.collection.appointment_status||'بانتظار المراجعة'}:null};
  }
  async function options(){
    const tasks={
      customers:loadInstallationCustomers(),
      quotations:fetchPaged((from,to)=>db().from('quotations').select('id,quotation_number,customer_order_number,customer_id,status,amount,installation_request_id').eq('status','مقبول').order('quotation_date',{ascending:false}).range(from,to)),
      regions:fetchPaged((from,to)=>db().from('installation_regions').select('id,name,is_active').eq('is_active',true).order('name').range(from,to)),
      cities:fetchPaged((from,to)=>db().from('installation_cities').select('id,region_id,name,is_active').eq('is_active',true).order('name').range(from,to)),
      neighborhoods:fetchPaged((from,to)=>db().from('installation_neighborhoods').select('id,region_id,city_id,name,city,region,is_active').eq('is_active',true).order('name').range(from,to)),
      serviceTypes:fetchPaged((from,to)=>db().from('installation_service_types').select('id,name,default_price').eq('is_active',true).order('name').range(from,to)),
      breeds:fetchPaged((from,to)=>db().from('appointment_pet_breeds').select('id,pet_type,name,is_active').eq('is_active',true).order('pet_type').order('name').range(from,to))
    };
    const keys=Object.keys(tasks);
    const settled=await Promise.allSettled(keys.map(key=>tasks[key]));
    const result={customers:[],quotations:[],regions:[],cities:[],neighborhoods:[],serviceTypes:[],breeds:[],errors:{}};
    settled.forEach((entry,index)=>{
      const key=keys[index];
      if(entry.status==='fulfilled') result[key]=entry.value;
      else result.errors[key]=entry.reason?.message||String(entry.reason||'تعذر تحميل البيانات.');
    });
    return result;
  }
  async function validateNeighborhoodIntegrity(neighborhoodId){
    if(!neighborhoodId)throw new Error('اختر الحي الخاص بالموعد.');
    const {data:neighborhood,error}=await db().from('installation_neighborhoods').select('id,name,is_active').eq('id',neighborhoodId).eq('is_active',true).maybeSingle();
    if(error||!neighborhood)throw new Error('الحي المختار غير موجود أو غير نشط.');
    return {neighborhood};
  }
  function normalizeGoogleMapsUrl(value){const url=String(value||'').trim();if(!url)return '';let parsed;try{parsed=new URL(url)}catch(_){throw new Error('رابط موقع العميل غير صحيح. استخدم رابط مشاركة من Google Maps.')}const host=parsed.hostname.toLowerCase();const valid=(host==='maps.app.goo.gl'||host==='maps.google.com'||host==='www.google.com'||host==='google.com'||host==='goo.gl')&&(host!=='goo.gl'||parsed.pathname.toLowerCase().startsWith('/maps'));if(parsed.protocol!=='https:'||!valid)throw new Error('استخدم رابط Google Maps آمن يبدأ بـ https.');return parsed.toString()}
  async function createRequest(payload){
    requireAction('add','installationRequestNew');
    if(!payload.customerId)throw new Error('اختر العميل.');
    if(payload.quotationId){
      const {data:contract,error:contractError}=await db().from('quotations').select('id,customer_id,status,installation_request_id').eq('id',payload.quotationId).maybeSingle();
      if(contractError)throw new Error('تعذر التحقق من العقد: '+contractError.message);
      if(!contract||String(contract.customer_id)!==String(payload.customerId))throw new Error('العقد لا يخص العميل المحدد.');
      if(contract.status!=='مقبول')throw new Error('لا يمكن إنشاء موعد إلا من عقد مقبول.');
      if(contract.installation_request_id)throw new Error('تم إنشاء موعد لهذا العقد بالفعل.');
    }
    const geo=await validateNeighborhoodIntegrity(payload.neighborhoodId);
    if(!Array.isArray(payload.services)||!payload.services.length)throw new Error('أضف خدمة واحدة على الأقل.');
    const services=payload.services.map(x=>({service_type_id:x.serviceTypeId,quantity:Number(x.quantity),unit_price:Number(x.unitPrice)}));
    if(services.some(x=>!x.service_type_id||!Number.isInteger(x.quantity)||x.quantity<1||!Number.isFinite(x.unit_price)||x.unit_price<0))throw new Error('راجع نوع الخدمة والعدد والسعر في جميع الخدمات.');
    const animals=(payload.animals||[]).map(x=>({pet_name:x.petName||'',pet_type:x.petType||'',breed:x.breed||'',pet_size:x.petSize||'',quantity:Number(x.quantity||1)}));
    const collection={amount_collected:Number(payload.collection?.amountCollected||0),collection_status:payload.collection?.collectionStatus||'غير محصل',payment_method:payload.collection?.paymentMethod||'',appointment_status:payload.collection?.appointmentStatus||'بانتظار المراجعة'};
    const {data,error}=await db().rpc('create_petatoe_appointment',{p_customer_id:payload.customerId,p_contract_id:payload.quotationId||null,p_representative_id:payload.representativeId||null,p_neighborhood_id:geo.neighborhood.id,p_customer_map_url:normalizeGoogleMapsUrl(payload.customerMapUrl)||null,p_notes:payload.notes||null,p_services:services,p_discount_amount:Number(payload.discountAmount||0),p_discount_type:payload.discountType||'amount',p_discount_value:Number(payload.discountValue??payload.discountAmount??0),p_animals:animals,p_collection:collection});
    if(error)throw new Error('تعذر إنشاء الموعد: '+error.message);
    let customerDefaultsError=null;try{await saveCustomerLocationDefaults(payload.customerId,geo.neighborhood.id,normalizeGoogleMapsUrl(payload.customerMapUrl)||'',payload.locationNotes)}catch(error){customerDefaultsError=error;}
    if(customerDefaultsError)console.warn('[Appointments] Customer location defaults were not persisted:',customerDefaultsError.message);
    const created=Array.isArray(data)?data[0]:data;void notifyEvent('installation.request_created',created?.id||null,null,{source:'create_appointment'},created?.id||null);return created;
  }

  async function updateRequest(payload){
    requireAction('edit','installationRequests');
    if(!payload.id)throw new Error('معرّف الموعد مطلوب.');
    if(!payload.customerId)throw new Error('اختر العميل.');
    const geo=await validateNeighborhoodIntegrity(payload.neighborhoodId);
    if(!Array.isArray(payload.services)||!payload.services.length)throw new Error('أضف خدمة واحدة على الأقل.');
    const services=payload.services.map(x=>({service_type_id:x.serviceTypeId,quantity:Number(x.quantity),unit_price:Number(x.unitPrice)}));
    if(services.some(x=>!x.service_type_id||!Number.isInteger(x.quantity)||x.quantity<1||!Number.isFinite(x.unit_price)||x.unit_price<0))throw new Error('راجع نوع الخدمة والعدد والسعر في جميع الخدمات.');
    const animals=(payload.animals||[]).map(x=>({pet_name:x.petName||'',pet_type:x.petType||'',breed:x.breed||'',pet_size:x.petSize||'',quantity:Number(x.quantity||1)}));
    const collection={amount_collected:Number(payload.collection?.amountCollected||0),collection_status:payload.collection?.collectionStatus||'غير محصل',payment_method:payload.collection?.paymentMethod||'',appointment_status:payload.collection?.appointmentStatus||'بانتظار المراجعة'};
    const notificationKey=window.NotificationCenterService?.occurrenceKeyFor?.('appointment-edit',payload)||'updated:'+new Date().toISOString();
    const {data,error}=await db().rpc('update_petatoe_appointment',{p_request_id:payload.id,p_customer_id:payload.customerId,p_contract_id:payload.quotationId||null,p_representative_id:payload.representativeId||null,p_neighborhood_id:geo.neighborhood.id,p_customer_map_url:normalizeGoogleMapsUrl(payload.customerMapUrl)||null,p_notes:payload.notes||null,p_services:services,p_discount_amount:Number(payload.discountAmount||0),p_discount_type:payload.discountType||'amount',p_discount_value:Number(payload.discountValue??payload.discountAmount??0),p_animals:animals,p_collection:collection});
    if(error)throw new Error('تعذر حفظ تعديلات الموعد: '+error.message);
    let customerDefaultsError=null;try{await saveCustomerLocationDefaults(payload.customerId,geo.neighborhood.id,normalizeGoogleMapsUrl(payload.customerMapUrl)||'',payload.locationNotes)}catch(error){customerDefaultsError=error;}
    if(customerDefaultsError)console.warn('[Appointments] Customer location defaults were not persisted:',customerDefaultsError.message);
    const updated=Array.isArray(data)?data[0]:data;
    const requestNumber=updated?.request_number||payload.requestNumber||'';
    window.NotificationCenterService?.releaseOccurrenceKey?.(payload,notificationKey);
    void notifyEvent('installation.request_updated',payload.id,null,{source:'appointment_edit',requestNumber},notificationKey);
    return updated;
  }

  async function updateRequestServices(requestId,services){
    const canRequests=window.CustomerPermissions?.canScreen?.('installationRequests','edit')===true;
    const canSchedule=window.CustomerPermissions?.canScreen?.('installationSchedule','edit')===true;
    if(!canRequests&&!canSchedule)throw new Error('ليس لديك صلاحية تعديل خدمات المواعيد.');
    if(!requestId)throw new Error('معرّف الموعد مطلوب.');
    if(!Array.isArray(services)||!services.length)throw new Error('أضف خدمة واحدة على الأقل.');
    const normalized=services.map(x=>({service_type_id:x.serviceTypeId,quantity:Number(x.quantity),unit_price:Number(x.unitPrice)}));
    if(normalized.some(x=>!x.service_type_id||!Number.isInteger(x.quantity)||x.quantity<1||!Number.isFinite(x.unit_price)||x.unit_price<0))throw new Error('راجع نوع الخدمة والعدد والسعر في جميع الخدمات.');
    const {data:row,error:loadError}=await db().from('installation_requests').select('id,customer_id,quotation_id,representative_id,neighborhood_id,priority,installation_address,customer_order_number,customer_map_url,notes').eq('id',requestId).single();
    if(loadError||!row)throw new Error('تعذر تحميل بيانات الموعد قبل حفظ الخدمات: '+(loadError?.message||'الطلب غير موجود.'));
    const {data,error}=await db().rpc('update_installation_request_with_services',{
      p_request_id:row.id,p_customer_id:row.customer_id,p_quotation_id:row.quotation_id||null,p_representative_id:row.representative_id||null,p_neighborhood_id:row.neighborhood_id,p_priority:row.priority||'عادية',p_installation_address:row.installation_address||null,p_customer_order_number:row.customer_order_number||null,p_customer_map_url:row.customer_map_url||null,p_notes:row.notes||null,p_services:normalized
    });
    if(error)throw new Error('تعذر حفظ خدمات الموعد: '+error.message);
    return Array.isArray(data)?data[0]:data;
  }


  async function requestEditDetail(requestId){
    const canRequests=window.CustomerPermissions?.canScreen?.('installationRequests','view')===true;
    const canSchedule=window.CustomerPermissions?.canScreen?.('installationSchedule','view')===true;
    if(!canRequests&&!canSchedule)throw new Error('ليس لديك صلاحية عرض المواعيد.');
    if(!requestId)throw new Error('معرّف الموعد مطلوب.');
    const [{data:row,error:rowError},{data:serviceRows,error:serviceError},{data:animalRows,error:animalError},{data:collection,error:collectionError}]=await Promise.all([
      db().from('installation_requests').select('*,customer:customers(id,customer_number,customer_name,phone,address,location_notes),quotation:quotations!installation_requests_quotation_id_fkey(id,quotation_number),representative:sales_representatives(id,full_name)').eq('id',requestId).single(),
      db().from('installation_request_services').select('id,service_type_id,quantity,unit_price,line_total,service:installation_service_types(id,name)').eq('installation_request_id',requestId).order('created_at',{ascending:true}),
      db().from('installation_request_animals').select('id,pet_name,pet_type,breed,pet_size,quantity,display_order').eq('installation_request_id',requestId).order('display_order'),
      db().from('installation_request_collection').select('*').eq('installation_request_id',requestId).maybeSingle()
    ]);
    if(rowError||!row)throw new Error('تعذر تحميل بيانات الموعد: '+(rowError?.message||'الموعد غير موجود.'));
    if(serviceError)throw new Error('تعذر تحميل خدمات الموعد: '+serviceError.message);
    if(animalError)throw new Error('تعذر تحميل بيانات الحيوان: '+animalError.message);
    if(collectionError)throw new Error('تعذر تحميل بيانات التحصيل: '+collectionError.message);
    return normalize({...row,services:(serviceRows||[]).map(x=>({id:x.id,serviceTypeId:x.service_type_id||x.service?.id||'',serviceName:x.service?.name||'',name:x.service?.name||'',quantity:Number(x.quantity||0),unitPrice:Number(x.unit_price||0),lineTotal:Number(x.line_total||0)})),animals:(animalRows||[]).map(x=>({id:x.id,petName:x.pet_name||'',petType:x.pet_type||'',breed:x.breed||'',petSize:x.pet_size||'',quantity:Number(x.quantity||1)})),collection:collection?{amountCollected:Number(collection.amount_collected||0),collectionStatus:collection.collection_status||'غير محصل',paymentMethod:collection.payment_method||'',appointmentStatus:collection.appointment_status||row.status||'بانتظار المراجعة',reference:collection.collection_reference||'',invoiceNumber:collection.invoice_number||'',notes:collection.collection_notes||'',collectedAt:collection.collected_at||''}:null});
  }

  async function requestEditOptions(customerId){
    const tasks=[
      fetchPaged((from,to)=>db().from('installation_regions').select('id,name,is_active').eq('is_active',true).order('name').range(from,to)),
      fetchPaged((from,to)=>db().from('installation_cities').select('id,region_id,name,is_active').eq('is_active',true).order('name').range(from,to)),
      fetchPaged((from,to)=>db().from('installation_neighborhoods').select('id,region_id,city_id,name,city,region,is_active').eq('is_active',true).order('name').range(from,to)),
      fetchPaged((from,to)=>db().from('installation_service_types').select('id,name,default_price').eq('is_active',true).order('name').range(from,to)),
      customerId?fetchPaged((from,to)=>db().from('quotations').select('id,quotation_number,customer_order_number,customer_id,status,amount,installation_request_id').eq('customer_id',customerId).eq('status','مقبول').order('quotation_date',{ascending:false}).range(from,to)):Promise.resolve([])
    ];
    const [regions,cities,neighborhoods,serviceTypes,quotations]=await Promise.all(tasks);
    return {regions,cities,neighborhoods,serviceTypes,quotations};
  }

  async function updateRequestContextServices(requestId,payload={}){
    const canRequests=window.CustomerPermissions?.canScreen?.('installationRequests','edit')===true;
    const canSchedule=window.CustomerPermissions?.canScreen?.('installationSchedule','edit')===true;
    if(!canRequests&&!canSchedule)throw new Error('ليس لديك صلاحية تعديل المواعيد.');
    if(!requestId)throw new Error('معرّف الموعد مطلوب.');
    if(!payload.neighborhoodId)throw new Error('اختر الحي الخاص بالموعد.');
    const geo=await validateNeighborhoodIntegrity(payload.neighborhoodId);
    if(!Array.isArray(payload.services)||!payload.services.length)throw new Error('أضف خدمة واحدة على الأقل.');
    const normalized=payload.services.map(x=>({service_type_id:x.serviceTypeId,quantity:Number(x.quantity),unit_price:Number(x.unitPrice)}));
    if(normalized.some(x=>!x.service_type_id||!Number.isInteger(x.quantity)||x.quantity<1||!Number.isFinite(x.unit_price)||x.unit_price<0))throw new Error('راجع نوع الخدمة والعدد والسعر في جميع الخدمات.');
    const {data:row,error:loadError}=await db().from('installation_requests').select('id,customer_id,quotation_id,representative_id,priority,installation_address,notes').eq('id',requestId).single();
    if(loadError||!row)throw new Error('تعذر تحميل بيانات الموعد قبل الحفظ: '+(loadError?.message||'الطلب غير موجود.'));
    const quotationId=payload.quotationId||null;
    if(quotationId){
      const {data:quotation,error:quotationError}=await db().from('quotations').select('id,customer_id,status,installation_request_id').eq('id',quotationId).maybeSingle();
      if(quotationError)throw new Error('تعذر التحقق من العقد: '+quotationError.message);
      if(!quotation||String(quotation.customer_id)!==String(row.customer_id))throw new Error('العقد لا يخص عميل الموعد.');
      if(quotation.status!=='مقبول')throw new Error('لا يمكن ربط الموعد إلا بعقد مقبول.');
      if(quotation.installation_request_id&&String(quotation.installation_request_id)!==String(requestId))throw new Error('العقد مرتبط بموعد آخر بالفعل.');
    }
    const {data,error}=await db().rpc('update_installation_request_with_services',{
      p_request_id:row.id,p_customer_id:row.customer_id,p_quotation_id:quotationId,p_representative_id:row.representative_id||null,p_neighborhood_id:geo.neighborhood.id,p_priority:row.priority||'عادية',p_installation_address:geo.neighborhood.name||row.installation_address||null,p_customer_order_number:String(payload.customerOrderNumber||'').trim()||null,p_customer_map_url:normalizeGoogleMapsUrl(payload.customerMapUrl)||null,p_notes:row.notes||null,p_services:normalized
    });
    if(error)throw new Error('تعذر حفظ بيانات وخدمات الموعد: '+error.message);
    return Array.isArray(data)?data[0]:data;
  }

  // Compatibility entry point retained for callers that still reference `save`, but edits
  // must pass through the canonical appointment RPC. Direct status/schedule writes here
  // previously bypassed the schedule/execution state machine and are intentionally disabled.
  async function save(payload){
    requireAction(payload.id?'edit':'add',payload.id?'installationRequests':'installationRequestNew');
    if(!payload.id)return createRequest(payload);
    return updateRequest(payload);
  }
  async function remove(id){requireAction('delete');const {error}=await db().from('installation_requests').delete().eq('id',id);if(error)throw new Error('تعذر حذف الموعد: '+error.message)}
  async function technicians(){requireAction('view','installationSchedule');const {data,error}=await window.PetatoeReadBatch.all(()=>db().from('installation_technicians').select('*').order('full_name').order('id'));if(error)throw new Error('تعذر تحميل الفنيين: '+error.message);return (data||[]).map(r=>({id:r.id,name:r.full_name,phone:r.phone||'',specialty:r.specialty||'',city:r.city||'',status:r.status||'متاح'}))}
  async function scheduleTeams(){requireAction('view','installationSchedule');const {data,error}=await window.PetatoeReadBatch.all(()=>db().from('installation_teams').select('id,name,status,groomer_name,driver_name,car_name').neq('status','غير نشطة').order('name').order('id'));if(error)throw new Error('تعذر تحميل فرق المواعيد: '+error.message);return (data||[]).map(x=>({...x,groomerName:x.groomer_name||'',driverName:x.driver_name||'',carName:x.car_name||''}))}
  async function technicianNameSuggestions(){requireAction('view','installationSchedule');const {data,error}=await window.PetatoeReadBatch.all(()=>db().from('installation_technician_name_suggestions').select('name').eq('is_active',true).order('name').order('id'));if(error)throw new Error('تعذر تحميل أسماء الفنيين المقترحة: '+error.message);return (data||[]).map(r=>r.name).filter(Boolean)}
  const SCHEDULE_CONTEXT_BATCH_SIZE=75;
  async function scheduleContextRows(table,columns,ids=[]){
    const uniqueIds=[...new Set((ids||[]).filter(Boolean))],rows=[];
    // Keep UUID filters small while retaining every permitted row. Requests
    // within each lookup run sequentially; related lookups retain their existing concurrency.
    for(let start=0;start<uniqueIds.length;start+=SCHEDULE_CONTEXT_BATCH_SIZE){
      const batch=uniqueIds.slice(start,start+SCHEDULE_CONTEXT_BATCH_SIZE);
      const {data,error}=await db().from(table).select(columns).in('id',batch);
      if(error)return {data:null,error};
      rows.push(...(data||[]));
    }
    return {data:rows,error:null};
  }
  async function scheduleContextSnapshot(requestIds=[]){
    const ids=[...new Set((requestIds||[]).filter(Boolean))];
    if(!ids.length)return new Map();
    const {data:requestRows,error:requestError}=await scheduleContextRows('installation_requests','id,neighborhood_id,customer_map_url,customer_order_number,quotation_id,notes,total_services_amount,tax_amount,discount_amount,final_amount,customer:customers(location_notes)',ids);
    if(requestError)throw new Error('تعذر تحميل أحدث بيانات طلبات الجدولة: '+requestError.message);
    const neighborhoodIds=[...new Set((requestRows||[]).map(x=>x.neighborhood_id).filter(Boolean))];
    const quotationIds=[...new Set((requestRows||[]).map(x=>x.quotation_id).filter(Boolean))];
    const [neighborhoodResult,quotationResult]=await Promise.all([
      neighborhoodIds.length?scheduleContextRows('installation_neighborhoods','id,name',neighborhoodIds):Promise.resolve({data:[],error:null}),
      quotationIds.length?scheduleContextRows('quotations','id,quotation_number',quotationIds):Promise.resolve({data:[],error:null})
    ]);
    if(neighborhoodResult.error)throw new Error('تعذر تحميل الأحياء الحالية لطلبات الجدولة: '+neighborhoodResult.error.message);
    if(quotationResult.error)throw new Error('تعذر تحميل عروض السعر الحالية لطلبات الجدولة: '+quotationResult.error.message);
    const neighborhoods=new Map((neighborhoodResult.data||[]).map(x=>[String(x.id),x.name||'']));
    const quotations=new Map((quotationResult.data||[]).map(x=>[String(x.id),x.quotation_number||'']));
    return new Map((requestRows||[]).map(x=>[String(x.id),{
      neighborhoodId:x.neighborhood_id||'',
      neighborhoodName:neighborhoods.get(String(x.neighborhood_id||''))||'',
      customerMapUrl:x.customer_map_url||'',
      customerOrderNumber:x.customer_order_number||'',
      quotationId:x.quotation_id||'',
      quotationNumber:quotations.get(String(x.quotation_id||''))||'',notes:x.notes||'',customerLocationNotes:x.customer?.location_notes||'',
      totalServicesAmount:Number(x.total_services_amount||0),taxAmount:Number(x.tax_amount||0),discountAmount:Number(x.discount_amount||0),finalAmount:Number(x.final_amount||0)
    }]));
  }

  async function scheduleList(ids=null){
    requireAction('view','installationSchedule');
    const [{data,error,status:scheduleStatus},{data:visits,error:visitError},lineResult]=await Promise.all([
      scopedScheduleBase(ids),
      scopedAppointmentBatch(ids,'installation_request_id',()=>db().from('installation_execution_visits').select('id,installation_request_id,visit_no,scheduled_date,scheduled_time,installation_team_id,technician_name,status,team:installation_teams(id,name)').in('status',['بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد','مؤكدة']).order('visit_no').order('id')),
      ids===null?window.PetatoeReadBatch.all(()=>db().from('installation_execution_visit_services').select('visit_id,request_service_id,scheduled_quantity').order('visit_id').order('request_service_id')):Promise.resolve(null)
    ]);
    if(error)throw Object.assign(new Error('تعذر تحميل الرؤية العامة لجدول المواعيد: '+error.message),{code:error.code,status:error.status??scheduleStatus});
    if(visitError&&visitError.code!=='42P01')throw new Error('تعذر تحميل زيارات المواعيد: '+visitError.message);
    const {data:visitLines,error:lineError}=lineResult||await scopedAppointmentBatch((visits||[]).map(v=>v.id),'visit_id',()=>db().from('installation_execution_visit_services').select('visit_id,request_service_id,scheduled_quantity').order('visit_id').order('request_service_id'));
    if(ids!==null&&(visitError||lineError))throw visitError||lineError;
    if(lineError&&lineError.code!=='42P01')throw new Error('تعذر تحميل كميات زيارات المواعيد: '+lineError.message);
    const rawRows=Array.isArray(data)?data:[];
    const scheduleTeamIds=[...new Set([...rawRows.map(r=>r.team_id),...(visits||[]).map(v=>v.installation_team_id)].filter(Boolean))];
    const scheduleHistory=await teamAssignmentHistory(scheduleTeamIds);
    const contextMap=await scheduleContextSnapshot(rawRows.map(r=>r.id));
    const base=rawRows.map(r=>{
      const context=contextMap.get(String(r.id))||{};
      const assignment=teamAssignmentAt(scheduleHistory,r.team_id,r.scheduled_date);
      return {
      id:r.id,scheduleEntryId:r.id,visitId:'',visitNo:0,requestNumber:r.request_number,customerOrderNumber:context.customerOrderNumber??r.customer_order_number??'',customerName:r.customer_name||'',customerPhone:r.customer_phone||'',customerMasked:r.customer_masked===true,representativeId:r.representative_id||'',representativeName:r.representative_name||'',scheduledDate:r.scheduled_date||'',scheduledTime:r.scheduled_time||'',timeSlot:r.time_slot||'',status:r.status||'جديد',priority:r.priority||'عادية',technicianId:r.technician_id||'',technicianName:r.technician_name||assignment?.groomerName||'',technicianStatus:r.technician_status||'',teamId:r.team_id||'',teamName:assignment?.teamName||r.team_name||'',teamAssignmentId:assignment?.id||'',groomerName:r.technician_name||assignment?.groomerName||'',driverName:assignment?.driverName||'',carId:assignment?.carId||'',carName:assignment?.carName||'',plateNumber:assignment?.plateNumber||'',installationAddress:context.neighborhoodName||r.installation_address||'',neighborhoodId:context.neighborhoodId||'',neighborhoodName:context.neighborhoodName||'',customerMapUrl:context.customerMapUrl||'',quotationId:context.quotationId||'',quotationNumber:context.quotationNumber||'',totalServicesCount:Number(r.total_services_count||0),totalServicesAmount:Number(r.total_services_amount||0),taxAmount:Number(context.taxAmount||0),discountAmount:Number(context.discountAmount||0),finalAmount:Number(context.finalAmount||0),grossServicesAmount:Number(context.totalServicesAmount||r.total_services_amount||0)+Number(context.taxAmount||0),services:(Array.isArray(r.services)?r.services:[]).map(x=>({id:x.id||'',name:x.name||'خدمة',quantity:Number(x.quantity||0),unitPrice:Number(x.unit_price||0),lineTotal:Number(x.line_total||0)})),requestNotes:context.notes||'',customerLocationNotes:context.customerLocationNotes||'',assignmentNotes:r.assignment_notes||'',canOperate:r.can_operate===true
      };
    });
    if(visitError||lineError||!(visits||[]).length)return base;
    const byRequest=new Map(base.map(x=>[x.id,x])),lineMap=new Map();
    (visitLines||[]).forEach(x=>{const arr=lineMap.get(x.visit_id)||[];arr.push(x);lineMap.set(x.visit_id,arr)});
    const visitRequestIds=new Set((visits||[]).map(v=>v.installation_request_id));
    const expanded=[];
    for(const row of base){
      if(!visitRequestIds.has(row.id)){expanded.push(row);continue;}
      const own=(visits||[]).filter(v=>v.installation_request_id===row.id);
      own.forEach(v=>{
        const assignment=teamAssignmentAt(scheduleHistory,v.installation_team_id||row.teamId,v.scheduled_date||row.scheduledDate);
        const allocations=new Map((lineMap.get(v.id)||[]).map(x=>[x.request_service_id,Number(x.scheduled_quantity||0)]));
        const services=row.services.map(x=>{const q=allocations.has(x.id)?allocations.get(x.id):0;return {...x,quantity:q,lineTotal:q*Number(x.unitPrice||0)}}).filter(x=>x.quantity>0);
        expanded.push({...row,scheduleEntryId:v.id,visitId:v.id,visitNo:Number(v.visit_no||0),executionNumber:`${row.requestNumber}-${String(Number(v.visit_no||0)).padStart(2,'0')}`,scheduledDate:v.scheduled_date||'',scheduledTime:String(v.scheduled_time||'').slice(0,5),teamId:v.installation_team_id||row.teamId,teamName:assignment?.teamName||v.team?.name||row.teamName,teamAssignmentId:assignment?.id||row.teamAssignmentId||'',groomerName:v.technician_name||assignment?.groomerName||row.groomerName||'',driverName:assignment?.driverName||row.driverName||'',carId:assignment?.carId||row.carId||'',carName:assignment?.carName||row.carName||'',plateNumber:assignment?.plateNumber||row.plateNumber||'',technicianName:v.technician_name||assignment?.groomerName||row.technicianName,status:v.status||row.status,services,totalServicesCount:services.reduce((a,x)=>a+Number(x.quantity||0),0),totalServicesAmount:services.reduce((a,x)=>a+Number(x.lineTotal||0),0)});
      });
    }
    return expanded;
  }

  async function schedulePlan(requestId){
    requireAction('view','installationSchedule');
    const [{data:visits,error},{data:requestServices,error:serviceError},{data:confirmedVisits,error:confirmedVisitError}]=await Promise.all([
      window.PetatoeReadBatch.all(()=>db().from('installation_execution_visits').select('id,visit_no,scheduled_date,scheduled_time,installation_team_id,technician_name,status').eq('installation_request_id',requestId).in('status',['بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد','مؤكدة']).order('visit_no').order('id')),
      window.PetatoeReadBatch.all(()=>db().from('installation_request_services').select('id,quantity,unit_price,line_total,service:installation_service_types(id,name)').eq('installation_request_id',requestId).order('id').order('id')),
      window.PetatoeReadBatch.all(()=>db().from('installation_execution_visits').select('id,visit_no,scheduled_date,scheduled_time,installation_team_id,technician_name,status,completed_at').eq('installation_request_id',requestId).eq('status','مؤكدة').order('visit_no').order('id'))
    ]);
    if(error&&error.code!=='42P01')throw new Error('تعذر تحميل خطة الزيارات: '+error.message);
    if(serviceError)throw new Error('تعذر تحميل خدمات الطلب: '+serviceError.message);
    if(confirmedVisitError&&confirmedVisitError.code!=='42P01')throw new Error('تعذر تحميل سجل التنفيذ المؤكد: '+confirmedVisitError.message);
    const ids=(visits||[]).map(x=>x.id),confirmedIds=(confirmedVisits||[]).map(x=>x.id);let lines=[],confirmedLines=[];
    if(ids.length){const result=await window.PetatoeReadBatch.byIds(ids,batch=>db().from('installation_execution_visit_services').select('visit_id,request_service_id,scheduled_quantity').in('visit_id',batch).order('visit_id').order('request_service_id'));if(result.error&&result.error.code!=='42P01')throw new Error('تعذر تحميل توزيع كميات الزيارات: '+result.error.message);lines=result.data||[];}
    if(confirmedIds.length){const result=await window.PetatoeReadBatch.byIds(confirmedIds,batch=>db().from('installation_execution_visit_services').select('visit_id,request_service_id,scheduled_quantity,executed_quantity').in('visit_id',batch).order('visit_id').order('request_service_id'));if(result.error&&result.error.code!=='42P01')throw new Error('تعذر تحميل الكميات المنفذة المؤكدة: '+result.error.message);confirmedLines=result.data||[];}
    const executedByService=new Map();
    confirmedLines.forEach(x=>executedByService.set(String(x.request_service_id),Number(executedByService.get(String(x.request_service_id))||0)+Number(x.executed_quantity||0)));
    const hasConfirmed=confirmedIds.length>0;
    return {
      hasConfirmedExecution:hasConfirmed,
      services:(requestServices||[]).map(x=>{const original=Number(x.quantity||0),executed=Number(executedByService.get(String(x.id))||0),remaining=hasConfirmed?Math.max(original-executed,0):original;return {id:x.id,name:x.service?.name||'خدمة',quantity:remaining,originalQuantity:original,confirmedExecutedQuantity:executed,unitPrice:Number(x.unit_price||0),lineTotal:remaining*Number(x.unit_price||0)}}).filter(x=>x.quantity>0),
      confirmedVisits:(confirmedVisits||[]).map(v=>({...v,scheduled_time:String(v.scheduled_time||'').slice(0,5),locked:true,lines:confirmedLines.filter(x=>x.visit_id===v.id).map(x=>({requestServiceId:x.request_service_id,quantity:Number(x.executed_quantity||0),scheduledQuantity:Number(x.scheduled_quantity||0)}))})),
      visits:(visits||[]).map(v=>({...v,scheduled_time:String(v.scheduled_time||'').slice(0,5),lines:lines.filter(x=>x.visit_id===v.id).map(x=>({requestServiceId:x.request_service_id,quantity:Number(x.scheduled_quantity||0)}))}))
    };
  }

  async function teamAssignmentForDate(teamId,businessDate){
    requireAnyAppointmentAction([['installationSchedule','view'],['installationSchedule','edit'],['installationRequestNew','add'],['installationRequests','edit']]);
    if(!teamId)return null;
    const {data,error}=await db().rpc('installation_team_assignment_at',{p_team_id:teamId,p_business_date:businessDate||null});
    if(error){
      if(['42883','PGRST202'].includes(String(error.code||''))||/installation_team_assignment_at|schema cache/i.test(String(error.message||'')))throw new Error(appointmentT('appointments.schedule.error.historyMigrationRequired','Run the team assignment history update first.'));
      throw new Error(appointmentT('appointments.schedule.error.assignmentLookupFailed','Unable to resolve team assignment: {error}',{error:error.message}));
    }
    const row=Array.isArray(data)?data[0]:data;
    if(!row)return null;
    return {id:row.assignment_id||'',teamId:row.installation_team_id||teamId,groomerId:row.groomer_employee_id||'',driverId:row.driver_employee_id||'',carId:row.appointment_car_id||'',groomerName:row.groomer_name||'',driverName:row.driver_name||'',carName:row.car_name||'',plateNumber:row.plate_number||'',teamName:row.team_name||'',effectiveFrom:row.effective_from||'',effectiveTo:row.effective_to||''};
  }

  async function assignMultiDay(payload){
    requireAction('edit','installationSchedule');
    if(!payload.id||!Array.isArray(payload.visits)||payload.visits.length<1)throw new Error('أضف موعدًا جديدًا واحدًا على الأقل.');
    const existed=await hasExecutionVisit(payload.id);
    const visits=[];
    for(const source of payload.visits){
      const scheduledDate=source.scheduledDate,teamId=source.teamId;
      if(!scheduledDate||!source.scheduledTime||!teamId)throw new Error(appointmentT('appointments.schedule.error.multiDayIncomplete','Complete date, time and team for every day.'));
      const assignment=await teamAssignmentForDate(teamId,scheduledDate),technicianName=String(assignment?.groomerName||source.technicianName||'').trim();
      const visit={scheduled_date:scheduledDate,scheduled_time:source.scheduledTime,team_id:teamId,technician_name:technicianName,services:(source.services||[]).map(x=>({request_service_id:x.requestServiceId,quantity:Number(x.quantity||0)}))};
      if(!visit.technician_name)throw new Error(appointmentT('appointments.schedule.error.noGroomerVisitDate','No groomer is assigned on the selected visit date.'));
      if(!['12:00','14:00','16:00','18:00','20:00','22:00'].includes(String(visit.scheduled_time).slice(0,5)))throw new Error(appointmentT('appointments.schedule.error.fixedSlotRequired','Every visit must use a fixed PETATOE time slot.'));
      visits.push(visit);
    }
    const {data,error}=await db().rpc('schedule_installation_request_multi_day',{p_request_id:payload.id,p_visits:visits,p_assignment_notes:payload.assignmentNotes||null});
    if(error)throw new Error('تعذر حفظ الجدولة متعددة الأيام: '+error.message);
    void notifyEvent(existed?'installation.rescheduled':'installation.scheduled',payload.id,null,{multiDay:true,visits:visits.length},visits.map(v=>v.scheduled_date+'@'+v.scheduled_time).join('|'));
    return data;
  }

  async function scheduleDayLocks(dateFrom,dateTo){requireAction('view','installationSchedule');const {data,error}=await db().rpc('get_installation_schedule_day_locks',{p_date_from:dateFrom,p_date_to:dateTo});if(error)throw new Error('تعذر تحميل حالة أيام الجدولة: '+error.message);return (data||[]).map(r=>({date:r.schedule_date,isLocked:r.is_locked===true,lockedBy:r.locked_by_name||'',lockedAt:r.locked_at||''}))}
  async function setScheduleDayLock(scheduleDate,isLocked){requireAction('edit','installationSchedule');const {data,error}=await db().rpc('set_installation_schedule_day_lock',{p_schedule_date:scheduleDate,p_is_locked:!!isLocked});if(error)throw new Error('تعذر تحديث حالة يوم الجدولة: '+error.message);return data}
  async function technicianBookedTimes(scheduleDate,technicianName,excludeRequestId,teamId){requireAction('view','installationSchedule');if(!scheduleDate)return [];const tech=String(technicianName||'').trim(),team=String(teamId||'').trim();const calls=[];if(tech)calls.push(db().rpc('get_installation_technician_booked_times',{p_schedule_date:scheduleDate,p_technician_name:tech,p_exclude_request_id:excludeRequestId||null}));if(team)calls.push(db().rpc('get_installation_team_booked_times',{p_schedule_date:scheduleDate,p_team_id:team,p_exclude_request_id:excludeRequestId||null}));if(!calls.length)return [];const results=await Promise.all(calls);const merged=new Map();for(const result of results){if(result.error)throw new Error('تعذر تحميل المواعيد المحجوزة للفرقة/الجرومر: '+result.error.message);for(const r of (result.data||[])){const time=String(r.scheduled_time||'').slice(0,5);if(time&&!merged.has(time))merged.set(time,{time,requestNumber:r.request_number||''});}}return [...merged.values()]}
  async function cancelSchedule(requestId){requireAction('edit','installationSchedule');if(!requestId)throw new Error('معرّف الموعد مطلوب.');const {data,error}=await db().rpc('cancel_installation_request_schedule',{p_request_id:requestId});if(error)throw new Error('تعذر إلغاء جدولة الموعد: '+error.message);void notifyEvent('installation.schedule_cancelled',requestId,null,{source:'schedule_cancel'},'cancel:'+new Date().toISOString().slice(0,16));return data}
  async function assign(payload){
    requireAction('edit','installationSchedule');
    const existed=await hasExecutionVisit(payload.id);
    if(!payload.scheduledDate)throw new Error(appointmentT('appointments.schedule.error.dateRequired','Appointment date is required.'));
    if(!payload.scheduledTime)throw new Error(appointmentT('appointments.schedule.error.timeRequired','Appointment time is required.'));
    if(!['12:00','14:00','16:00','18:00','20:00','22:00'].includes(String(payload.scheduledTime).slice(0,5)))throw new Error(appointmentT('appointments.schedule.error.invalidFixedSlot','Select one of the fixed appointment time slots.'));
    if(!payload.teamId)throw new Error(appointmentT('appointments.schedule.error.teamRequired','Select an appointment team.'));
    const assignment=await teamAssignmentForDate(payload.teamId,payload.scheduledDate);
    const technicianName=String(assignment?.groomerName||payload.technicianName||'').trim();
    if(!technicianName)throw new Error(appointmentT('appointments.schedule.error.noGroomerDate','No groomer is assigned on the selected appointment date.'));
    const normalizedName=technicianName.toLocaleLowerCase('ar').replace(/\s+/g,' ').trim();
    const {error:suggestionError}=await db().from('installation_technician_name_suggestions').upsert({name:technicianName,normalized_name:normalizedName,is_active:true},{onConflict:'normalized_name'});
    if(suggestionError)throw new Error(appointmentT('appointments.schedule.error.suggestionSave','Unable to save technician suggestion: {error}',{error:suggestionError.message}));
    const [{data:locked,error:lockError},{data:booked,error:bookedError}]=await Promise.all([
      db().rpc('is_installation_schedule_day_locked',{p_schedule_date:payload.scheduledDate}),
      db().rpc('get_installation_technician_booked_times',{p_schedule_date:payload.scheduledDate,p_technician_name:technicianName,p_exclude_request_id:payload.id||null})
    ]);
    if(lockError)throw new Error(appointmentT('appointments.schedule.error.dayLockCheck','Unable to check scheduling day: {error}',{error:lockError.message}));
    if(locked===true)throw new Error(appointmentT('appointments.schedule.error.dayLocked','This day is closed. Open it before scheduling.'));
    if(bookedError)throw new Error(appointmentT('appointments.schedule.error.bookedCheck','Unable to check groomer booking: {error}',{error:bookedError.message}));
    if((booked||[]).some(x=>String(x.scheduled_time||'').slice(0,5)===String(payload.scheduledTime).slice(0,5)))throw new Error(appointmentT('appointments.schedule.error.slotBooked','This time slot is already booked for the selected groomer.'));
    const {error}=await db().rpc('schedule_installation_request_visit',{p_request_id:payload.id,p_scheduled_date:payload.scheduledDate,p_scheduled_time:payload.scheduledTime,p_team_id:payload.teamId,p_technician_name:technicianName,p_assignment_notes:payload.assignmentNotes||null});
    if(error)throw new Error(appointmentT('appointments.schedule.error.assignmentSave','Unable to save scheduling and assignment: {error}',{error:error.message}));
    void notifyEvent(existed?'installation.rescheduled':'installation.scheduled',payload.id,null,{scheduledDate:payload.scheduledDate,scheduledTime:payload.scheduledTime,teamId:payload.teamId},payload.scheduledDate+'@'+payload.scheduledTime);
  }
  async function saveTechnician(payload){requireAction(payload.id?'edit':'add','installationSchedule');const record={full_name:payload.name,phone:payload.phone||null,specialty:payload.specialty||null,city:payload.city||null,status:payload.status||'متاح'};let q=payload.id?db().from('installation_technicians').update(record).eq('id',payload.id):db().from('installation_technicians').insert(record);const {error}=await q;if(error)throw new Error('تعذر حفظ بيانات الفني: '+error.message)}
  async function removeTechnician(id){requireAction('delete','installationSchedule');const {error}=await db().from('installation_technicians').delete().eq('id',id);if(error)throw new Error('تعذر حذف الفني: '+error.message)}

  async function executionWorkspace(ids=null){
    requireAction('view','installationExecution');
    const [requestResult,visitResult,anyVisitResult,fullLineResult]=await Promise.all([
      scopedAppointmentBatch(ids,'id',()=>db().from('installation_requests').select('*,customer:customers(id,customer_name,phone,location_notes),team:installation_teams(id,name,status,groomer_name,driver_name),representative:sales_representatives(id,full_name),services:installation_request_services(id,service_type_id,quantity,unit_price,line_total,service_type:installation_service_types(id,name,service_code)),collection:installation_request_collection(amount_collected,collection_status,payment_method,collection_reference,collection_notes,collected_at)').or('installation_team_id.not.is.null,assigned_technician_name.not.is.null').order('scheduled_date',{ascending:true,nullsFirst:false}).order('scheduled_time',{ascending:true,nullsFirst:false}).order('id')),
      scopedAppointmentBatch(ids,'installation_request_id',()=>db().from('installation_execution_visits').select('id,installation_request_id,visit_no,scheduled_date,scheduled_time,installation_team_id,technician_name,status,selected_for_execution_at,selected_for_execution_by,on_route_at,map_opened_at,arrived_at,started_at,collection_at,completed_at,execution_notes,updated_at,team:installation_teams(id,name,groomer_name,driver_name)').in('status',['مجدولة','قيد التنفيذ','بانتظار التأكيد']).order('scheduled_date',{ascending:true}).order('scheduled_time',{ascending:true}).order('id')),
      scopedAppointmentBatch(ids,'installation_request_id',()=>db().from('installation_execution_visits').select('id,installation_request_id,scheduled_date,installation_team_id,status').order('id')),
      ids===null?window.PetatoeReadBatch.all(()=>db().from('installation_execution_visit_services').select('visit_id,request_service_id,scheduled_quantity').order('visit_id').order('request_service_id')):Promise.resolve(null)
    ]);
    if(requestResult.error)throw new Error('تعذر تحميل مهام التنفيذ: '+requestResult.error.message);
    if(visitResult.error&&visitResult.error.code!=='42P01')throw new Error('تعذر تحميل زيارات التنفيذ: '+visitResult.error.message);
    if(anyVisitResult.error&&anyVisitResult.error.code!=='42P01')throw new Error('تعذر التحقق من سجل زيارات التنفيذ: '+anyVisitResult.error.message);
    const lineResult=fullLineResult||await scopedAppointmentBatch((anyVisitResult.data||[]).map(v=>v.id),'visit_id',()=>db().from('installation_execution_visit_services').select('visit_id,request_service_id,scheduled_quantity').order('visit_id').order('request_service_id'));
    if(ids!==null&&(visitResult.error||anyVisitResult.error||lineResult.error))throw visitResult.error||anyVisitResult.error||lineResult.error;
    if(lineResult.error&&lineResult.error.code!=='42P01')throw new Error('تعذر تحميل خدمات زيارات التنفيذ: '+lineResult.error.message);
    const requests=requestResult.data||[],visits=visitResult.data||[],allVisitRefs=anyVisitResult.data||[],visitLines=lineResult.data||[];
    const executionTeamIds=[...new Set([...requests.map(r=>r.installation_team_id),...visits.map(v=>v.installation_team_id)].filter(Boolean))];
    const executionHistory=await teamAssignmentHistory(executionTeamIds);
    const executionNeighborhoodIds=[...new Set(requests.map(r=>r.neighborhood_id).filter(Boolean))];
    const neighborhoodResult=executionNeighborhoodIds.length?await window.PetatoeReadBatch.byIds(executionNeighborhoodIds,batch=>db().from('installation_neighborhoods').select('id,name').in('id',batch).order('id')):{data:[],error:null};
    if(neighborhoodResult.error)throw new Error('تعذر تحميل ترجمة أحياء التنفيذ: '+neighborhoodResult.error.message);
    const executionNeighborhoods=new Map((neighborhoodResult.data||[]).map(n=>[String(n.id),{name:n.name||''}]));
    const requestsWithAnyVisit=new Set(allVisitRefs.map(v=>String(v.installation_request_id||'')).filter(Boolean));
    const lineMap=new Map();
    visitLines.forEach(x=>{const a=lineMap.get(x.visit_id)||[];a.push(x);lineMap.set(x.visit_id,a)});
    // P5.13.8.6: canonical execution-group financial allocation recovery.
    // Only live/confirmed execution visits participate in financial allocation. Historical
    // cancelled/replaced visits must never duplicate service value. If visit-service data
    // is over-allocated, normalize shares against the allocated subtotal so the execution
    // groups can never exceed the request's canonical final_amount.
    const requestById=new Map(requests.map(r=>[String(r.id),r]));
    const allFinancialGroups=new Map();
    const financialVisitStatuses=new Set(['مجدولة','قيد التنفيذ','بانتظار التأكيد','مؤكدة']);
    const financialVisitRefs=allVisitRefs.filter(v=>financialVisitStatuses.has(String(v.status||'').trim()));
    financialVisitRefs.forEach(v=>{
      const requestId=String(v.installation_request_id||'');
      const request=requestById.get(requestId);
      if(!request)return;
      const prices=new Map((request.services||[]).map(s=>[String(s.id),Number(s.unit_price||0)]));
      const subtotal=(lineMap.get(v.id)||[]).reduce((sum,line)=>sum+(Number(line.scheduled_quantity||0)*Number(prices.get(String(line.request_service_id))||0)),0);
      const key=[requestId,String(v.installation_team_id||''),String(v.scheduled_date||'')].join('|');
      const current=allFinancialGroups.get(key)||{requestId,key,subtotal:0,date:String(v.scheduled_date||''),teamId:String(v.installation_team_id||'')};
      current.subtotal+=subtotal;
      allFinancialGroups.set(key,current);
    });
    const financialAllocationByGroup=new Map();
    const financialGroupsByRequest=new Map();
    allFinancialGroups.forEach(group=>{const arr=financialGroupsByRequest.get(group.requestId)||[];arr.push(group);financialGroupsByRequest.set(group.requestId,arr)});
    financialGroupsByRequest.forEach((groups,requestId)=>{
      const request=requestById.get(requestId);if(!request)return;
      const requestSubtotal=Math.max(0,Number(request.total_services_amount||0));
      const requestTax=Math.max(0,Number(request.tax_amount||0));
      const requestDiscount=Math.max(0,Number(request.discount_amount||0));
      const requestFinal=Math.max(0,Number(request.final_amount||0));
      const allocatedSubtotal=groups.reduce((sum,g)=>sum+Math.max(0,Number(g.subtotal||0)),0);
      if(requestSubtotal<=0||allocatedSubtotal<=0)return;
      const fullyAllocated=Math.abs(allocatedSubtotal-requestSubtotal)<=0.01;
      const overAllocated=allocatedSubtotal>requestSubtotal+0.01;
      const allocationBase=overAllocated?allocatedSubtotal:requestSubtotal;
      groups.sort((a,b)=>String(a.date).localeCompare(String(b.date))||String(a.teamId).localeCompare(String(b.teamId))||String(a.key).localeCompare(String(b.key)));
      let taxUsed=0,discountUsed=0,finalUsed=0;
      groups.forEach((g,index)=>{
        const share=Math.max(0,Number(g.subtotal||0))/allocationBase;
        const last=(fullyAllocated||overAllocated)&&index===groups.length-1;
        const tax=last?Math.max(0,Math.round((requestTax-taxUsed)*100)/100):Math.max(0,Math.round(requestTax*share*100)/100);
        const discount=last?Math.max(0,Math.round((requestDiscount-discountUsed)*100)/100):Math.max(0,Math.round(requestDiscount*share*100)/100);
        const finalAmount=last?Math.max(0,Math.round((requestFinal-finalUsed)*100)/100):Math.max(0,Math.round(requestFinal*share*100)/100);
        taxUsed+=tax;discountUsed+=discount;finalUsed+=finalAmount;
        financialAllocationByGroup.set(g.key,{subtotal:Math.round(Number(g.subtotal||0)*100)/100,taxAmount:tax,discountAmount:discount,finalAmount});
      });
    });
    const visitsByRequest=new Map();
    visits.forEach(v=>{const a=visitsByRequest.get(v.installation_request_id)||[];a.push(v);visitsByRequest.set(v.installation_request_id,a)});
    const normalizeRequest=(r)=>{
      const assignment=teamAssignmentAt(executionHistory,r.installation_team_id,r.scheduled_date);
      return {
      id:r.id,requestNumber:r.request_number,customerName:r.customer?.customer_name||'',customerPhone:r.customer?.phone||'',customerLocationNotes:r.customer?.location_notes||'',representativeId:r.representative_id||'',representativeName:r.representative?.full_name||'',scheduledDate:r.scheduled_date||'',scheduledTime:String(r.scheduled_time||'').slice(0,5),status:r.status||'مسند',priority:r.priority||'عادية',technicianName:r.assigned_technician_name||assignment?.groomerName||'',teamId:r.installation_team_id||'',teamName:assignment?.teamName||r.team?.name||'',teamAssignmentId:assignment?.id||'',groomerName:r.assigned_technician_name||assignment?.groomerName||r.team?.groomer_name||'',driverName:assignment?.driverName||r.team?.driver_name||'',carId:assignment?.carId||'',carName:assignment?.carName||'',plateNumber:assignment?.plateNumber||'',installationAddress:r.installation_address||'',neighborhoodId:r.neighborhood_id||'',neighborhoodName:executionNeighborhoods.get(String(r.neighborhood_id||''))?.name||r.installation_address||'',customerMapUrl:r.customer_map_url||'',assignmentNotes:r.assignment_notes||'',requestNotes:r.notes||'',displayNotes:r.assignment_notes||r.notes||'',executionNotes:r.execution_notes||'',selectedForExecutionAt:r.selected_for_execution_at||'',selectedForExecutionBy:r.selected_for_execution_by||'',isCurrentUserSelection:false,mapOpenedAt:r.map_opened_at||'',onRouteAt:r.on_route_at||'',arrivedAt:r.arrived_at||'',startedAt:r.started_at||'',collectionAt:r.collection_at||'',completedAt:r.completed_at||'',collection:{amountCollected:Number(r.collection?.amount_collected||0),collectionStatus:r.collection?.collection_status||'غير محصل',paymentMethod:r.collection?.payment_method||'',reference:r.collection?.collection_reference||'',notes:r.collection?.collection_notes||'',collectedAt:r.collection?.collected_at||''},totalServicesCount:Number(r.total_services_count||0),totalServicesAmount:Number(r.total_services_amount||0),taxRate:Number(r.tax_rate??15),taxAmount:Number(r.tax_amount||0),discountAmount:Number(r.discount_amount||0),finalAmount:Number(r.final_amount||0),requestFinalAmount:Number(r.final_amount||0),requestAmountCollected:Number(r.collection?.amount_collected||0),grossServicesAmount:Number(r.total_services_amount||0)+Number(r.tax_amount||0),updatedAt:r.updated_at||'',executionBaseUpdatedAt:r.updated_at||'',services:(r.services||[]).map(x=>({id:x.id,serviceTypeId:x.service_type_id||x.service_type?.id||'',serviceCode:x.service_type?.service_code||'',name:x.service_type?.name||'خدمة',quantity:Number(x.quantity||0),unitPrice:Number(x.unit_price||0),lineTotal:Number(x.line_total||0)}))
    };};
    const output=[];
    requests.forEach(r=>{
      const base=normalizeRequest(r),own=visitsByRequest.get(r.id)||[];
      if(!own.length){
        // Legacy fallback is allowed only for requests that truly have no execution visits at all.
        // If historical visits exist but none are active (for example all are confirmed/completed),
        // the request must stay out of the execution workspace and must never reappear as a new task.
        if(requestsWithAnyVisit.has(String(r.id)))return;
        output.push({...base,visitSyncMissing:true,selectedForExecutionAt:'',selectedForExecutionBy:'',isCurrentUserSelection:false,mapOpenedAt:'',onRouteAt:'',arrivedAt:'',startedAt:'',collectionAt:'',completedAt:'',status:['ملغي'].includes(String(base.status||'').trim())?base.status:'مسند'});return;
      }
      own.forEach(v=>{
        const assignment=teamAssignmentAt(executionHistory,v.installation_team_id||base.teamId,v.scheduled_date||base.scheduledDate);
        const allocations=new Map((lineMap.get(v.id)||[]).map(x=>[x.request_service_id,Number(x.scheduled_quantity||0)]));
        const allocated=base.services.map(x=>{const quantity=allocations.has(x.id)?allocations.get(x.id):0;return {...x,quantity,lineTotal:quantity*Number(x.unitPrice||0)}}).filter(x=>x.quantity>0);
        const services=allocated.length?allocated:base.services;
        output.push({...base,scheduleEntryId:v.id,visitId:v.id,visitNo:Number(v.visit_no||0),executionNumber:`${base.requestNumber}-${String(Number(v.visit_no||0)).padStart(2,'0')}`,scheduledDate:v.scheduled_date||base.scheduledDate,scheduledTime:String(v.scheduled_time||base.scheduledTime||'').slice(0,5),teamId:v.installation_team_id||base.teamId,teamName:assignment?.teamName||v.team?.name||base.teamName,teamAssignmentId:assignment?.id||base.teamAssignmentId||'',groomerName:v.technician_name||assignment?.groomerName||v.team?.groomer_name||base.groomerName||base.technicianName,driverName:assignment?.driverName||v.team?.driver_name||base.driverName,carId:assignment?.carId||base.carId||'',carName:assignment?.carName||base.carName||'',plateNumber:assignment?.plateNumber||base.plateNumber||'',technicianName:v.technician_name||assignment?.groomerName||base.technicianName,visitStatus:v.status||'',status:v.completed_at?'مكتمل':(v.started_at?'قيد التنفيذ':(v.arrived_at?'وصل إلى العميل':(v.on_route_at?'في الطريق':'مسند'))),selectedForExecutionAt:v.selected_for_execution_at||'',selectedForExecutionBy:v.selected_for_execution_by||'',isCurrentUserSelection:Boolean(v.selected_for_execution_at)&&!v.completed_at&&['مجدولة','قيد التنفيذ'].includes(String(v.status||'')),onRouteAt:v.on_route_at||'',mapOpenedAt:v.map_opened_at||'',arrivedAt:v.arrived_at||'',startedAt:v.started_at||'',collectionAt:v.collection_at||'',completedAt:v.completed_at||'',executionNotes:v.execution_notes||'',executionUpdatedAt:v.updated_at||'',executionBaseUpdatedAt:v.updated_at||'',services,totalServicesCount:services.reduce((a,x)=>a+Number(x.quantity||0),0),totalServicesAmount:services.reduce((a,x)=>a+Number(x.lineTotal||0),0)});
      });
    });
    // P5.11.4.10.2: same request + same team + same local date executes as one workflow.
    const grouped=new Map();
    for(const item of output){
      if(!item.visitId){grouped.set(`legacy:${item.id}`,item);continue;}
      const key=[item.id,item.teamId||'',item.scheduledDate||''].join('|');
      const existing=grouped.get(key);
      if(!existing){grouped.set(key,{...item,groupVisitIds:[item.visitId],groupExecutionUpdatedAts:[item.executionUpdatedAt||item.executionBaseUpdatedAt].filter(Boolean),slotTimes:[item.scheduledTime],services:(item.services||[]).map(x=>({...x}))});continue;}
      existing.groupVisitIds.push(item.visitId);
      if(item.executionUpdatedAt||item.executionBaseUpdatedAt)existing.groupExecutionUpdatedAts.push(item.executionUpdatedAt||item.executionBaseUpdatedAt);
      existing.slotTimes.push(item.scheduledTime);
      existing.visitNo=Math.min(Number(existing.visitNo||999999),Number(item.visitNo||999999));
      existing.executionNumber=`${existing.requestNumber}-${String(Number(existing.visitNo||0)).padStart(2,'0')}`;
      existing.isCurrentUserSelection=existing.isCurrentUserSelection||item.isCurrentUserSelection;
      existing.selectedForExecutionAt=existing.selectedForExecutionAt||item.selectedForExecutionAt;
      existing.selectedForExecutionBy=existing.selectedForExecutionBy||item.selectedForExecutionBy;
      existing.onRouteAt=existing.onRouteAt||item.onRouteAt; existing.mapOpenedAt=existing.mapOpenedAt||item.mapOpenedAt; existing.arrivedAt=existing.arrivedAt||item.arrivedAt; existing.startedAt=existing.startedAt||item.startedAt; existing.collectionAt=existing.collectionAt||item.collectionAt; existing.completedAt=existing.completedAt||item.completedAt;
      const byService=new Map((existing.services||[]).map(x=>[String(x.id),x]));
      for(const svc of (item.services||[])){const k=String(svc.id);if(byService.has(k)){const x=byService.get(k);x.quantity=Number(x.quantity||0)+Number(svc.quantity||0);x.lineTotal=Number(x.lineTotal||0)+Number(svc.lineTotal||0);}else{const x={...svc};existing.services.push(x);byService.set(k,x);}}
      existing.totalServicesCount=(existing.services||[]).reduce((a,x)=>a+Number(x.quantity||0),0);
      existing.totalServicesAmount=(existing.services||[]).reduce((a,x)=>a+Number(x.lineTotal||0),0);
    }
    return [...grouped.values()].map(x=>{
      if(Array.isArray(x.groupExecutionUpdatedAts)){x.executionBaseUpdatedAt=x.groupExecutionUpdatedAts.filter(Boolean).sort().slice(-1)[0]||x.executionBaseUpdatedAt||x.updatedAt||'';delete x.groupExecutionUpdatedAts;}
      if(Array.isArray(x.slotTimes)){x.slotTimes=[...new Set(x.slotTimes.filter(Boolean))].sort();x.scheduledTime=x.slotTimes[0]||x.scheduledTime;x.executionSlotLabel=x.slotTimes.length>1?`${x.slotTimes[0]} - ${x.slotTimes[x.slotTimes.length-1]} (${x.slotTimes.length} مواعيد)`:x.scheduledTime;}
      if(x.visitId){
        const financialKey=[String(x.id||''),String(x.teamId||''),String(x.scheduledDate||'')].join('|');
        const allocation=financialAllocationByGroup.get(financialKey);
        if(allocation){
          x.totalServicesAmount=allocation.subtotal;
          x.taxAmount=allocation.taxAmount;
          x.discountAmount=allocation.discountAmount;
          x.finalAmount=allocation.finalAmount;
          x.grossServicesAmount=Math.round((allocation.subtotal+allocation.taxAmount)*100)/100;
          x.executionFinancialScope='group';
        }
      }
      return x;
    });
  }
  async function executionIdentity(){
    requireAction('view','installationExecution');
    const profile=window.CustomerAuth?.getState?.().profile||{};
    const role=String(profile.role||'').trim();
    const [{data:binding,error:bindingError},{data:scope,error:scopeError}]=await Promise.all([
      db().from('installation_user_technician_bindings').select('installation_team_id,technician_name,team:installation_teams(id,name)').maybeSingle(),
      db().from('installation_data_access_profiles').select('access_mode').maybeSingle()
    ]);
    if(bindingError&&bindingError.code!=='PGRST116')throw new Error('تعذر تحميل هوية الجرومر / السائق: '+bindingError.message);
    if(scopeError&&scopeError.code!=='PGRST116'&&scopeError.code!=='42P01')throw new Error('تعذر تحميل نطاق تنفيذ المواعيد: '+scopeError.message);
    const accessMode=role==='super_admin'?'all':String(scope?.access_mode||'own').trim().toLowerCase();
    const isTechnicianRole=role==='viewer';
    const technicianName=String(binding?.technician_name||'').trim();
    const teamId=String(binding?.installation_team_id||'').trim();
    const lockIdentity=Boolean(isTechnicianRole&&accessMode==='own'&&teamId);
    return {
      role,
      accessMode,
      lockIdentity,
      teamId,
      teamName:binding?.team?.name||'',
      technicianName,
      canEdit:Boolean(window.CustomerPermissions?.canAction?.('installationExecution','edit')),canReturnToSchedule:['super_admin','sales_manager'].includes(role),
      canObserveInProgress:['super_admin','customer_service','sales_manager','sales_supervisor','sales_representative','viewer'].includes(role)
    };
  }
  function executionTransitionForStatus(nextStatus){
    return {'في الطريق':'on_route','وصل إلى العميل':'arrived','قيد التنفيذ':'start'}[String(nextStatus||'').trim()]||'';
  }
  function executionTransitionTarget(rowOrPayload={}){
    return `${String(rowOrPayload.id||rowOrPayload.requestId||'')}:${String(rowOrPayload.visitId||'legacy')}`;
  }
  function executionRowMatches(row,requestId,visitId){
    if(String(row?.id||'')!==String(requestId||''))return false;
    if(!visitId)return !row?.visitId;
    return String(row?.visitId||'')===String(visitId)||(Array.isArray(row?.groupVisitIds)&&row.groupVisitIds.map(String).includes(String(visitId)));
  }
  function executionTransitionAlreadyApplied(row,transition){
    if(!row)return false;
    return transition==='select'?Boolean(row.selectedForExecutionAt):
      transition==='on_route'?Boolean(row.onRouteAt):
      transition==='map_opened'?Boolean(row.mapOpenedAt):
      transition==='arrived'?Boolean(row.arrivedAt):
      transition==='start'?Boolean(row.startedAt):false;
  }
  function executionTransitionPrerequisite(row,transition){
    if(!row)return 'تعذر العثور على الموعد في بيانات التنفيذ المحفوظة.';
    if(row.completedAt||['مكتمل','ملغي','بانتظار التأكيد'].includes(String(row.status||'').trim()))return 'حالة الموعد الحالية لا تسمح بمتابعة التنفيذ دون اتصال.';
    if(transition==='select')return '';
    if(!row.selectedForExecutionAt)return 'اختر الموعد للتنفيذ أولًا.';
    if(transition==='on_route')return '';
    if(transition==='map_opened'&&!row.onRouteAt)return 'ابدأ التحرك أولًا قبل فتح موقع العميل.';
    if(transition==='arrived'&&(!row.onRouteAt||!row.mapOpenedAt))return 'يجب تنفيذ التحرك وفتح الموقع قبل تسجيل الوصول.';
    if(transition==='start'&&(!row.onRouteAt||!row.mapOpenedAt||!row.arrivedAt))return 'يجب تسجيل الوصول قبل بدء التنفيذ.';
    return '';
  }
  function executionOperationTimestamp(operation){
    try{return new Date(Number(operation?.createdAt||Date.now())).toISOString()}catch(_){return new Date().toISOString()}
  }
  function applyExecutionOperation(row,operation){
    const payload=operation?.payload||{},transition=String(payload.transition||''),stamp=executionOperationTimestamp(operation),next={...row};
    const pending=new Set(Array.isArray(next.offlinePendingTransitions)?next.offlinePendingTransitions:[]);
    pending.add(transition);next.offlinePendingTransitions=[...pending];next.offlinePendingSync=true;
    if(transition==='select'){
      next.selectedForExecutionAt=next.selectedForExecutionAt||stamp;next.selectedForExecutionBy=currentAppointmentUserId()||next.selectedForExecutionBy||'';next.isCurrentUserSelection=true;
    }else{
      next.selectedForExecutionAt=next.selectedForExecutionAt||stamp;next.isCurrentUserSelection=true;
      if(transition==='on_route'){next.onRouteAt=next.onRouteAt||stamp;next.status='في الطريق';next.visitStatus=next.visitStatus||'قيد التنفيذ';}
      if(transition==='map_opened')next.mapOpenedAt=next.mapOpenedAt||stamp;
      if(transition==='arrived'){next.arrivedAt=next.arrivedAt||stamp;next.status='وصل إلى العميل';next.visitStatus='قيد التنفيذ';}
      if(transition==='start'){next.startedAt=next.startedAt||stamp;next.status='قيد التنفيذ';next.visitStatus='قيد التنفيذ';}
      if(payload.notes&&transition!=='map_opened')next.executionNotes=String(payload.notes);
    }
    return next;
  }
  async function executionQueueOperations(namespace,{includeBlocking=true}={}){
    if(!window.KYUMOfflineQueue?.list)return [];
    const statuses=includeBlocking?['pending','retry','processing','failed','conflict']:['pending','retry','processing'];
    const rows=await window.KYUMOfflineQueue.list({namespace,statuses}).catch(()=>[]);
    return (rows||[]).filter(row=>row.entity===EXECUTION_QUEUE_ENTITY).sort((a,b)=>Number(a.createdAt||0)-Number(b.createdAt||0));
  }
  function applyPendingExecutionOperations(rows,operations){
    const active=(operations||[]).filter(op=>['pending','retry','processing'].includes(op.status));
    if(!active.length)return rows;
    return (rows||[]).map(source=>{
      let row={...source};
      for(const operation of active){
        const payload=operation.payload||{};
        if(executionRowMatches(row,payload.requestId,payload.visitId))row=applyExecutionOperation(row,operation);
      }
      return row;
    });
  }
  function executionQueueCycleToken(row){
    if(row?.visitId)return `visit:${row.visitId}`;
    return `legacy:${String(row?.id||'')}:${String(row?.scheduledDate||'')}:${String(row?.scheduledTime||'')}:${String(row?.teamId||'')}:${String(row?.executionBaseUpdatedAt||row?.updatedAt||'')}`;
  }
  function executionOperationKey(namespace,row,transition){
    const seed={namespace,target:executionTransitionTarget(row),cycle:executionQueueCycleToken(row),transition};
    const hash=window.KYUMSmartCache?.hashValue?.(seed)||appointmentToken(Object.values(seed));
    return `appointments:execution:${hash}:${transition}`;
  }
  function executionConflictError(message,details={}){
    if(window.KYUMOfflineQueue?.ConflictError)return new window.KYUMOfflineQueue.ConflictError(message,details);
    const error=new Error(message);error.code='OFFLINE_CONFLICT';error.details=details;return error;
  }
  function executionBlockingOperation(operations,row,transition){
    const target=executionTransitionTarget(row),targetIndex=EXECUTION_TRANSITION_ORDER[transition]??99;
    return (operations||[]).find(op=>{
      if(!['failed','conflict'].includes(op.status))return false;
      const payload=op.payload||{};if(executionTransitionTarget({requestId:payload.requestId,visitId:payload.visitId})!==target)return false;
      return (EXECUTION_TRANSITION_ORDER[payload.transition]??99)<=targetIndex;
    })||null;
  }
  function executionPredecessorOperation(operations,row,transition){
    const target=executionTransitionTarget(row),targetIndex=EXECUTION_TRANSITION_ORDER[transition]??99;
    return (operations||[]).filter(op=>{
      if(!['pending','retry','processing'].includes(op.status))return false;
      const payload=op.payload||{};if(executionTransitionTarget({requestId:payload.requestId,visitId:payload.visitId})!==target)return false;
      return (EXECUTION_TRANSITION_ORDER[payload.transition]??99)<targetIndex;
    }).sort((a,b)=>(EXECUTION_TRANSITION_ORDER[a.payload?.transition]??-1)-(EXECUTION_TRANSITION_ORDER[b.payload?.transition]??-1)||Number(a.createdAt||0)-Number(b.createdAt||0)).slice(-1)[0]||null;
  }
  async function executionMutationSnapshot(requestId,visitId){
    const context=await appointmentContext('execution',[['installationExecution','view']],['workspace']);
    let cached=await readAppointmentWorkspace(context),baseRows=cached?.data;
    if(!baseRows){
      if(navigator.onLine===false)throw new Error('لا توجد 