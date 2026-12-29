// P09.03E: signed scheduled ticks; probe is separately token-authenticated.
import { timingSafeEqual, createHmac } from 'node:crypto';
import { reconcile, reader } from './reconcile.mjs';
import { readPage } from './read.mjs';
const hex=/^[0-9a-f]{64}$/;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const equal=(a:string,b:string)=>hex.test(a)&&hex.test(b)&&timingSafeEqual(new TextEncoder().encode(a),new TextEncoder().encode(b));
const reply=(code:string,status:number)=>new Response(JSON.stringify({code}),{status,headers:{'Content-Type':'application/json','Cache-Control':'no-store'}});
export function handler(env:(name:string)=>string|undefined, request:typeof fetch=fetch, now=()=>Date.now()){
 return async(req:Request):Promise<Response>=>{
  if(req.method!=='POST')return reply('method_not_allowed',405);
  const secret=env('DAFTRA_BG_WORKER_TOKEN');if(!secret||!hex.test(secret))return reply('worker_not_configured',503);
  let action='probe';try{const raw=await req.text();if(raw.length>128)return reply('bad_action',400);const b=JSON.parse(raw);if(!b||typeof b!=='object'||Array.isArray(b))return reply('bad_action',400);const k=Object.keys(b);if(k.length===1&&['tick','delta'].includes(b.action))action=b.action;else if(k.length!==0)return reply('bad_action',400);}catch{return reply('bad_action',400);}
  let nonce='';
  if(action==='probe'){if(!equal(secret,req.headers.get('x-petatoe-worker-token')??''))return reply('unauthorized',401);}
  else {const ts=req.headers.get('x-petatoe-worker-ts')??'',sig=req.headers.get('x-petatoe-worker-signature')??'';nonce=req.headers.get('x-petatoe-worker-nonce')??'';if(!/^\d{10}$/.test(ts)||!uuid.test(nonce)||Math.abs(Math.floor(now()/1000)-Number(ts))>60||!equal(createHmac('sha256',secret).update(action+':'+ts+':'+nonce).digest('hex'),sig))return reply('unauthorized',401);}
  const url=env('SUPABASE_URL'),key=env('SUPABASE_SERVICE_ROLE_KEY');if(!url||!key)return reply('server_unavailable',503);
  async function rpc(name:string,body:unknown){const endpoint=new URL('/rest/v1/rpc/'+name,url);if(endpoint.protocol!=='https:')throw Error('scheme');const res=await request(endpoint,{method:'POST',headers:{apikey:key!,Authorization:`Bearer ${key}`,'Content-Type':'application/json',Accept:'application/json'},body:JSON.stringify(body),redirect:'error',signal:AbortSignal.timeout(8000)});if(!res.ok)throw Error('rpc');return await res.json();}
  if(action==='probe'){try{const r=await rpc('daftra_p09_bg_probe_fast',{});return r?.code==='worker_probe_ok'?reply('worker_probe_ok',200):reply('worker_probe_hold',409);}catch{return reply('probe_rpc_failed',503);}}
  const daftraKey=env('DAFTRA_API_KEY');if(!daftraKey?.trim())return reply('not_configured',503);
  async function scheduleDelta(runId:string){
    const run=async()=>{
     const payload={p_run:runId,p_generation:null,p_result:null};
     let generation=null;
     try{
      const state=await rpc('daftra_p0933d_delta',payload);
      if(state?.done)return;
      if(!Number.isSafeInteger(state?.generation))throw Error('checkpoint');
      generation=state.generation;
      const result=await reconcile(state,reader(daftraKey,request,env),(lookup:string[])=>rpc('daftra_p0933d_delta',{...payload,p_generation:generation,p_result:{lookup}}));
      const saved=await rpc('daftra_p0933d_delta',{...payload,p_generation:generation,p_result:result});
      if(!saved?.done)throw Error('save');
     }catch(e){
      const code=e instanceof Error&&/^(id|money|stamp|duplicate|invoice|payment|field|branch|page|sort|count|overflow|detail|parent|staff|size|route|number|lookup|mismatch|oauth|[a-z]+http[0-9]+|LINKED_SYNC_[A-Z_]+|rpc|save|checkpoint)$/.test(e.message)?e.message:'network_or_format';
      console.warn('P0933D_DELTA_'+code);
      if(generation!==null)await rpc('daftra_p0933d_delta',{...payload,p_generation:generation,p_result:{error:code}}).catch(()=>{});
     }
    };
    if(typeof EdgeRuntime!=='undefined')EdgeRuntime.waitUntil(run());else await run();
   }

  if(action==='delta'){
   const rid=await rpc('daftra_p0933d_delta_retry',{p_nonce:nonce});
   if(!uuid.test(rid))return reply('stale',409);
   await scheduleDelta(rid);return reply('accepted',200);
  }
  let c;try{c=await rpc('daftra_p09_bg_claim_fast',{p_nonce:nonce});}catch{return reply('claim_unconfirmed',503);}
  if(c?.code==='idle')return reply('idle',200);if(['busy','hold','stale'].includes(c?.code))return reply(c.code,409);if(c?.code==='cooldown')return reply('cooldown',429);
  const j=c?.job;if(c?.code!=='claimed'||typeof j?.id!=='string'||!uuid.test(j.id)||!Number.isSafeInteger(j.page)||j.page<1||j.page>10000||!['full','recent'].includes(j.scope)||!j.to_date)return reply('claim_unconfirmed',503);
  let r:any,anchor:number|null=null,anchorTotal:number|null=null;
  try{
   if(j.page>1){const prev=await readPage(daftraKey,{...j,page:j.page-1},request,6000);if(prev.code!=='ok'){r=prev;}else{anchor=prev.rows.at(-1)?.external_id??null;anchorTotal=prev.total;if(anchor!==j.last_external_id||anchorTotal!==j.upstream_total)r={code:'upstream_page_shift',attempts:prev.attempts};}}
   if(!r)r=await readPage(daftraKey,j,request,6000);
  }catch{return reply('read_unconfirmed',503);}
  if(r.code==='upstream_format'&&r.diagnostic)console.warn(JSON.stringify({event:'DAFTRA_READ_FORMAT',run_id:j.id,page:j.page,field:r.diagnostic.field,external_id:r.diagnostic.external_id}));
  let f;try{f=await rpc('daftra_p09_bg_finish_fast',{p_id:j.id,p_code:r.code,p_attempts:r.attempts,p_rows:r.code==='ok'?r.rows:[],p_more:r.code==='ok'?r.has_more:false,p_total:r.code==='ok'?r.total:null,p_anchor:anchor,p_anchor_total:anchorTotal});}catch{return reply('finish_unconfirmed',503);}
  if(f?.confirmed!==true||f.id!==j.id||f.page!==j.page||typeof f.complete!=='boolean'||!Number.isSafeInteger(f.next_page))return reply('finish_unconfirmed',503);
  if(f.code==='ok'&&r.code==='ok'&&((f.complete&&f.state==='complete'&&f.next_page===j.page)||(!f.complete&&['armed','paused'].includes(f.state)&&f.next_page===j.page+1))){
   if(f.complete)await scheduleDelta(j.id);
   return reply(f.complete?'complete':'page_ok',200);
  }
  if(f.code==='upstream_rate'&&f.state==='armed'&&f.next_page===j.page)return reply('rate_backoff',429);
  if(f.state==='hold'&&f.next_page===j.page&&[r.code,'upstream_page_shift'].includes(f.code)&&f.code!=='ok')return reply('hold',409);
  return reply('finish_unconfirmed',503);
 };
}
Deno.serve(handler(name=>Deno.env.get(name)));
