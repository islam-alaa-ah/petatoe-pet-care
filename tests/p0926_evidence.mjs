import assert from 'node:assert/strict';
import {createHmac} from 'node:crypto';
import {handler} from '../supabase/functions/daftra-evidence/index.mjs';
const env={DAFTRA_BG_WORKER_TOKEN:'test-only',SUPABASE_URL:'https://example.invalid',DAFTRA_OAUTH_USERNAME:'issuer'};
const now=()=>1800000000000, ts='1800000000', n='a'.repeat(36);
const request=(secret='test-only')=>new Request('https://example.invalid',{method:'POST',headers:{'x-nonce':n,'x-ts':ts,'x-signature':createHmac('sha256',secret).update('evidence:'+ts+':'+n).digest('hex')}});
const calls=[];
let allow=true;
const fetcher=async(url,o)=>{
 if(!String(url).startsWith(env.SUPABASE_URL+'/rest/'))throw Error('network');
 const a=JSON.parse(o.body).p_action;calls.push(a);
 return Response.json(a==='claim'?(allow?'claimed':'DENIED'):a);
};
const run=handler(k=>env[k],fetcher,now);
assert.equal((await run(request('wrong'))).status,401);
assert.equal((await handler(k=>env[k],fetcher,()=>now()+70000)(request())).status,401);
assert.equal(calls.length,0);
assert.equal((await (await run(request())).json()).code,'CONFIG_HOLD');
for(const k of ['CLIENT_ID','CLIENT_SECRET','USERNAME','PASSWORD'])env['DAFTRA_OAUTH_'+k]='issuer';

assert.equal((await run(request())).status,503);
allow=false;assert.equal((await run(request())).status,403);
assert.deepEqual(calls,['claim','CONFIG_HOLD','claim','READ_HOLD','claim']);

// Authentication success is not proof of visibility. All downstream reads denied.
allow=true;
const denied=handler(k=>env[k],async(url,o)=>{
 if(String(url).startsWith(env.SUPABASE_URL+'/rest/'))return fetcher(url,o);
 if(String(url).endsWith('/oauth/token'))return Response.json({token_type:'Bearer',access_token:'mock',expires_in:3600});
 assert.equal(o.method??'GET','GET');
 return Response.json({}, {status:403});
},now);
assert.equal((await (await denied(request())).json()).code,'READ_HOLD_STAFF_403_ROLE_403_LINKED_STOCK');
assert.equal(calls.includes('save'),false);

for(const [patch,reason] of [[{},'ROLE_403_LINKED_STOCK'],[{role_id:5},'STAFF_ROLE_ROLE_403_LINKED_STOCK'],[{branch_id:2},'STAFF_BRANCH_ROLE_403_LINKED_STOCK'],[{active:0},'STAFF_ACTIVE_ROLE_403_LINKED_STOCK'],[{email_address:'different'},'STAFF_IDENTITY_ROLE_403_LINKED_STOCK']]){
 const probe=handler(k=>env[k],async(url,o)=>{
  if(String(url).startsWith(env.SUPABASE_URL+'/rest/'))return fetcher(url,o);
  if(String(url).endsWith('/oauth/token'))return Response.json({token_type:'Bearer',access_token:'mock',expires_in:3600});
  if(String(url).endsWith('/staff/3/1'))return Response.json({id:3,role_id:4,branch_id:1,active:1,email_address:'issuer',...patch});
  return Response.json({}, {status:403});
 },now);
 assert.equal((await (await probe(request())).json()).code,'READ_HOLD_'+reason);
}
assert.equal(calls.includes('save'),false);
