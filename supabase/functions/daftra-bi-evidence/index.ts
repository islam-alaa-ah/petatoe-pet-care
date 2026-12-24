import {createSourceOAuth} from './oauth.mjs';
import {reviewPage} from './review.mjs';
const env=k=>Deno.env.get(k)||'';
const getToken=createSourceOAuth({getCredentials:()=>({client_id:env('DAFTRA_OAUTH_CLIENT_ID'),client_secret:env('DAFTRA_OAUTH_CLIENT_SECRET'),username:env('DAFTRA_OAUTH_USERNAME'),password:env('DAFTRA_OAUTH_PASSWORD')})});
const headers={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, apikey, x-client-info, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Cache-Control':'no-store, private','Content-Type':'application/json','X-Content-Type-Options':'nosniff'};
const reply=(v,status=200)=>new Response(JSON.stringify(v),{status,headers});
async function boundedJson(r,max){if(!r.ok||!r.headers.get('content-type')?.toLowerCase().includes('application/json'))throw Error('READ_HOLD');const reader=r.body?.getReader();if(!reader)throw Error('READ_HOLD');let bytes=0,raw='';const d=new TextDecoder();try{while(true){const {done,value}=await reader.read();if(done)break;bytes+=value.byteLength;if(bytes>max){await reader.cancel();throw Error('SIZE_HOLD')}raw+=d.decode(value,{stream:true})}return JSON.parse(raw+d.decode())}finally{reader.releaseLock()}}
Deno.serve(async request=>{
 if(request.method==='OPTIONS')return new Response(null,{status:204,headers});
 if(request.method!=='POST')return reply({code:'METHOD'},405);
 const auth=request.headers.get('Authorization');if(!auth?.startsWith('Bearer '))return reply({code:'DENIED'},401);
 try{
  if(Number(request.headers.get('Content-Length')||0)>1024)return reply({code:'INPUT'},400);
  const raw=await request.text();if(raw.length>1024)return reply({code:'INPUT'},400);
  let q;try{q=JSON.parse(raw)}catch{return reply({code:'INPUT'},400)}
  if(!q||Object.keys(q).sort().join(',')!=='kind,offset,year'||!['payments','returns'].includes(q.kind)||!Number.isInteger(q.year)||q.year<2025||q.year>2100||!Number.isInteger(q.offset)||q.offset<0||q.offset>100000)return reply({code:'INPUT'},400);
  const scope=async()=>{const r=await fetch(env('SUPABASE_URL')+'/rest/v1/rpc/daftra_bi_receipt_review_scope_v1',{method:'POST',headers:{Authorization:auth,apikey:env('SUPABASE_ANON_KEY'),'Content-Type':'application/json'},body:JSON.stringify({p_year:q.year,p_offset:q.offset,p_kind:q.kind}),signal:AbortSignal.timeout(10000)});if(!r.ok)throw Error('SCOPE_DENIED');return boundedJson(r,262144)};
  const s=await scope();if(s.version!==1||s.kind!==q.kind||s.year!==q.year||s.offset!==q.offset||s.fullCoverageProven!==false||!Array.isArray(s.rows)||s.rows.length>20||!Number.isSafeInteger(s.total))return reply({code:'SCOPE_HOLD'},409);
  const token=s.rows.some(x=>x.eligible)?await getToken():null;
  const read=async(kind,id)=>{
   if(!/^[1-9][0-9]{0,14}$/.test(id)||token?.ok!==true)throw Error('READ_HOLD');
   const u=new URL(kind==='payments'?'/api2/invoice_payments/'+id+'.json':'/v2/api/entity/refund_receipt/'+id+'/2','https://petatoecare.daftra.com');
   u.searchParams.set('request_branch_id','1');if(kind==='returns'){u.searchParams.set('mode','api');u.searchParams.set('version','2')}
   const r=await fetch(u,{method:'GET',headers:{Authorization:'Bearer '+token.token,Accept:'application/json'},redirect:'error',cache:'no-store',signal:AbortSignal.timeout(8000)});
   const x=await boundedJson(r,4194304);if(!x||x.success===false||(Object.hasOwn(x,'result')&&x.result!=='successful')||(Object.hasOwn(x,'code')&&Number(x.code)!==200))throw Error('READ_HOLD');
   if(kind==='payments'){if(x.result!=='successful'||Number(x.code)!==200)throw Error('READ_HOLD');return x.data?.InvoicePayment}
   return x.data??x;
  };
  const result=await reviewPage(s,read);const again=await scope();
  if(JSON.stringify(again)!==JSON.stringify(s))return reply({code:'SCOPE_CHANGED'},409);
  return reply(result);
 }catch(e){return reply({code:e?.message==='SCOPE_DENIED'?'DENIED':'READ_HOLD'},e?.message==='SCOPE_DENIED'?403:503)}
});
