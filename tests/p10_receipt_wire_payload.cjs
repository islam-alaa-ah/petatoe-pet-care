const fs=require('node:fs');const assert=require('node:assert/strict');
async function verify(src){
 const build=new Function("createRefundReadAdapter","console",src.replace(/^import .*;\r?$/gm,"").replace(/\bexport (?=(?:async )?function)/g,"")+"\nreturn createPaidServiceTransport;");
 const plan={branch_id:1,client_id:17,amount:"1035.00",currency_code:"SAR",payment_method:"manual_payment_20",treasury_id:2,status:1,date:"2027-01-01",transaction_id:"fixture",notes:"دفعة على حساب العقد رقم CTR-FIXTURE | PETATOE-P10:00000000-0000-4000-8000-000000000001"};
 const claim={kind:"fresh",claimToken:"fixture"},committed={state:"sent_unknown",ready:true,claimToken:"fixture",plan};
 const results=[];
 for(const scenario of ["valid","repeat","wrong_token","wrong_plan","recovery","rejected_http","no_id"]){
  let sent=[],logs=[],error="",created=null;
  const t=build(()=>({}),{warn:(...a)=>logs.push(a)})({apiKey:()=>"test",getToken:async()=>({ok:true,token:"fixture"}),readJson:async r=>r.jsonValue,makeURL:(path,origin)=>({origin,href:origin+path,searchParams:{set(){}}}),timeoutSignal:()=>undefined,fetcher:async(url,o)=>{sent.push(JSON.parse(o.body));return {status:scenario==="rejected_http"?400:202,headers:{get:()=>"application/json"},body:{cancel:async()=>{}},jsonValue:{result:"successful",code:202,...(scenario==="no_id"?{}:{id:1908})}}}});
  try{const r=await t.recordClientPaymentOnce(plan,scenario==="recovery"?{...claim,kind:"unknown"}:claim,scenario==="wrong_token"?{...committed,claimToken:"other"}:scenario==="wrong_plan"?{...committed,plan:{...plan,amount:"1034.00"}}:committed);created=r.created_id;if(scenario==="repeat")await t.recordClientPaymentOnce(plan,claim,committed)}catch(e){error=e.message}
  const body=sent[0]?.ClientPayment;const good=!!body&&body.amount===1035&&!Object.hasOwn(body,"branch_id")&&Object.keys(body).length===9&&body.client_id===17&&body.treasury_id===2&&body.notes===plan.notes&&body.transaction_id===plan.transaction_id&&body.date===plan.date;
  const pass=scenario==="valid"?created===1908&&sent.length===1&&good:scenario==="repeat"?created===1908&&sent.length===1&&good&&error==="P10_RECEIPT_CLAIM_HOLD":["wrong_token","wrong_plan","recovery"].includes(scenario)?sent.length===0&&error==="P10_RECEIPT_CLAIM_HOLD":sent.length===1&&good&&created===null&&!!error&&logs.some(x=>x[0]=== (scenario==="no_id"?"P10_RECEIPT_POST_MISSING_ID":"P10_RECEIPT_POST_HTTP_OR_FORMAT"));
  results.push({scenario,pass,posts:sent.length,error});
 }
 return results;
}
verify(fs.readFileSync('supabase/functions/daftra-execution/production-transport.mjs','utf8')).then(r=>{assert.deepEqual(r.filter(x=>!x.pass),[]);console.log('P10_RECEIPT_WIRE_PASS '+r.length)}).catch(e=>{console.error(e);process.exitCode=1});
