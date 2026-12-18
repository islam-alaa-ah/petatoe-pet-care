import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { createConnectionHandler } from './core.mjs';
import { createSourceOAuth } from './oauth.mjs';
// Only the authenticated actor can access the fixed pilot. Recheck the existing
// user-scoped gate before each service-role RPC. Never expose server credentials.
async function pilotLinkRpc(caller:ReturnType<typeof createClient>,authorization:string,hash:string|null,count:number|null){
 const {data:auth,error:authError}=await caller.auth.getUser(authorization.slice(7));
 if(authError||auth.user?.id!=='49d86d35-3cb9-49dd-9c59-ed6edcc8a3aa')throw Error('PILOT_ACTOR_HOLD');
 const {data:gate,error:gateError}=await caller.rpc('daftra_p09_connection_check_scope');
 if(gateError||gate?.code!=='P09_CONNECTION_CHECK_SCOPE'||gate.mode!=='manual'||gate.revision!==4||gate.dispatchAllowed!==false)throw Error('PILOT_GATE_HOLD');
 const url=Deno.env.get('SUPABASE_URL'),key=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
 if(!url||!key)throw Error('CONFIG_HOLD');
 const server=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data,error}=await server.rpc('daftra_p090607d_pilot_customer_link',{p_actor:auth.user.id,p_expected_review_hash:hash,p_scanned_count:count});
 if(error)throw Error('PILOT_LINK_RPC_HOLD');return data;
}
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
 // Service-only RPC; user scope is checked by core before this callback. Recheck before and after.
 readPrivateInvoicePlan:async (caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>{
  const gate=async()=>{const {data,error}=await caller.rpc('daftra_p09_ledger_plan_scope',args);if(error||data?.code!=='P09_LEDGER_PLAN_SCOPE'||data.requestId!==args.p_request||data.visitId!==args.p_visit||data.mode!=='manual'||data.revision!==4||data.dispatchAllowed!==false||data.storedPlanIntegrityVerified!==true||data.planReason!=='STORED_PLAN_INTEGRITY_PASS'||data.ledgerOperationCount!==1||!['sent_unknown','hold','remote_verified','complete'].includes(data.ledgerState))throw Error('PRIVATE_SCOPE_HOLD');return data.ledgerState;};
  const state=await gate();const url=Deno.env.get('SUPABASE_URL'),key=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');if(!url||!key)throw Error('CONFIG_HOLD');
  const server=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
  const result=await server.rpc('daftra_p09_private_invoice_plan',args);
  if(await gate()!==state||result.data?.ledgerState!==state)throw Error('PRIVATE_SCOPE_HOLD');
  return result;
 },
 readDuplicateScope:(caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>caller.rpc('daftra_p09_duplicate_scope',args),
 readCollectionEvidenceScope:(caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>caller.rpc('daftra_p09_collection_evidence_scope',args),
 readInvoiceScope:(caller:ReturnType<typeof createClient>,args:{p_request:string,p_visit:string})=>caller.rpc('daftra_p09_invoice_scope',args),
 readConnectionScope:(caller:ReturnType<typeof createClient>)=>caller.rpc('daftra_p09_connection_check_scope'),
 readPilotLinkScope:(caller:ReturnType<typeof createClient>,token:string)=>pilotLinkRpc(caller,token,null,null),
 savePilotLink:(caller:ReturnType<typeof createClient>,token:string,hash:string,count:number)=>pilotLinkRpc(caller,token,hash,count),
 getKey:()=>Deno.env.get('DAFTRA_API_KEY'),
 getSourceToken
}));
