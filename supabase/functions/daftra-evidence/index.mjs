import {createHmac,timingSafeEqual,createHash} from 'node:crypto';
import {createSourceOAuth} from '../daftra-execution/oauth.mjs';
import {createPaidServiceTransport} from '../daftra-execution/production-transport.mjs';
import {canonicalStockCoverage} from '../daftra-execution/expanded-execution.mjs';
import {canonicalLinkedRows} from '../daftra-execution/historical-linked-coverage.mjs';
async function limitedJson(response,max=262144){
 const reader=response.body?.getReader();if(!reader)throw Error("BODY");
 let size=0,raw="";const decoder=new TextDecoder("utf-8",{fatal:true});
 try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>max){await reader.cancel();throw Error("SIZE");}raw+=decoder.decode(value,{stream:true});}raw+=decoder.decode();return JSON.parse(raw);}finally{reader.releaseLock();}
}

export function handler(env,fetcher=fetch,now=Date.now){
 return async req=>{
  const reply=(code,status=200)=>Response.json({code},{status});
  const ts=req.headers.get('x-ts'),nonce=req.headers.get('x-nonce'),sig=req.headers.get('x-signature'),key=env('DAFTRA_BG_WORKER_TOKEN');
  if(req.method!=='POST'||!key||!/^\d{10}$/.test(ts)||Math.abs(now()/1000-Number(ts))>60||
    !/^[0-9a-f-]{36}$/.test(nonce)||!/^[a-f0-9]{64}$/.test(sig)||
    !timingSafeEqual(createHmac('sha256',key).update('evidence:'+ts+':'+nonce).digest(),Uint8Array.from(sig.match(/../g),v=>parseInt(v,16))))return reply('DENIED',401);
  const rpc=async(action,payload=null)=>{
   const service=env('SUPABASE_SERVICE_ROLE_KEY');
   const r=await fetcher(env('SUPABASE_URL')+'/rest/v1/rpc/daftra_p0926_evidence',{method:'POST',redirect:'error',
    headers:{apikey:service,Authorization:'Bearer '+service,'Content-Type':'application/json'},
    body:JSON.stringify({p_nonce:nonce,p_action:action,p_payload:payload}),signal:AbortSignal.timeout(9000)});
   if(!r.ok)throw Error('RPC');return r.json();
  };
  let claimed=false,stage='AUTH';
  try{
   if(await rpc('claim')!=='claimed')return reply('DENIED',403);
   claimed=true;
   const credentials=Object.fromEntries(['client_id','client_secret','username','password'].map(k=>[k,env('DAFTRA_OAUTH_'+k.toUpperCase())]));
   const norm=x=>String(x??'').trim().toLowerCase();
   if(!Object.values(credentials).every(x=>norm(x)))return reply(await rpc('CONFIG_HOLD'));
   const getToken=createSourceOAuth({getCredentials:()=>credentials,fetcher});
   const auth=await getToken();if(!auth.ok)throw Error('AUTH');
   const get=async path=>{
    const r=await fetcher('https://petatoecare.daftra.com/v2/api/entity/'+path,{method:'GET',redirect:'error',headers:{Authorization:'Bearer '+auth.token,Accept:'application/json'},signal:AbortSignal.timeout(8000)});
    if(!r.ok){stage+='_'+r.status;throw Error('READ');}return limitedJson(r,2097152);
   };
   const failures=[];
   let identity;
   try{
   stage='STAFF';const body=await get('staff/3/1');
   const data=body?.data??body;
   const staff=Array.isArray(data)?(data.length===1?data[0]:null):(data.staff??data.Staff??data);
   const check=(ok,field)=>{if(!ok){stage='STAFF_'+field;throw Error('STAFF');}};
   check(String(staff?.id)==='3','ID');
   check(String(staff.branch_id)==='1','BRANCH');
   check(staff.active===true||String(staff.active)==='1','ACTIVE');
   check(String(staff.role_id)==='4','ROLE');
   check(norm(staff.email_address)&&norm(staff.email_address)===norm(credentials.username),'IDENTITY');
   identity=createHash('sha256').update(norm(staff.email_address)).digest('hex');
   }catch{failures.push(stage);}
   const permissions=[];
   try{
   stage='ROLE';const ids=new Set();let total,pages;
   for(let page=1;page<=30;page++){
    const b=await get('role_permission/list/1?page='+page+'&per_page=100'),p=b.pagination??b;
    total??=Number(p.total);pages??=Number(p.last_page);
    if(Number(p.current_page)!==page||Number(p.total)!==total||Number(p.last_page)!==pages||!Array.isArray(b.data)||!b.data.length||pages>30)throw Error('PAGES');
    for(const row of b.data){
     if(!row.id||ids.has(String(row.id)))throw Error('DUPLICATE');ids.add(String(row.id));
     if(String(row.role_id)==='4')permissions.push(Number(row.permission_id));
    }
    if(page===pages)break;
   }
   if(!Number.isSafeInteger(pages)||pages<1||ids.size!==total||permissions.length<6)throw Error('INCOMPLETE');
   }catch{failures.push(stage);}
   const transport=createPaidServiceTransport({getToken,readJson:limitedJson,fetcher:(url,opts)=>{
    if((opts?.method??'GET')!=='GET')throw Error('READ_ONLY');
    return fetcher(url,opts);
   }});
   let linked,stores;
   try{linked=await transport.readBranchLinkedDocuments();}catch{failures.push('LINKED');}
   try{stores=await Promise.all(['1','2','3'].map(async id=>canonicalStockCoverage(id,await transport.readStockCoverage(id))));
   }catch{if(failures.length)failures.push('STOCK');}
   if(failures.length){stage=failures.join('_');throw Error('INCOMPLETE');}
   stage='SAVE';const result=await rpc('save',{source:'integration_readback',identity,permissions,refunds:canonicalLinkedRows(linked.refunds,6),credits:canonicalLinkedRows(linked.credits,5),stores});
   if(result!=='VERIFIED')return reply(await rpc('BASELINE_HOLD'));
   return reply(result);
  }catch{
   if(claimed)await rpc('READ_HOLD').catch(()=>{});
   return reply('READ_HOLD_'+stage,503);
  }
 };
}
if(import.meta.main)Deno.serve(handler(k=>Deno.env.get(k)));
