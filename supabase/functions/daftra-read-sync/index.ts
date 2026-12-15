import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { readPage } from "./read.mjs";
const headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS","Content-Type":"application/json","Cache-Control":"no-store"};
const reply=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers});
Deno.serve(async req=>{
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 if(req.method!=='POST')return reply({code:'method_not_allowed'},405);
 const token=req.headers.get('Authorization');if(!token?.startsWith('Bearer '))return reply({code:'unauthorized'},401);
 try{
  const url=Deno.env.get('SUPABASE_URL'),anon=Deno.env.get('SUPABASE_ANON_KEY'),service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');if(!url||!anon||!service)return reply({code:'server_unavailable'},503);
  const caller=createClient(url,anon,{global:{headers:{Authorization:token}},auth:{persistSession:false,autoRefreshToken:false}});
  const {data:user,error:authError}=await caller.auth.getUser(token.slice(7).trim());if(authError||!user.user)return reply({code:'unauthorized'},401);
  const {data:allowed,error:guardError}=await caller.rpc('daftra_p09_read_authorize');if(guardError||allowed!==true)return reply({code:'forbidden'},403);
  // Accept only the action; the server selects the scope/window/page, never the client.
  let payload;try{const raw=await req.text();if(raw.length>256)return reply({code:'bad_action'},400);payload=JSON.parse(raw);}catch{return reply({code:'bad_action'},400);}
  if(!payload||!['next','recent','full'].includes(payload.action)||Object.keys(payload).length!==3||!Number.isSafeInteger(payload.cycle)||payload.cycle<1||!Number.isSafeInteger(payload.page)||payload.page<1||payload.page>10000)return reply({code:'bad_action'},400);
  const admin=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}});
  const {data:job,error}=await admin.rpc('daftra_p09_read_reserve',{p_actor:user.user.id,p_action:payload.action,p_cycle:payload.cycle,p_page:payload.page});if(error||!job?.id)return reply({code:error?.message==='DAFTRA_READ_COOLDOWN'?'cooldown':error?.message==='DAFTRA_READ_BUSY'?'busy':error?.message==='DAFTRA_READ_ACTION'?'bad_action':error?.message==='DAFTRA_READ_STALE'?'stale':'reserve_failed'},error?.message==='DAFTRA_READ_COOLDOWN'?429:409);
  const result=await readPage(Deno.env.get('DAFTRA_API_KEY'),job);
  const {data:finished,error:finishError}=await admin.rpc('daftra_p09_read_finish',{p_id:job.id,p_code:result.code,p_attempts:result.attempts,p_rows:result.rows??[],p_more:result.has_more??false,p_total:result.total??null});
  if(finishError||typeof finished!=='string')return reply({code:'result_not_recorded'},503);
  return reply({code:finished,id:job.id});
 }catch{return reply({code:'server_unavailable'},503);}
});
