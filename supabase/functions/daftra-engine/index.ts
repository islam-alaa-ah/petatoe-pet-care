import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { probe } from "./probe.mjs";
const headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS","Content-Type":"application/json","Cache-Control":"no-store"};
const reply=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers});
Deno.serve(async req=>{
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 if(req.method!=='POST')return reply({code:'method_not_allowed'},405);
 const token=req.headers.get('Authorization');if(!token?.startsWith('Bearer '))return reply({code:'unauthorized'},401);
 try {
  const url=Deno.env.get('SUPABASE_URL'),anon=Deno.env.get('SUPABASE_ANON_KEY'),service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if(!url||!anon||!service)return reply({code:'server_unavailable'},503);
  const caller=createClient(url,anon,{global:{headers:{Authorization:token}},auth:{persistSession:false,autoRefreshToken:false}});
  const {data:user,error:authError}=await caller.auth.getUser(token.slice(7).trim());if(authError||!user.user)return reply({code:'unauthorized'},401);
  // Ignore client input entirely; only this fixed diagnostic exists.
  const {data:id,error}=await caller.rpc('daftra_p09_probe_reserve');
  if(error||typeof id!=='string')return reply({code:error?.code==='42501'?'forbidden':error?.message==='DAFTRA_PROBE_COOLDOWN'?'cooldown':'reserve_failed'},error?.code==='42501'?403:error?.message==='DAFTRA_PROBE_COOLDOWN'?429:503);
  const result=await probe(Deno.env.get('DAFTRA_API_KEY'));
  const admin=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}});
  const {data:finished,error:finishError}=await admin.rpc('daftra_p09_probe_finish',{p_id:id,p_code:result});
  if(finishError||finished!==true)return reply({code:'result_not_recorded'},503);
  return reply({code:result,id});
 }catch{return reply({code:'server_unavailable'},503);}
});
