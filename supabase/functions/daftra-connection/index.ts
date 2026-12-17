import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { createConnectionHandler } from './core.mjs';
import { createSourceOAuth } from './oauth.mjs';
const getSourceToken=createSourceOAuth({getCredentials:()=>({client_id:Deno.env.get('DAFTRA_OAUTH_CLIENT_ID'),client_secret:Deno.env.get('DAFTRA_OAUTH_CLIENT_SECRET'),username:Deno.env.get('DAFTRA_OAUTH_USERNAME'),password:Deno.env.get('DAFTRA_OAUTH_PASSWORD')})});
Deno.serve(createConnectionHandler({
 authenticate:async (authorization:string)=>{
  const url=Deno.env.get('SUPABASE_URL'),anon=Deno.env.get('SUPABASE_ANON_KEY');
  if(!url||!anon)throw Error('CONFIG_HOLD');
  const caller=createClient(url,anon,{global:{headers:{Authorization:authorization}},auth:{persistSession:false,autoRefreshToken:false}});
  const {data,error}=await caller.auth.getUser(authorization.slice(7));
  return error||!data.user?null:caller;
 },
 readScope:(caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>caller.rpc('daftra_p09_connection_scope',args),
 readCustomerScope:(caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>caller.rpc('daftra_p09_customer_scope',args),
 readRemoteDuplicateScope:(caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>caller.rpc('daftra_p09_remote_duplicate_scope',args),
 readLedgerPlanScope:(caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>caller.rpc('daftra_p09_ledger_plan_scope',args),
 readDuplicateScope:(caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>caller.rpc('daftra_p09_duplicate_scope',args),
 readInvoiceScope:(caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>caller.rpc('daftra_p09_invoice_scope',args),
 readConnectionScope:(caller:ReturnType<typeof createClient>)=>caller.rpc('daftra_p09_connection_check_scope'),
 getKey:()=>Deno.env.get('DAFTRA_API_KEY'),
 getSourceToken
}));
