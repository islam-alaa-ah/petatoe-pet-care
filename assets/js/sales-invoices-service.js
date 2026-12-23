(()=>{
  "use strict";

  const CACHE_PREFIX="sales-invoices:v2:";
  const CACHE_TTL_MS=10*60*1000;
  const CACHE_STALE_MAX_MS=180*24*60*60*1000;
  const CACHE_SCHEMA_VERSION=2;
  const activeContexts=new Map();
  const refreshes=new Map();
  const readStatus={};
  let cacheEpoch=0,cacheBarrier=Promise.resolve();
  const cacheDisabledNamespaces=new Set();
  const invalidated=()=>Object.assign(new Error("SALES_READ_INVALIDATED"),{code:"READ_SESSION_CHANGED"});
  const assertEpoch=context=>{if(context.epoch!==cacheEpoch)throw invalidated();};

  const t=(key,fallback,vars={})=>{const value=window.PetatoeLocalization?.t?.(key,vars);return value&&!/^\[.+\]$/.test(value)?value:fallback};
  const db=()=>{if(!window.customerSupabase)throw new Error("اتصال Supabase غير جاهز.");return window.customerSupabase};
  const requireAction=(action)=>{if(!window.CustomerPermissions?.requireAction?.("salesInvoices",action,{silent:true}))throw new Error("ليس لديك صلاحية تنفيذ هذا الإجراء على فواتير المبيعات.")};
  const ensureOnline=()=>{if(navigator.onLine===false)throw new Error(t("payroll.error.onlineRequired","هذه العملية تحتاج اتصالًا بالإنترنت."))};
  const normalize=r=>{const invoiceAmount=Number(r.invoice_amount||0),finalAmount=r.final_amount==null?null:Number(r.final_amount||0),exactGross=window.PetatoeExecutiveCore?.grossCents?.(r);return {id:r.id,requestNumber:r.request_number||"—",customerId:r.customer?.id||r.customer_id||"",customerName:r.customer?.customer_name||"—",invoiceNumber:r.is_without_invoice?"بدون فاتورة":(r.invoice_number||""),storedInvoiceNumber:r.invoice_number||"",isWithoutInvoice:Boolean(r.is_without_invoice),invoiceAmount,invoiceAmountInclTax:exactGross==null?Math.round((Math.max(0,finalAmount==null?invoiceAmount*(1+Math.max(0,Number(r.tax_rate??15))/100):finalAmount)+Number.EPSILON)*100)/100:exactGross/100,installationExpenses:Number(r.installation_expenses||0),representativeId:r.representative_id||r.representative?.id||null,representativeName:r.representative?.full_name||"—",invoiceDate:r.invoice_date||"",sourceType:r.source_type||"quotation",status:r.status||"صادرة",quotationId:r.quotation_id||"",installationRequestId:r.installation_request_id||"",installationExecutionVisitId:r.installation_execution_visit_id||"",paymentMethod:r.payment_method||"",referenceInvoiceId:r.reference_sales_invoice_id||"",referenceInvoice:r.reference_invoice?{id:r.reference_invoice.id||"",requestNumber:r.reference_invoice.request_number||"",invoiceNumber:r.reference_invoice.is_without_invoice?"بدون فاتورة":(r.reference_invoice.invoice_number||""),invoiceDate:r.reference_invoice.invoice_date||""}:null,attachments:Array.isArray(r.attachments)?r.attachments:[]}};
  const normalizeHistoricalRegistryRow=r=>({
    id:String(r?.id||""),
    requestNumber:"",
    customerId:r?.customerId||"",
    customerName:r?.customerName||"—",
    invoiceNumber:r?.isWithoutInvoice?t("invoices.withoutInvoice","بدون فاتورة"):String(r?.invoiceNumber||""),
    storedInvoiceNumber:String(r?.storedInvoiceNumber||r?.invoiceNumber||""),
    isWithoutInvoice:Boolean(r?.isWithoutInvoice),
    invoiceAmount:Number(r?.invoiceAmount||0),
    invoiceAmountInclTax:Number(r?.invoiceAmountInclTax||0),
    installationExpenses:null,
    representativeId:null,
    representativeName:"—",
    invoiceDate:String(r?.invoiceDate||""),
    sourceType:"historical",
    status:String(r?.status||"صادرة"),
    quotationId:"",
    installationRequestId:"",
    installationExecutionVisitId:"",
    paymentMethod:String(r?.paymentMethod||""),
    referenceInvoiceId:"",
    referenceInvoice:null,
    attachments:[],
    isHistorical:true,
    readOnly:true,
    sourceLines:Number(r?.sourceLines||0)
  });

  async function namespace(){
    const authId=window.CustomerAuth?.getState?.().user?.id;
    if(authId)return `user:${authId}`;
    const localId=window.KYUMOfflineSessionStore?.currentUserId?.();
    if(localId)return `user:${localId}`;
    const auth=window.CustomerAuth?.getState?.()||{};
    const stateId=auth?.user?.id||auth?.profile?.id;
    if(stateId)return `user:${stateId}`;
    if(navigator.onLine!==false){
      try{const result=await db().auth?.getUser?.();const id=result?.data?.user?.id;if(id)return `user:${id}`;}catch(_){}
    }
    throw new Error(t("payroll.error.onlineRequired","هذه العملية تحتاج اتصالًا بالإنترنت."));
  }

  function permissionFingerprint(action){
    const auth=window.CustomerAuth?.getState?.()||{};
    const role=String(auth?.profile?.role||window.CustomerPermissions?.currentRole?.()||"viewer");
    const allowed=Boolean(window.PermissionEngine?.can?.("salesInvoices",action)??window.CustomerPermissions?.canAction?.("salesInvoices",action));
    const payload={role,screen:"salesInvoices",action:String(action||"view"),allowed};
    return window.KYUMSmartCache?.hashValue?.(payload)||`role-${encodeURIComponent(role)}-${action}-${allowed?1:0}`;
  }

  async function resolveScope(){
    const profile=window.CustomerAuth?.getState?.().profile||null;
    if(profile?.role==="super_admin")return {mode:"all",representativeIds:[]};
    if(window.KYUMDataAccessScope?.resolve){
      try{return await window.KYUMDataAccessScope.resolve({domain:"customers"});}catch(_){}
    }
    const userId=window.KYUMOfflineSessionStore?.currentUserId?.()||profile?.id||null;
    const cached=userId?window.KYUMOfflineSessionStore?.loadScope?.(userId,"customers"):null;
    if(window.KYUMDataAccessScope?.normalize)return window.KYUMDataAccessScope.normalize(cached||{mode:"none",representativeIds:[]},profile);
    return cached||{mode:"none",representativeIds:[]};
  }

  function scopeFingerprint(scope){
    const ids=Array.isArray(scope?.representativeIds)?[...scope.representativeIds].filter(Boolean).sort():[];
    const payload={mode:String(scope?.mode||"none"),representativeIds:ids};
    return window.KYUMSmartCache?.hashValue?.(payload)||`${payload.mode}:${ids.join(",")}`;
  }

  function token(parts=[]){return (parts||[]).map(value=>encodeURIComponent(String(value??"").trim()||"*")).join("|")}

  async function makeContext(kind,action,parts=[]){
    requireAction(action);
    // A second invalidation may be queued while the first barrier is draining.
    for(;;){const barrier=cacheBarrier;await barrier;if(barrier===cacheBarrier)break;}
    const epoch=cacheEpoch;
    const ns=await namespace();
    const scope=await resolveScope();
    if(epoch!==cacheEpoch||await namespace()!==ns)throw invalidated();
    const permissionHash=permissionFingerprint(action);
    const scopeHash=scopeFingerprint(scope);
    const contextToken=token(parts);
    return {kind,action,epoch,namespace:ns,scope,permissionHash,scopeHash,contextToken,key:`${CACHE_PREFIX}${permissionHash}:${scopeHash}:${kind}:${contextToken}${kind==="list"?":cent-v2":""}`};
  }

  function setReadStatus(kind,source,metadata=null,stale=false){
    readStatus[kind]={source,stale:Boolean(stale),metadata:metadata||null,updatedAt:Number(metadata?.updatedAt||Date.now())};
    return readStatus[kind];
  }

  function emitUpdate(kind,context,data,source){
    window.dispatchEvent?.(new CustomEvent("sales-invoices-data-updated",{detail:{kind,contextKey:context?.key||"",namespace:context?.namespace||"",epoch:context?.epoch,data,source,updatedAt:Date.now()}}));
  }

  async function persist(context,data,source="supabase"){
    if(!window.KYUMSmartCache||cacheDisabledNamespaces.has(context.namespace))return null;
    assertEpoch(context);
    return window.KYUMSmartCache.set(context.key,data,{namespace:context.namespace,ttlMs:CACHE_TTL_MS,staleMaxMs:CACHE_STALE_MAX_MS,source,schemaVersion:CACHE_SCHEMA_VERSION});
  }


  const usesInvoiceManifest=context=>context.kind==="list"&&context.scope?.mode==="all"&&window.CustomerAuth?.getState?.().profile?.role==="super_admin"&&typeof window.KYUMSyncEngine?.syncManifest==="function";
  const invoiceDeltaKey=context=>context.key+":manifest-v1";
  async function readInvoiceDelta(context){
    if(cacheDisabledNamespaces.has(context.namespace))return null;
    const hit=await window.KYUMSmartCache?.get(invoiceDeltaKey(context),{namespace:context.namespace,allowStale:true,staleMaxMs:CACHE_STALE_MAX_MS});
    return hit?.hit&&hit.data?.version===1&&Array.isArray(hit.data.rows)?{...hit,data:hit.data.rows,bundle:hit.data}:null;
  }
  async function persistInvoiceDelta(context,bundle){
    assertEpoch(context);
    if(cacheDisabledNamespaces.has(context.namespace))return null;
    return window.KYUMSmartCache?.set(invoiceDeltaKey(context),bundle,{namespace:context.namespace,ttlMs:CACHE_TTL_MS,staleMaxMs:CACHE_STALE_MAX_MS,source:"supabase",schemaVersion:CACHE_SCHEMA_VERSION});
  }
  function validInvoiceRows(rows,ids){if(!Array.isArray(rows)||rows.length!==ids.length)return false;const wanted=new Set(ids);return rows.every(row=>wanted.delete(String(row?.id||"")))&&wanted.size===0;}
  function sortInvoiceRows(rows){return rows.sort((a,b)=>String(b.invoiceDate||"").localeCompare(String(a.invoiceDate||""))||String(a.storedInvoiceNumber||a.invoiceNumber||"").localeCompare(String(b.storedInvoiceNumber||b.invoiceNumber||""))||String(a.customerName||"").localeCompare(String(b.customerName||""))||String(a.id).localeCompare(String(b.id)));}
  async function fetchInvoiceManifest(digest){const {data,error}=await db().rpc("workspace_delta_manifest_p0924b",{p_kind:"salesInvoices",p_known_digest:digest});if(error)throw error;return data;}
  async function fetchHistoricalInvoiceSubset(ids){
    if(ids===null)return db().rpc("sales_invoices_historical_registry_r44r38r20");
    const rows=[];
    for(let i=0;i<ids.length;i+=75){const result=await window.PetatoeReadBatch.jsonArray(()=>db().rpc("workspace_delta_rows_p0924b",{p_kind:"historicalInvoices",p_ids:ids.slice(i,i+75)}),{requiredKeys:["id"]});if(result.error)return result;rows.push(...result.data);}
    return {data:{rows},error:null};
  }
  async function readCached(context){
    if(!window.KYUMSmartCache||cacheDisabledNamespaces.has(context.namespace))return null;
    if(usesInvoiceManifest(context)){const delta=await readInvoiceDelta(context);if(delta)return delta;}
    const hit=await window.KYUMSmartCache.get(context.key,{namespace:context.namespace,allowStale:true,staleMaxMs:CACHE_STALE_MAX_MS});
    return hit?.hit?hit:null;
  }

  function visibleContext(kind="list"){
    if(document.visibilityState==="hidden" || window.KYUMNavigation?.current?.()!=="salesInvoices")return false;
    if(kind==="manualCatalog")return Boolean(document.getElementById("manualSalesInvoiceDialog")?.open);
    if(kind==="editWorkspace")return Boolean(document.getElementById("salesInvoiceEditDialog")?.open);
    return true;
  }

  async function fetchAndPersist(kind,context,fetcher,{emit=false}={}){
    ensureOnline();
    assertEpoch(context);
    const owner=window.PetatoeReadBatch.captureOwner(),flightKey=`${context.epoch}:${context.namespace}:${context.key}`;
    window.PetatoeReadBatch.assertOwner(owner,context.namespace);
    if(refreshes.has(flightKey))return refreshes.get(flightKey);
    const operation=(async()=>{
      const assertContext=async()=>{assertEpoch(context);window.PetatoeReadBatch.assertOwner(owner,context.namespace);if(await namespace()!==context.namespace||context.permissionHash!==permissionFingerprint(context.action)||context.epoch!==cacheEpoch)throw Object.assign(new Error(t("users.error.sessionExpired","Your sign-in session changed; reopen the screen.")),{code:"READ_SESSION_CHANGED"});};
      let data,meta,mode="full",changedRows=null;
      if(usesInvoiceManifest(context)){
        try{
          const cached=await readInvoiceDelta(context);await assertContext();
          const result=await window.KYUMSyncEngine.syncManifest({entity:"sales_invoices_registry",namespace:context.namespace,scopeKey:context.key,kind:"salesInvoices",cached:cached?.bundle,
            fetchManifest:async digest=>{await assertContext();const m=await fetchInvoiceManifest(digest);await assertContext();return m;},
            fetchRows:async (ids,full)=>{await assertContext();const rows=await fetcher(full?null:ids);await assertContext();return rows;},
            validateRows:validInvoiceRows,sortRows:sortInvoiceRows,
            commit:async bundle=>{await assertContext();meta=await persistInvoiceDelta(context,bundle);await assertContext();}
          });
          data=result.rows;mode=result.mode;changedRows=result.changedRows;
        }catch(error){
          await assertContext();
          if(error?.code==="42501"||error?.status===401||error?.status===403||error?.code==="READ_SESSION_CHANGED")throw error;
          data=await fetcher(null);await assertContext();meta=await persistInvoiceDelta(context,{version:1,rows:data,manifest:null,fullObservedAt:null});mode="full-fallback";
        }
      }else{data=await fetcher();await assertContext();meta=await persist(context,data,"supabase");}
      await assertContext();
      window.KYUMSyncEngine?.reportSuccess?.("sales_invoices_read");
      const active=activeContexts.get(kind);
      if(active?.context?.key===context.key&&active.context.namespace===context.namespace&&active.context.epoch===context.epoch)setReadStatus(kind,"network",{updatedAt:meta?.updatedAt||Date.now(),recordCount:Array.isArray(data)?data.length:meta?.recordCount??null,syncMode:mode,changedRows},false);
      if(emit&&active?.context?.key===context.key&&active.context.namespace===context.namespace&&active.context.epoch===context.epoch)emitUpdate(kind,context,data,"network-background");
      return data;
    })();
    refreshes.set(flightKey,operation);
    try{return await operation;}finally{refreshes.delete(flightKey)}
  }

  async function loadWorkspace({kind,action,parts=[],fetcher,force=false}){
    const owner=window.PetatoeReadBatch.captureOwner();
    const context=await makeContext(kind,action,parts);
    assertEpoch(context);
    window.PetatoeReadBatch.assertOwner(owner,context.namespace);
    activeContexts.set(kind,{context,fetcher,parts:[...parts],action});
    const cached=await readCached(context);
    assertEpoch(context);
    window.PetatoeReadBatch.assertOwner(owner,context.namespace);
    if(context.permissionHash!==permissionFingerprint(action))throw invalidated();
    if(cached&&(!force||navigator.onLine===false)){
      setReadStatus(kind,"cache",cached.metadata||null,Boolean(cached.stale));
      if(navigator.onLine!==false)fetchAndPersist(kind,context,fetcher,{emit:true}).catch(error=>{console.warn(`Sales invoices ${kind} background refresh skipped:`,error);window.KYUMSyncEngine?.reportFailure?.("sales_invoices_read",error);});
      return cached.data;
    }
    try{const result=await fetchAndPersist(kind,context,fetcher,{emit:false});assertEpoch(context);window.PetatoeReadBatch.assertOwner(owner,context.namespace);return result;}catch(error){
      assertEpoch(context);
      window.PetatoeReadBatch.assertOwner(owner,context.namespace);
      window.KYUMSyncEngine?.reportFailure?.("sales_invoices_read",error);
      if(error?.code==="42501"||error?.status===401||error?.status===403||error?.code==="READ_SESSION_CHANGED"||context.permissionHash!==permissionFingerprint(action))throw error;
      if(cached){setReadStatus(kind,"cache",cached.metadata||null,true);return cached.data}
      throw error;
    }
  }

  function invalidateCache(){
    // Invalidate synchronously, then drain old readers before deleting their cache writes.
    ++cacheEpoch;
    const oldReads=[...refreshes.values()],nsPromise=namespace().catch(()=>null),previous=cacheBarrier;
    Object.keys(readStatus).forEach(key=>delete readStatus[key]);
    activeContexts.clear();
    cacheBarrier=(async()=>{
      const ns=await nsPromise;
      if(ns)cacheDisabledNamespaces.add(ns);
      await previous;
      await Promise.allSettled(oldReads);
      if(ns&&window.KYUMSmartCache){
        try{await window.KYUMSmartCache.removePrefix(CACHE_PREFIX,{namespace:ns});cacheDisabledNamespaces.delete(ns);}
        catch(error){console.warn("Sales cache invalidation failed; cache disabled for this session",error);}
      }
    })();
    return cacheBarrier;
  }
  const acceptsUpdate=detail=>Boolean(detail&&detail.epoch===cacheEpoch&&activeContexts.get(detail.kind)?.context?.key===detail.contextKey&&activeContexts.get(detail.kind)?.context?.namespace===detail.namespace);

  async function fetchListFromNetwork(ids=null){
    ensureOnline();
    const currentIds=ids===null?null:ids.filter(id=>!id.startsWith('historical:')),historicalIds=ids===null?null:ids.filter(id=>id.startsWith('historical:'));
    const scopedCurrent=factory=>currentIds===null?window.PetatoeReadBatch.all(factory):window.PetatoeReadBatch.byIds(currentIds,batch=>factory().in('id',batch));
    const [{data,error},{data:historicalPayload,error:historicalError}]=await Promise.all([
      scopedCurrent(()=>db().from("sales_invoices").select("id,request_number,customer_id,invoice_number,is_without_invoice,invoice_amount,final_amount,tax_rate,installation_expenses,invoice_date,source_type,status,quotation_id,installation_request_id,installation_execution_visit_id,payment_method,reference_sales_invoice_id,representative_id,customer:customers(id,customer_name),representative:sales_representatives(id,full_name)").order("invoice_date",{ascending:false}).order("created_at",{ascending:false}).order("id",{ascending:false})),
      fetchHistoricalInvoiceSubset(historicalIds)
    ]);
    if(error)throw new Error("تعذر تحميل فواتير المبيعات: "+error.message);
    if(historicalError)throw new Error(t("invoices.historical.loadError","تعذر تحميل الفواتير التاريخية:")+" "+historicalError.message);
    const referenceIds=[...new Set((data||[]).map(x=>x.reference_sales_invoice_id).filter(Boolean))];
    let referenceById=new Map();
    if(referenceIds.length){
      const {data:referenceRows,error:referenceError}=await window.PetatoeReadBatch.byIds(referenceIds,batch=>db().from("sales_invoices").select("id,request_number,invoice_number,is_without_invoice,invoice_date").in("id",batch).order("id"));
      if(referenceError)throw new Error("تعذر تحميل مراجع الفواتير: "+referenceError.message);
      referenceById=new Map((referenceRows||[]).map(row=>[String(row.id),row]));
    }
    const requestIds=[...new Set((data||[]).map(x=>x.installation_request_id).filter(Boolean))];
    let attachments=[],collections=[];
    if(requestIds.length){
      const [{data:files,error:fe},{data:collectionRows,error:ce}]=await Promise.all([
        window.PetatoeReadBatch.byIds(requestIds,batch=>db().from("installation_execution_files").select("id,installation_request_id,execution_visit_id,storage_path,original_name,mime_type,file_size,file_kind,uploaded_at").in("installation_request_id",batch).order("uploaded_at",{ascending:true}).order("id")),
        window.PetatoeReadBatch.byIds(requestIds,batch=>db().from("installation_request_collection").select("installation_request_id,payment_method").in("installation_request_id",batch).order("installation_request_id"))
      ]);
      if(fe)throw new Error("تعذر تحميل مرفقات التنفيذ: "+fe.message);
      if(ce)throw new Error("تعذر تحميل طريقة دفع الفواتير: "+ce.message);
      attachments=files||[];collections=collectionRows||[];
    }
    const byRequest=new Map();attachments.forEach(f=>{const a=byRequest.get(String(f.installation_request_id))||[];a.push({id:f.id,storagePath:f.storage_path,originalName:f.original_name||"مرفق",mimeType:f.mime_type||"",fileSize:Number(f.file_size||0),fileKind:f.file_kind||"execution",visitId:f.execution_visit_id||"",uploadedAt:f.uploaded_at||""});byRequest.set(String(f.installation_request_id),a)});
    const paymentByRequest=new Map(collections.map(c=>[String(c.installation_request_id),c.payment_method||""]));
    const currentRows=(data||[]).map(r=>{const all=byRequest.get(String(r.installation_request_id))||[];const rowAttachments=r.installation_execution_visit_id?all.filter(f=>!f.visitId||String(f.visitId)===String(r.installation_execution_visit_id)):all;const referenceInvoice=r.reference_sales_invoice_id?referenceById.get(String(r.reference_sales_invoice_id))||null:null;return normalize({...r,reference_invoice:referenceInvoice,payment_method:r.source_type==="manual"?(r.payment_method||""):(paymentByRequest.get(String(r.installation_request_id))||r.payment_method||""),attachments:rowAttachments})});
    const historicalRows=Array.isArray(historicalPayload?.rows)?historicalPayload.rows.map(normalizeHistoricalRegistryRow):[];
    return [...currentRows,...historicalRows].sort((a,b)=>{
      const byDate=String(b.invoiceDate||"").localeCompare(String(a.invoiceDate||""));
      if(byDate)return byDate;
      const byInvoice=String(a.storedInvoiceNumber||a.invoiceNumber||"").localeCompare(String(b.storedInvoiceNumber||b.invoiceNumber||""));
      if(byInvoice)return byInvoice;
      return String(a.customerName||"").localeCompare(String(b.customerName||""));
    });
  }

  async function list(options={}){
    const force=options===true||options?.force!==false;
    return loadWorkspace({kind:"list",action:"view",parts:["registry"],force,fetcher:fetchListFromNetwork});
  }

  async function fetchManualCatalogFromNetwork(){
    ensureOnline();
    const {data,error}=await db().rpc("get_manual_sales_invoice_catalog");
    if(error)throw new Error("تعذر تحميل بيانات الفاتورة اليدوية: "+error.message);
    const value=data&&typeof data==="object"?data:{};
    return {customers:Array.isArray(value.customers)?value.customers:[],services:Array.isArray(value.services)?value.services:[],teams:Array.isArray(value.teams)?value.teams:[]};
  }

  async function manualCatalog(options={}){
    const force=options===true||Boolean(options?.force);
    return loadWorkspace({kind:"manualCatalog",action:"add",parts:["catalog"],force,fetcher:fetchManualCatalogFromNetwork});
  }

  async function createManual(payload){
    requireAction("add");ensureOnline();
    const invoiceNumber=String(payload?.invoiceNumber||"").trim(),withoutInvoice=Boolean(payload?.withoutInvoice),invoiceDate=String(payload?.invoiceDate||"").trim(),paymentMethod=String(payload?.paymentMethod||"").trim();
    if(!payload?.customerId)throw new Error("اختر العميل.");
    if(!withoutInvoice&&!invoiceNumber)throw new Error("رقم الفاتورة مطلوب أو اختر بدون فاتورة.");
    if(!invoiceDate)throw new Error("تاريخ الفاتورة مطلوب.");
    if(!paymentMethod)throw new Error("اختر طريقة الدفع.");
    if(!payload?.referenceInvoiceId&&!payload?.teamId)throw new Error("اختر الفرقة للفاتورة بدون مرجع.");
    if(!Array.isArray(payload?.services)||!payload.services.length)throw new Error("أضف خدمة واحدة على الأقل.");
    const services=payload.services.map(x=>({service_type_id:x.serviceTypeId,quantity:Number(x.quantity),unit_price:Number(x.unitPrice)}));
    if(services.some(x=>!x.service_type_id||!Number.isInteger(x.quantity)||x.quantity<1||!Number.isFinite(x.unit_price)||x.unit_price<0))throw new Error("راجع نوع الخدمة والعدد والسعر في جميع الخدمات.");
    const {data,error}=await db().rpc("create_manual_sales_invoice",{p_customer_id:payload.customerId,p_invoice_number:withoutInvoice?null:invoiceNumber,p_without_invoice:withoutInvoice,p_invoice_date:invoiceDate,p_payment_method:paymentMethod,p_reference_sales_invoice_id:payload.referenceInvoiceId||null,p_team_id:payload.referenceInvoiceId?null:(payload.teamId||null),p_services:services,p_discount_type:payload.discountType==="percentage"?"percentage":"amount",p_discount_value:Number(payload.discountValue||0),p_notes:String(payload.notes||"").trim()||null});
    if(error)throw new Error("تعذر إنشاء الفاتورة اليدوية: "+error.message);
    await invalidateCache();
    return Array.isArray(data)?data[0]:data;
  }

  async function createFromQuotation(payload){
    requireAction("add");ensureOnline();
    const invoiceNumber=String(payload?.invoiceNumber||"").trim(),invoiceDate=String(payload?.invoiceDate||"").trim();
    if(!invoiceNumber)throw new Error("رقم الفاتورة مطلوب.");if(!invoiceDate)throw new Error("تاريخ الفاتورة مطلوب.");
    const {data,error}=await db().rpc("create_sales_invoice_from_quotation",{p_quotation_id:payload.quotationId,p_invoice_number:invoiceNumber,p_invoice_date:invoiceDate});
    if(error)throw new Error("تعذر تحويل العقد إلى فاتورة: "+error.message);
    await invalidateCache();
    return Array.isArray(data)?data[0]:data;
  }

  async function createFromInstallationVisit(payload){
    requireAction("add");ensureOnline();
    const invoiceNumber=String(payload?.invoiceNumber||"").trim(),invoiceDate=String(payload?.invoiceDate||"").trim(),withoutInvoice=Boolean(payload?.withoutInvoice);
    if(!payload?.installationRequestId||!payload?.visitId)throw new Error("بيانات زيارة التركيب غير مكتملة.");if(!withoutInvoice&&!invoiceNumber)throw new Error("رقم الفاتورة مطلوب أو اختر بدون فاتورة.");if(!invoiceDate)throw new Error("تاريخ الفاتورة مطلوب.");
    if(window.InstallationsService?.assertFinancialBoundaryReady)await window.InstallationsService.assertFinancialBoundaryReady({requestId:payload.installationRequestId,visitId:payload.visitId,groupVisitIds:payload.groupVisitIds||[]});
    const operationKey=window.InstallationsService?.buildFinancialOperationKey?await window.InstallationsService.buildFinancialOperationKey("visit_invoice",{requestId:payload.installationRequestId,visitId:payload.visitId,groupVisitIds:[...(payload.groupVisitIds||[])].map(String).sort(),invoiceNumber:withoutInvoice?"":invoiceNumber,invoiceDate,withoutInvoice}):`visit-invoice:${payload.installationRequestId}:${payload.visitId}:${invoiceDate}:${withoutInvoice?'without':invoiceNumber}`;
    const {data,error}=await db().rpc("create_sales_invoice_from_installation_visit_safe_v1",{p_installation_request_id:payload.installationRequestId,p_visit_id:payload.visitId,p_invoice_number:withoutInvoice?null:invoiceNumber,p_invoice_date:invoiceDate,p_without_invoice:withoutInvoice,p_operation_key:operationKey});
    if(error)throw new Error("تعذر تحويل الكمية المنفذة إلى فاتورة: "+error.message);
    await invalidateCache();
    return data||{};
  }

  async function fetchEditWorkspaceFromNetwork(invoiceId){
    ensureOnline();
    const {data,error}=await db().rpc("get_sales_invoice_edit_workspace",{p_invoice_id:invoiceId});
    if(error)throw new Error("تعذر تحميل بيانات تعديل الفاتورة: "+error.message);
    const x=data&&typeof data==="object"?data:{};
    return {sourceType:x.sourceType||"",requestId:x.requestId||"",visitId:x.visitId||"",serviceCatalog:Array.isArray(x.serviceCatalog)?x.serviceCatalog:[],services:Array.isArray(x.services)?x.services:[],discount:x.discount&&typeof x.discount==="object"?x.discount:{type:"amount",value:0,amount:0},collection:x.collection&&typeof x.collection==="object"?x.collection:{},attachments:Array.isArray(x.attachments)?x.attachments:[]};
  }

  async function editWorkspace(invoiceId,options={}){
    if(!invoiceId)throw new Error("معرّف الفاتورة مطلوب.");
    const force=options===true||Boolean(options?.force);
    return loadWorkspace({kind:"editWorkspace",action:"edit",parts:["invoice",invoiceId],force,fetcher:()=>fetchEditWorkspaceFromNetwork(invoiceId)});
  }

  async function uploadCollectionAttachment(requestId,visitId,file){
    if(!file)return null;ensureOnline();
    if(!window.PetatoeAttachmentUpload)throw new Error('يلزم تحديث التطبيق لتسجيل المرفقات بأمان.');
    return window.PetatoeAttachmentUpload.upload({requestId,visitId,target:'execution',fileKind:'collection',file});
  }
  async function updateFullInvoice(payload){
    requireAction("edit");ensureOnline();
    if(!payload?.id)throw new Error("معرّف الفاتورة مطلوب.");
    const invoiceNumber=String(payload.invoiceNumber||"").trim(),invoiceDate=String(payload.invoiceDate||"").trim(),withoutInvoice=Boolean(payload.withoutInvoice),paymentMethod=String(payload.paymentMethod||"").trim(),discountType=payload.discountType==="percentage"?"percentage":"amount",discountValue=Math.max(0,Number(payload.discountValue||0));
    if(!withoutInvoice&&!invoiceNumber)throw new Error("رقم الفاتورة مطلوب أو اختر بدون فاتورة.");if(!invoiceDate)throw new Error("تاريخ الفاتورة مطلوب.");if(!paymentMethod)throw new Error("اختر طريقة الدفع.");if(!Array.isArray(payload.services)||!payload.services.length)throw new Error("أضف خدمة واحدة على الأقل.");
    const services=payload.services.map(x=>({request_service_id:x.requestServiceId||null,service_type_id:x.serviceTypeId,quantity:Number(x.quantity),unit_price:Number(x.unitPrice)}));
    if(services.some(x=>!x.service_type_id||!Number.isInteger(x.quantity)||x.quantity<1||!Number.isFinite(x.unit_price)||x.unit_price<0))throw new Error("راجع نوع الخدمة والعدد والسعر في جميع الخدمات.");
    const uploaded=[];
    try{
      if(payload.sourceType==="installation"&&payload.requestId&&Array.isArray(payload.newAttachments)){for(const file of payload.newAttachments)uploaded.push(await uploadCollectionAttachment(payload.requestId,payload.visitId||null,file))}
      const {data,error}=await db().rpc("update_sales_invoice_full_v1",{p_invoice_id:payload.id,p_invoice_number:withoutInvoice?null:invoiceNumber,p_invoice_date:invoiceDate,p_without_invoice:withoutInvoice,p_payment_method:paymentMethod,p_services:services,p_discount_type:discountType,p_discount_value:discountValue,p_collection_notes:String(payload.collectionNotes||"").trim()||null,p_removed_attachment_ids:Array.isArray(payload.removedAttachmentIds)?payload.removedAttachmentIds:[]});
      if(error)throw new Error("تعذر حفظ تعديل الفاتورة: "+error.message);
      const removedPaths=Array.isArray(data?.removedStoragePaths)?data.removedStoragePaths:[];
      let attachmentCleanupPending=false;
      if(removedPaths.length){
        try{const removal=await db().storage.from("installation-evidence").remove(removedPaths);attachmentCleanupPending=Boolean(removal.error)||!Array.isArray(removal.data)||removal.data.length!==removedPaths.length;}
        catch(_){attachmentCleanupPending=true;}
      }
      await invalidateCache();
      return {...(data||{}),attachmentCleanupPending};
    }catch(error){throw window.PetatoeAttachmentUpload?.retainedFailure?.(error,uploaded)||error}
  }

  async function updateInvoice(payload){
    requireAction("edit");ensureOnline();
    const invoiceNumber=String(payload?.invoiceNumber||"").trim(),invoiceDate=String(payload?.invoiceDate||"").trim(),withoutInvoice=Boolean(payload?.withoutInvoice),paymentMethod=String(payload?.paymentMethod||"").trim();
    if(!payload?.id)throw new Error("معرّف الفاتورة مطلوب.");if(!withoutInvoice&&!invoiceNumber)throw new Error("رقم الفاتورة مطلوب أو اختر بدون فاتورة.");if(!invoiceDate)throw new Error("تاريخ الفاتورة مطلوب.");if(payload?.sourceType==="installation"&&!paymentMethod)throw new Error("طريقة الدفع مطلوبة لفاتورة الموعد.");
    const {data,error}=await db().rpc("update_sales_invoice_registry_v2",{p_invoice_id:payload.id,p_invoice_number:withoutInvoice?null:invoiceNumber,p_invoice_date:invoiceDate,p_without_invoice:withoutInvoice,p_payment_method:payload?.sourceType==="installation"?paymentMethod:null});
    if(error)throw new Error("تعذر تعديل بيانات الفاتورة: "+error.message);
    await invalidateCache();
    return Array.isArray(data)?data[0]:data;
  }

  async function refreshActiveContexts(){
    if(navigator.onLine===false)return;
    const errors=[],entries=[...activeContexts.entries()].filter(([kind])=>visibleContext(kind));
    for(const [kind,entry] of entries){
      try{
        if(await namespace()!==entry.context.namespace){activeContexts.delete(kind);continue;}
        const next=await makeContext(kind,entry.action,entry.parts);
        if(next.key!==entry.context.key||next.epoch!==entry.context.epoch){
          await window.KYUMSmartCache?.remove?.(entry.context.key,{namespace:entry.context.namespace});
          activeContexts.set(kind,{...entry,context:next});
        }
        await fetchAndPersist(kind,next,entry.fetcher,{emit:true});
      }catch(error){errors.push(error);console.warn(`Sales invoices ${kind} sync refresh skipped:`,error)}
    }
    if(errors.length)throw errors[0];
  }

  if(window.KYUMSyncEngine?.register)window.KYUMSyncEngine.register("sales_invoices_read",()=>refreshActiveContexts(),{isActive:()=>visibleContext()});

  window.SalesInvoicesService={
    list,manualCatalog,createManual,createFromQuotation,createFromInstallationVisit,editWorkspace,updateFullInvoice,updateInvoice,
    invalidateCache,acceptsUpdate,
    getReadStatus:kind=>readStatus[kind]||null,
    refreshActiveContexts
  };
})();
