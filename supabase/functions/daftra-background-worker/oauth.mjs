// Dedicated tenant authentication; never return credentials or tokens to the browser.
export function createSourceOAuth({getCredentials,fetcher=fetch,now=Date.now,timeoutMs=8000}={}){
 let cached,expires=0,inflight;
 return async function getToken(){
  if(cached&&now()<expires)return cached;
  if(inflight)return inflight;
  inflight=(async()=>{const c=getCredentials();if(!c||['client_id','client_secret','username','password'].some(k=>typeof c[k]!=='string'||!c[k].trim()))return {ok:false,code:'SOURCE_OAUTH_CONFIG_HOLD'};
   const controller=new AbortController(),timer=setTimeout(()=>controller.abort(),timeoutMs);
   try{const response=await fetcher('https://petatoecare.daftra.com/v2/oauth/token',{method:'POST',headers:{Accept:'application/json','Content-Type':'application/x-www-form-urlencoded'},body:new URLSearchParams({...c,grant_type:'password',scope:''}),redirect:'error',cache:'no-store',signal:controller.signal});
    if(!response.ok)return {ok:false,code:'SOURCE_OAUTH_HTTP_'+response.status};
    if(!response.headers.get('content-type')?.includes('application/json'))return {ok:false,code:'SOURCE_OAUTH_FORMAT_HOLD'};
    const reader=response.body?.getReader();if(!reader)return {ok:false,code:'SOURCE_OAUTH_FORMAT_HOLD'};let raw='',size=0;const d=new TextDecoder();try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>65536){await reader.cancel();return {ok:false,code:'SOURCE_OAUTH_FORMAT_HOLD'};}raw+=d.decode(value,{stream:true});}raw+=d.decode();}finally{reader.releaseLock();}
    const b=JSON.parse(raw);if(String(b.token_type).toLowerCase()!=='bearer'||typeof b.access_token!=='string'||!b.access_token||/\s/.test(b.access_token)||!Number.isSafeInteger(Number(b.expires_in))||Number(b.expires_in)<=0)return {ok:false,code:'SOURCE_OAUTH_FORMAT_HOLD'};
    cached={ok:true,token:b.access_token};expires=now()+Math.max(0,Math.min(Number(b.expires_in)*1000-60000,3600000));return cached;
   }catch{return {ok:false,code:controller.signal.aborted?'SOURCE_OAUTH_TIMEOUT_HOLD':'SOURCE_OAUTH_NETWORK_HOLD'};}finally{clearTimeout(timer);}
  })();try{return await inflight;}finally{inflight=undefined;}
 };
}
