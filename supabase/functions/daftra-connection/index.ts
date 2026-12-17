import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { createConnectionHandler } from './core.mjs';
Deno.serve(createConnectionHandler({
 authenticate:async (authorization:string)=>{
  const url=Deno.env.get('SUPABASE_URL'),anon=Deno.env.get('SUPABASE_ANON_KEY');
  if(!url||!anon)throw Error('CONFIG_HOLD');
  const caller=createClient(url,anon,{global:{headers:{Authorization:authorization}},auth:{persistSession:false,autoRefreshToken:false}});
  const {data,error}=await caller.auth.getUser(authorization.slice(7));
  return error||!data.user?null:caller;
 },
 readScope:(caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>caller.rpc('daftra_p09_connection_scope',args),
 readConnectionScope:(caller:ReturnType<typeof createClient>)=>caller.rpc('daftra_p09_connection_check_scope'),
 getKey:()=>Deno.env.get('DAFTRA_API_KEY'),
 getSourceToken:()=>Deno.env.get('DAFTRA_SOURCE_OAUTH_TOKEN')
}));
