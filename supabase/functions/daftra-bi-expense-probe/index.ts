import {createHmac,timingSafeEqual} from 'node:crypto';
import {Buffer} from 'node:buffer';
import {createProbe} from './probe.mjs';
async function readJson(r){
 const reader=r.body?.getReader();if(!reader)throw Error('READ_HOLD');
 const decoder=new TextDecoder();let raw='',size=0;
 try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>4194304){await reader.cancel();throw Error('SIZE_HOLD');}raw+=decoder.decode(value,{stream:true});}return JSON.parse(raw+decoder.decode());}finally{reader.releaseLock();}
}
const probe=createProbe({env:k=>Deno.env.get(k),now:Date.now,sign:(secret,msg)=>createHmac('sha256',secret).update(msg).digest('hex'),equal:(a,b)=>timingSafeEqual(Buffer.from(a,'hex'),Buffer.from(b,'hex')),fetcher:fetch,readJson,timeout:()=>AbortSignal.timeout(15000)});
Deno.serve(async req=>{const r=await probe(req);return new Response(JSON.stringify(r.body),{status:r.status,headers:{'Content-Type':'application/json','Cache-Control':'no-store, private','X-Content-Type-Options':'nosniff'}});});
