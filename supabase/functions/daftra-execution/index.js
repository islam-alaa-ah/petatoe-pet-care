// P09.13: first deployed general entrypoint. Read-only until verified financial finalization is implemented. No financial writes.
function createExecutionHandler({authenticate,readStatus,recover}) {
 const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
 const revision=v=>Number.isSafeInteger(v)&&v>=0;
 const states=["none","reserved","sent_unknown","hold","remote_verified","complete"];
 const stop=(reason,http=409,extra={})=>({http,data:{buildTag:"P0913_EXECUTION_READ_ONLY_V1",status:"HOLD",reason,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false,...extra}});
 const valid=s=>s&&["manual","simulation","live"].includes(s.mode)&&revision(s.revision)&&typeof s.enabled==="boolean"&&typeof s.queueState==="string"&&s.ledger&&typeof s.ledger.reason==="string";
 const summary=s=>({mode:s.mode,revision:s.revision,activationEnabled:s.enabled,queueState:s.queueState,ledgerState:states.includes(s.ledger.ledgerState)?s.ledger.ledgerState:"unknown",ledgerRevision:revision(s.ledger.ledgerRevision)?s.ledger.ledgerRevision:null,storedPlanIntegrityVerified:s.ledger.reason==="STORED_PLAN_INTEGRITY_PASS"});
 return async (body,authorization)=>{
  if(typeof authorization!=="string"||!/^Bearer [^\s]+$/.test(authorization))return stop("AUTH_REQUIRED",401);
  if(!body||typeof body!=="object"||Array.isArray(body)||Object.keys(body).sort().join(",")!=="action,issueId,revision"||!["status","recover","issue"].includes(body.action)||!uuid(body.issueId)||!revision(body.revision))return stop("INPUT_HOLD",400);
  try{
   const actor=await authenticate(authorization);
   if(!uuid(actor))return stop("DENIED",403);
   const s=await readStatus(actor,body.issueId,body.revision);
   if(!valid(s)||s.revision!==body.revision)return stop("SCOPE_OR_REVISION_HOLD");
   const info=summary(s);
   if(body.action==="status")return {http:200,data:{...stop("STATUS_READ_ONLY",200,info).data,status:"READ_ONLY"}};
   if(body.action==="issue")return stop(s.mode!=="live"||!s.enabled?"LIVE_NOT_AUTHORIZED":"GENERAL_FINALIZATION_NOT_VERIFIED",409,info);
   const l=s.ledger,p=l.plan;
   if(!info.storedPlanIntegrityVerified||!["sent_unknown","hold","remote_verified","complete"].includes(l.ledgerState)||!uuid(l.operationId)||!revision(l.ledgerRevision)||typeof l.fingerprint!=="string"||!/^[a-f0-9]{64}$/.test(l.fingerprint)||p?.issueRequestId!==body.issueId||!uuid(p.requestId)||!uuid(p.anchorVisitId))return stop("RECOVERY_SCOPE_HOLD",409,info);
   const result=await recover(authorization,p.requestId,p.anchorVisitId);
   if(!result||result.code!=="P09_FINANCIAL_RECOVERY_REVIEW"||result.requestId!==p.requestId||result.visitId!==p.anchorVisitId||result.mode!==s.mode||result.revision!==s.revision||result.ledgerState!==l.ledgerState||result.writeAttempts!==0||result.dispatchAllowed!==false||result.localConfirmationAllowed!==false||result.retryAllowed!==false)return stop("RECOVERY_RESPONSE_HOLD",409,info);
   const after=await readStatus(actor,body.issueId,body.revision);
   if(!valid(after)||after.mode!==s.mode||after.revision!==s.revision||after.enabled!==s.enabled||after.queueState!==s.queueState||after.ledger.reason!==l.reason||after.ledger.operationId!==l.operationId||after.ledger.fingerprint!==l.fingerprint||after.ledger.ledgerState!==l.ledgerState||after.ledger.ledgerRevision!==l.ledgerRevision||after.ledger.remoteId!==l.remoteId)return stop("RECOVERY_LEDGER_CHANGED",409,info);
   const flags={};for(const k of ["remoteReadComplete","contentMatch","paymentContentMatch","zatcaVerified","linkedDocumentsVerified","lifecycleVerified"])flags[k]=result[k]===true;
   return {http:200,data:{...stop("RECOVERY_REVIEW_ONLY",200,{...info,...flags,financialPostingVerified:false,ledgerAdvanceAllowed:false}).data,status:"REVIEW_REQUIRED"}};
  }catch{return stop("AUTH_SCOPE_OR_UPSTREAM_HOLD",403);}
 };
}

const origin="https://islam-alaa-ah.github.io";
const headers={"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS","Cache-Control":"no-store","Vary":"Origin"};
const env=k=>Deno.env.get(k)||"";
async function limitedJson(response,max=262144){
 const reader=response.body?.getReader();if(!reader)throw Error("BODY");
 let size=0,raw="";const decoder=new TextDecoder("utf-8",{fatal:true});
 try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>max){await reader.cancel();throw Error("SIZE");}raw+=decoder.decode(value,{stream:true});}raw+=decoder.decode();return JSON.parse(raw);}finally{reader.releaseLock();}
}
function config(){
 const base=env("SUPABASE_URL"),anon=env("SUPABASE_ANON_KEY"),service=env("SUPABASE_SERVICE_ROLE_KEY");
 if(!base||!anon||!service||new URL(base).protocol!=="https:")throw Error("CONFIG");
 return {base:base.replace(/\/$/,""),anon,service};
}
async function call(path,{token,key,body,timeout=12000}){
 const {base}=config();const r=await fetch(base+path,{method:body===undefined?"GET":"POST",headers:{Authorization:token,apikey:key,Accept:"application/json","Content-Type":"application/json"},...(body===undefined?{}:{body:JSON.stringify(body)}),redirect:"error",cache:"no-store",signal:AbortSignal.timeout(timeout)});
 if(!r.ok){await r.body?.cancel();throw Error("UPSTREAM");}
 return limitedJson(r);
}
const handler=createExecutionHandler({
 authenticate:async token=>{const {anon}=config();const user=await call("/auth/v1/user",{token,key:anon});return user?.id;},
 readStatus:async (actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0913_execution_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_action:"status",p_revision:revision}});},
 recover:async (token,requestId,visitId)=>{const {anon}=config();return call("/functions/v1/daftra-connection",{token,key:anon,body:{action:"financial_recovery_preflight",requestId,visitId},timeout:45000});}
});
Deno.serve(async req=>{
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers});
 const reply=(data,status)=>Response.json(data,{status,headers});
 const failure={status:"HOLD",reason:"INPUT_HOLD",writeAttempts:0,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false};
 if(req.method!=="POST")return reply(failure,405);
 if(!req.headers.get("content-type")?.toLowerCase().includes("application/json")||Number(req.headers.get("content-length")||0)>1024)return reply(failure,400);
 try{const body=await limitedJson(req,1024);const r=await handler(body,req.headers.get("authorization"));return reply(r.data,r.http);}catch{return reply(failure,400);}
});
