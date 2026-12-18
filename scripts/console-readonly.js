(async()=>{
 const {data,error}=await window.customerSupabase.rpc('daftra_p09_invoice_workspace');
 const reviewMethodReady=typeof window.InstallationsServiceSafe?.reviewDaftraIssueHandoff==='function';
 const safetyPass=!error&&reviewMethodReady&&data?.code==='P090607_INVOICE_WORKSPACE'&&data?.mode==='manual'&&data?.revision===4&&data?.dispatchAllowed===false&&Array.isArray(data?.queue)&&Array.isArray(data?.preview);
 console.log('P090607B_BROWSER_READONLY',JSON.stringify({safetyPass,reviewMethodReady,mode:data?.mode,revision:data?.revision,dispatchAllowed:data?.dispatchAllowed,queueCount:data?.queue?.length,previewCount:data?.preview?.length,error:error?.message||null},null,2));
})();
