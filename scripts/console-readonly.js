(async()=>{
 const {data,error}=await window.customerSupabase.rpc('daftra_p09_invoice_workspace');
 const safetyPass=!error&&data?.code==='P090607_INVOICE_WORKSPACE'&&data.mode==='manual'&&data.revision===4&&data.dispatchAllowed===false&&Array.isArray(data.queue)&&Array.isArray(data.preview)&&data.preview.every(x=>x.status==='preview_only');
 console.log('P090607_WORKSPACE_LIVE',JSON.stringify({safetyPass,mode:data?.mode,revision:data?.revision,dispatchAllowed:data?.dispatchAllowed,queueCount:data?.queue?.length,previewCount:data?.preview?.length,error:error?.message||null},null,2));
})();
