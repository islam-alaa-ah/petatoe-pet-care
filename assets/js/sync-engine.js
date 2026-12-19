// KYUM Phase M13.13 — Connectivity-resilient Enterprise Delta Sync Engine
(function () {
  "use strict";

  const STATE_PREFIX = "kyum:delta-sync:v1";
  const FULL_RECONCILE_MS = 6 * 60 * 60 * 1000;
  const CURSOR_OVERLAP_MS = 5000;
  const FOREGROUND_MIN_INTERVAL_MS = 30 * 1000;
  const tasks = new Map();
  const inFlight = new Map();
  const retryTimers = new Map();
  const lastForegroundRunAt = new Map();
  const retryFailures = new Map();
  const MAX_AUTOMATIC_RETRIES = 4;
  const taskFlights = new Map();
  const taskStatus = new Map();
  let lifecycleOwner = null;
  let lifecycleInstalled = false;

  function stateKey(namespace, entity, scopeKey) {
    return `${STATE_PREFIX}:${String(namespace || "anonymous")}:${String(entity)}:${String(scopeKey || "default")}`;
  }

  function readState(namespace, entity, scopeKey) {
    try {
      const raw = localStorage.getItem(stateKey(namespace, entity, scopeKey));
      return raw ? JSON.parse(raw) : {};
    } catch (_) {
      return {};
    }
  }

  function writeState(namespace, entity, scopeKey, patch) {
    const key = stateKey(namespace, entity, scopeKey);
    const next = { ...readState(namespace, entity, scopeKey), ...patch };
    try { localStorage.setItem(key, JSON.stringify(next)); } catch (_) { /* storage is optional */ }
    window.dispatchEvent(new CustomEvent("kyum-sync-state-changed", { detail: { entity, scopeKey, state: next } }));
    return next;
  }

  function timestampOf(row) {
    const raw = row?.updatedAt || row?.updated_at || row?.createdAt || row?.created_at || "";
    const value = Date.parse(raw);
    return Number.isFinite(value) ? value : 0;
  }

  function cursorFromRows(rows, fallback = "") {
    let max = Date.parse(fallback || "") || 0;
    for (const row of rows || []) max = Math.max(max, timestampOf(row));
    return max ? new Date(max).toISOString() : (fallback || "");
  }

  function overlappedCursor(cursor) {
    const value = Date.parse(cursor || "");
    return Number.isFinite(value) ? new Date(Math.max(0, value - CURSOR_OVERLAP_MS)).toISOString() : "";
  }

  function mergeRows(currentRows, deltaRows, sortRows) {
    const byId = new Map();
    for (const row of currentRows || []) if (row?.id != null) byId.set(String(row.id), row);
    for (const row of deltaRows || []) if (row?.id != null) byId.set(String(row.id), row);
    const merged = Array.from(byId.values());
    return typeof sortRows === "function" ? sortRows(merged) : merged;
  }

  function shouldFullSync(state, cachedRows, forceFull) {
    if (forceFull || !Array.isArray(cachedRows)) return true;
    if (!state.cursor || !state.lastFullSyncAt) return true;
    // A cursor newer than its retained cache must never skip the missing rows.
    if ((Date.parse(cursorFromRows(cachedRows)) || 0) < (Date.parse(state.cursor) || 0)) return true;
    return Date.now() - Number(state.lastFullSyncAt || 0) >= FULL_RECONCILE_MS;
  }

  async function sync(options) {
    const {
      entity, namespace, scopeKey, cachedRows, fetchFull, fetchDelta,
      sortRows, forceFull = false, commit
    } = options || {};
    if (!entity || typeof fetchFull !== "function") throw new Error("invalid_sync_configuration");

    const flightKey = `${namespace}:${entity}:${scopeKey}`;
    if (inFlight.has(flightKey)) return inFlight.get(flightKey);

    const operation = (async () => {
      const previous = readState(namespace, entity, scopeKey);
      const full = shouldFullSync(previous, cachedRows, forceFull) || typeof fetchDelta !== "function";
      writeState(namespace, entity, scopeKey, { status: "syncing", lastAttemptAt: Date.now(), mode: full ? "full" : "delta" });

      try {
        let rows;
        let changedRows = 0;
        if (full) {
          rows = await fetchFull();
          changedRows = Array.isArray(rows) ? rows.length : 0;
        } else {
          const deltaRows = await fetchDelta(overlappedCursor(previous.cursor));
          changedRows = Array.isArray(deltaRows) ? deltaRows.length : 0;
          rows = mergeRows(cachedRows, deltaRows, sortRows);
        }

        if (typeof commit === "function") await commit(rows);
        const cursor = cursorFromRows(rows, previous.cursor);
        const now = Date.now();
        const state = writeState(namespace, entity, scopeKey, {
          status: "idle",
          mode: full ? "full" : "delta",
          cursor,
          lastSuccessAt: now,
          lastFullSyncAt: full ? now : previous.lastFullSyncAt,
          changedRows,
          recordCount: Array.isArray(rows) ? rows.length : 0,
          failures: 0,
          error: ""
        });
        return { rows, mode: state.mode, changedRows, state };
      } catch (error) {
        const failures = Number(previous.failures || 0) + 1;
        writeState(namespace, entity, scopeKey, {
          status: "error", failures, lastFailureAt: Date.now(), error: String(error?.message || error)
        });
        throw error;
      }
    })();

    inFlight.set(flightKey, operation);
    try { return await operation; } finally { inFlight.delete(flightKey); }
  }


  // P09.24: dependency-manifest strategy for grouped workspaces. The original
  // timestamp delta API remains unchanged. Cursor and rows share one cache bundle.
  async function syncManifest({entity,namespace,scopeKey,kind,cached,fetchManifest,fetchRows,validateRows,sortRows,commit}){
    if(!entity||!namespace||!scopeKey||typeof fetchManifest!=='function'||typeof fetchRows!=='function'||typeof validateRows!=='function'||typeof commit!=='function')throw Error('invalid_manifest_configuration');
    const flightKey='manifest:'+namespace+':'+entity+':'+scopeKey;
    if(inFlight.has(flightKey))return inFlight.get(flightKey);
    const hex=x=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
    const uuid=x=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
    function entriesValid(entries){return Array.isArray(entries)&&entries.length<=20000&&entries.every(e=>Array.isArray(e)&&e.length===2&&(uuid(e[0])||(kind==='salesInvoices'&&typeof e[0]==='string'&&/^historical:[0-9a-f]{32}$/.test(e[0])))&&hex(e[1]))&&new Set(entries.map(e=>e[0])).size===entries.length;}
    function parseManifest(raw,prior){
      if(raw?.version!==1||raw.kind!==kind||!hex(raw.digest)||!Number.isFinite(Date.parse(raw.observedAt))||typeof raw.unchanged!=='boolean')throw Error('MANIFEST_INVALID');
      if(raw.unchanged){if(!prior||raw.digest!==prior.digest||raw.entries!==null)throw Error('MANIFEST_UNCHANGED_INVALID');return {...raw,entries:prior.entries};}
      if(!entriesValid(raw.entries))throw Error('MANIFEST_ENTRIES_INVALID');
      return raw;
    }
    const operation=(async()=>{
      const previous=readState(namespace,entity,scopeKey);
      writeState(namespace,entity,scopeKey,{status:'syncing',lastAttemptAt:Date.now()});
      try{
        let prior=null;
        if(cached?.version===1&&cached.manifest?.version===1&&cached.manifest.kind===kind&&hex(cached.manifest.digest)&&entriesValid(cached.manifest.entries)&&Number.isFinite(Date.parse(cached.fullObservedAt))&&Array.isArray(cached.rows)&&validateRows(cached.rows,cached.manifest.entries.map(e=>e[0])))prior=cached;
        const first=parseManifest(await fetchManifest(prior?.manifest.digest??null),prior?.manifest);
        const elapsed=prior?Date.parse(first.observedAt)-Date.parse(prior.fullObservedAt):Infinity;
        const full=!prior||elapsed<0||elapsed>=FULL_RECONCILE_MS;
        const oldMap=new Map(prior?.manifest.entries||[]),next=new Map(first.entries);
        const changed=first.entries.filter(([id,sig])=>oldMap.get(id)!==sig).map(e=>e[0]);
        const removed=[...oldMap.keys()].filter(id=>!next.has(id));
        let rows,manifest=first;
        if(full||changed.length){
          const wanted=full?[...next.keys()]:changed;
          const fresh=wanted.length?await fetchRows(wanted,full):[];
          if(!validateRows(fresh,wanted))throw Error('MANIFEST_ROW_SCOPE_HOLD');
          const affected=new Set(changed);
          rows=full?fresh:[...prior.rows.filter(r=>next.has(String(r.id))&&!affected.has(String(r.id))),...fresh];
        }else rows=prior.rows.filter(r=>next.has(String(r.id)));
        if(full||changed.length||removed.length){
          const checked=parseManifest(await fetchManifest(first.digest),first);
          if(checked.digest!==first.digest||!checked.unchanged)throw Error('MANIFEST_CHANGED_DURING_READ');
          manifest=checked;
        }
        if(!validateRows(rows,[...next.keys()]))throw Error('MANIFEST_MERGE_HOLD');
        if(typeof sortRows==='function')rows=sortRows([...rows]);
        const bundle={version:1,rows,manifest,fullObservedAt:full?manifest.observedAt:prior.fullObservedAt};
        await commit(bundle);
        const state=writeState(namespace,entity,scopeKey,{status:'idle',mode:full?'full':'delta',cursor:manifest.observedAt,lastSuccessAt:Date.now(),lastFullSyncAt:full?Date.now():previous.lastFullSyncAt,changedRows:full?next.size:changed.length+removed.length,recordCount:rows.length,failures:0,error:''});
        return {rows,bundle,mode:state.mode,changedRows:state.changedRows,removedRequests:removed.length,state};
      }catch(error){writeState(namespace,entity,scopeKey,{status:'error',failures:Number(previous.failures||0)+1,lastFailureAt:Date.now(),error:String(error?.message||error)});throw error;}
    })();
    inFlight.set(flightKey,operation);
    try{return await operation;}finally{inFlight.delete(flightKey);}
  }


  // Canonical aggregate payloads cannot safely be merged as independent rows.
  // Retain the exact server document, and transfer it only if its digest changes.
  async function syncConditional({entity,namespace,scopeKey,kind,cacheOptions={},fetchResponse,assertScope}){
    if(!entity||!namespace||!scopeKey||!kind||typeof fetchResponse!=='function'||typeof assertScope!=='function'||!window.KYUMSmartCache)throw Error('CONDITIONAL_CONFIGURATION_HOLD');
    const flightKey='conditional:'+namespace+':'+entity+':'+scopeKey;
    if(inFlight.has(flightKey))return inFlight.get(flightKey);
    const hex=x=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
    const validPayload=x=>x!==null&&typeof x==='object';
    const operation=(async()=>{
      const previous=readState(namespace,entity,scopeKey);
      writeState(namespace,entity,scopeKey,{status:'syncing',lastAttemptAt:Date.now()});
      try{
        await assertScope();
        const hit=await window.KYUMSmartCache.get(scopeKey,{...cacheOptions,namespace,allowStale:true});
        await assertScope();
        const old=hit?.hit&&hit.data?.version===1&&hit.data.kind===kind&&hex(hit.data.digest)&&validPayload(hit.data.payload)?hit.data:null;
        const response=await fetchResponse(old?.digest??null);
        await assertScope();
        if(response?.version!==1||response.kind!==kind||!hex(response.digest)||!Number.isFinite(Date.parse(response.observedAt))||typeof response.unchanged!=='boolean')throw Error('CONDITIONAL_RESPONSE_HOLD');
        if(response.unchanged&&(!old||old.digest!==response.digest||response.payload!==null))throw Error('CONDITIONAL_UNCHANGED_HOLD');
        const payload=response.unchanged?old.payload:response.payload;
        if(!validPayload(payload))throw Error('CONDITIONAL_PAYLOAD_HOLD');
        await window.KYUMSmartCache.set(scopeKey,{version:1,kind,digest:response.digest,observedAt:response.observedAt,payload},{...cacheOptions,namespace,source:'supabase'});
        await assertScope();
        writeState(namespace,entity,scopeKey,{status:'idle',mode:response.unchanged?'unchanged':'snapshot',cursor:response.observedAt,lastSuccessAt:Date.now(),changedRows:response.unchanged?0:null,failures:0,error:''});
        return payload;
      }catch(error){writeState(namespace,entity,scopeKey,{status:'error',failures:Number(previous.failures||0)+1,lastFailureAt:Date.now(),error:String(error?.message||error)});throw error;}
    })();
    inFlight.set(flightKey,operation);
    try{return await operation;}finally{inFlight.delete(flightKey);}
  }


  // Client-computed reports keep their original aggregation logic. Only reuse a
  // snapshot after an authorized server source fingerprint matches.
  async function syncDependentSnapshot({entity,namespace,scopeKey,kind,fetchSignature,fetchPayload,assertScope,cacheOptions={}}){
    if(typeof fetchSignature!=='function'||typeof fetchPayload!=='function'||typeof assertScope!=='function')throw Error('DEPENDENCY_CONFIGURATION_HOLD');
    return syncConditional({entity,namespace,scopeKey,kind,assertScope,cacheOptions,fetchResponse:async known=>{
      const valid=x=>x?.version===1&&x.kind===kind&&/^[0-9a-f]{64}$/.test(x.digest||'')&&Number.isFinite(Date.parse(x.observedAt));
      const first=await fetchSignature();await assertScope();if(!valid(first))throw Error('DEPENDENCY_SIGNATURE_HOLD');
      if(known===first.digest)return {...first,unchanged:true,payload:null};
      const payload=await fetchPayload();await assertScope();
      const second=await fetchSignature();await assertScope();
      if(!valid(second)||second.digest!==first.digest)throw Error('DEPENDENCY_CHANGED_DURING_READ');
      return {...second,unchanged:false,payload};
    }});
  }
  function currentUser() {
    return window.CustomerAuth?.getState?.().user?.id || window.KYUMOfflineSessionStore?.currentUserId?.() || null;
  }
  function active(entry, reason) {
    if (navigator.onLine === false) return false;
    if (reason !== "manual" && reason !== "manual-recovery-center" && entry.isActive && entry.isActive() !== true) return false;
    if (["foreground", "view", "retry"].includes(reason) && document.visibilityState === "hidden") return false;
    if (reason === "foreground" && entry.foreground === false) return false;
    if (reason === "view" && !entry.isActive && !entry.views.includes(String(window.KYUMNavigation?.current?.() || ""))) return false;
    return true;
  }
  function cancelRetry(entity) {
    const timer = retryTimers.get(entity);
    if (timer) clearTimeout(timer);
    retryTimers.delete(entity);
  }
  function patchTask(entity, patch) {
    taskStatus.set(entity, {...taskStatus.get(entity), ...patch});
  }
  function succeeded(entity) {
    retryFailures.delete(entity); cancelRetry(entity);
    patchTask(entity, {status:"idle", retryCount:0, retryAt:0, lastSuccessAt:Date.now()});
  }
  function reportSuccess(entity) {if(!taskFlights.has(entity))succeeded(entity);}
  function retryable(error) {
    const code = String(error?.code || ""), status = Number(error?.status || 0);
    if (["42501", "401", "403", "PGRST301", "READ_SESSION_CHANGED"].includes(code)) return false;
    if (status >= 400 && status < 500 && ![408, 429].includes(status)) return false;
    return !/permission denied|not authorized|bad request|ليس لديك صلاحية|انتهت جلسة|signed.in.*changed/i.test(String(error?.message || ""));
  }
  function failed(entity, error) {
    const entry=tasks.get(entity);
    if (!entry || !currentUser()) return;
    const attempts=Number(retryFailures.get(entity)||0)+1;
    retryFailures.set(entity,attempts);
    patchTask(entity,{status:"error",retryCount:attempts,lastFailureAt:Date.now(),retryAt:0});
    if(attempts>MAX_AUTOMATIC_RETRIES || !retryable(error) || !active(entry,"retry") || retryTimers.has(entity))return;
    const delay=Math.round(Math.min(5*60*1000,5000*Math.pow(2,attempts-1))*(0.8+Math.random()*0.4));
    patchTask(entity,{status:"retry-wait",retryAt:Date.now()+delay});
    const owner=currentUser();
    retryTimers.set(entity,setTimeout(()=>{
      retryTimers.delete(entity);
      if(currentUser()===owner)runTask(entity,"retry").catch(()=>{});
    },delay));
  }
  function reportFailure(entity,error) {
    // Lifecycle tasks propagate their own failures; do not count the same attempt twice.
    if (!taskFlights.has(entity)) failed(entity,error);
  }
  function register(entity, task, options={}) {
    if(!entity || typeof task!=="function")return ()=>{};
    tasks.set(entity,{task,foreground:options.foreground!==false,isActive:typeof options.isActive==="function"?options.isActive:null,views:Array.isArray(options.views)?options.views:[]});
    installLifecycle();
    return ()=>{tasks.delete(entity);lastForegroundRunAt.delete(entity);retryFailures.delete(entity);cancelRetry(entity);taskStatus.delete(entity);};
  }
  async function runTask(entity,reason) {
    const entry=tasks.get(entity);
    if(!entry)return;
    if(!active(entry,reason)){
      if(reason==="retry")patchTask(entity,{status:"paused",retryAt:0});
      return;
    }
    const owner=currentUser(), running=taskFlights.get(entity);
    if(!owner)return;
    if(running?.owner===owner)return running.promise;
    const manual=String(reason).startsWith("manual");
    if(manual || reason==="online"){retryFailures.delete(entity);cancelRetry(entity);}
    else if(reason!=="retry" && retryTimers.has(entity))return;
    if(reason==="foreground"){
      const last=Number(lastForegroundRunAt.get(entity)||0);
      if(last && Date.now()-last<FOREGROUND_MIN_INTERVAL_MS)return;
      lastForegroundRunAt.set(entity,Date.now());
    }
    const flight={owner,promise:null};
    flight.promise=Promise.resolve().then(async()=>{
      if(currentUser()!==owner || taskFlights.get(entity)!==flight)return;
      patchTask(entity,{status:"syncing",lastAttemptAt:Date.now(),retryAt:0});
      try{
        const result=await entry.task({reason});
        if(currentUser()===owner && taskFlights.get(entity)===flight)succeeded(entity);
        return result;
      }catch(error){
        if(currentUser()===owner && taskFlights.get(entity)===flight)failed(entity,error);
        throw error;
      }finally{if(taskFlights.get(entity)===flight)taskFlights.delete(entity);}
    });
    taskFlights.set(entity,flight);
    return flight.promise;
  }
  function triggerAll(reason="manual") {
    return Promise.allSettled([...tasks.keys()].map(entity=>runTask(entity,reason)));
  }
  function installLifecycle() {
    if(lifecycleInstalled)return;
    lifecycleInstalled=true;
    lifecycleOwner=currentUser();
    window.addEventListener("online",()=>triggerAll("online"));
    window.addEventListener("offline",()=>{for(const entity of retryTimers.keys()){cancelRetry(entity);patchTask(entity,{status:"paused-offline",retryAt:0});}});
    document.addEventListener("visibilitychange",()=>{if(document.visibilityState==="visible")triggerAll("foreground");});
    window.addEventListener("focus",()=>triggerAll("foreground"));
    window.addEventListener("pageshow",()=>triggerAll("foreground"));
    window.addEventListener("kyum-view-changed",()=>triggerAll("view"));
    window.addEventListener("kyum-permissions-refreshed",()=>triggerAll("view"));
    window.addEventListener("customer-auth-ready",()=>{
      const owner=currentUser();
      if(owner!==lifecycleOwner){
        for(const entity of retryTimers.keys())cancelRetry(entity);
        retryFailures.clear();lastForegroundRunAt.clear();taskStatus.clear();
        lifecycleOwner=owner;
      }
      if(owner)triggerAll("foreground");
    });
  }

  function clearState(namespace, entity, scopeKey) {
    try { localStorage.removeItem(stateKey(namespace, entity, scopeKey)); } catch (_) { /* no-op */ }
  }

  window.KYUMSyncEngine = Object.freeze({
    version: "M13.13-READSYNC03-P0924B",
    supportsCommit: true,
    reportFailure, reportSuccess,
    getTaskStatus: () => Object.fromEntries([...taskStatus].map(([key,value])=>[key,{...value,inFlight:taskFlights.has(key)}])),
    sync,
    syncManifest,
    syncConditional,
    syncDependentSnapshot,
    register,
    triggerAll,
    getState: readState,
    clearState,
    mergeRows,
    cursorFromRows
  });
})();
