// Run ONLY after successful installation and verified Edge deployment.
// The confirmation applies solely to creating the local link for Becky 557.
(async()=>{
 const client=window.customerSupabase;
 if(!client?.auth||!client?.functions)throw Error('PILOT_CLIENT_MISSING');
 const u=await client.auth.getUser();
 if(u.error||u.data?.user?.id!=='49d86d35-3cb9-49dd-9c59-ed6edcc8a3aa')throw Error('PILOT_ACTOR_HOLD');
 const issueRequestId='536a223a-101a-4d69-8880-1a60835125fc';
 const invoke=async(action)=>{
  const {data,error}=await client.functions.invoke('daftra-connection',{body:{action,issueRequestId}});
  if(error)throw Error('PILOT_REQUEST_HOLD: '+error.message);
  console.log('P090607D_PILOT_CUSTOMER_LINK',JSON.stringify(data,null,2));
  if(data?.code!=='P090607D_PILOT_CUSTOMER_LINK'||data.dispatchAllowed!==false||data.invoiceWrites!==0||data.paymentWrites!==0||data.daftraWrites!==0)throw Error('PILOT_RESPONSE_HOLD');
  return data;
 };
 const preview=await invoke('pilot_customer_link_review');
 if(preview.status==='VERIFIED'&&preview.linkSaved===true)return;
 if(preview.status!=='REVIEW_READY'||preview.customerRemoteVerified!==true||preview.matchCount!==1||preview.localWriteAttempts!==0)return;
 if(!window.confirm('ربط Becky Williams مع عميل دفترة 557 فقط؟ لن يتم إصدار فاتورة أو تحصيل.'))return;
 const saved=await invoke('pilot_customer_link_save');
 if(saved.status!=='VERIFIED'||saved.linkSaved!==true)console.warn('HOLD: راجع النتيجة. لا تكرر الحفظ تلقائيا.');
})().catch(e=>console.error(e.message));
