const fs=require('node:fs');const assert=require('node:assert/strict');
async function verify(src){
 const render=src.split("\n").find(x=>x.startsWith("function collectionStageHtml(")),bind=src.split("\n").find(x=>x.startsWith("function bindCollectionStage(")),results=[];
 const marker={number:"CTR-2027-1000002",ordinal:1,count:10},ctx=()=>({finalCents:64600,alreadyCents:0,remainingCents:64600});
 for(const lang of ["ar","en"]){
  const html=new Function("collectionMoneyContext","fromMoneyCents","money","esc","t","L","executionIcon","r",render+";return collectionStageHtml(r)")(ctx,x=>x/100,String,String,x=>x,()=>({effectiveLanguage:()=>lang}),()=>"",{contractMarker:marker,collection:{}});
  const amount=html.match(/<input id="installationExecutionCollectionAmount"[^>]*>/)?.[0]||"",method=html.match(/<select id="installationExecutionCollectionMethod"[^>]*>/)?.[0]||"",reference=html.match(/<input id="installationExecutionCollectionReference"[^>]*>/)?.[0]||"";
  results.push({name:lang+" contract zero and locked",pass:amount.includes('value="0.00"')&&amount.includes("readonly")&&amount.includes('max="0.00"')&&method.includes("disabled")&&/<option value="آجل" selected>/.test(html)&&reference.includes("disabled")&&html.includes("installationExecutionCollectionAttachment")});
  const ordinary=new Function("collectionMoneyContext","fromMoneyCents","money","esc","t","L","executionIcon","r",render+";return collectionStageHtml(r)")(ctx,x=>x/100,String,String,x=>x,()=>({effectiveLanguage:()=>lang}),()=>"",{collection:{}});
  results.push({name:lang+" ordinary defaults unchanged",pass:/id="installationExecutionCollectionAmount"[^>]*value="646.00"/.test(ordinary)&&!/<select id="installationExecutionCollectionMethod"[^>]*disabled/.test(ordinary)});
  for(const [contract,coverage,amount,method,reference,ok] of [[true,"verified",0,"آجل","",true],[true,"verified",646,"نقدي","",false],[true,"verified",0,"نقدي","",false],[true,"verified",0,"آجل","X",false],[false,"unavailable",646,"نقدي","",false],[false,"verified",646,"نقدي","",true],[false,"verified",0,"آجل","",true]]){
   const els={},calls=[],errors=[],file={name:"fixture.jpeg"};
   for(const [k,v] of Object.entries({Confirm:{checked:true},Submit:{},Amount:{value:String(amount)},Method:{value:method},Reference:{value:reference},Notes:{value:"Done"},Attachment:{files:[file]},Status:{}}))els["installationExecutionCollection"+k]={...v,addEventListener(ev,fn){this[ev]=fn}};
   const current={id:"req",visitId:"visit",contractMarker:contract?marker:undefined,contractMarkerState:coverage};
   new Function("$","current","moneyCents","fromMoneyCents","collectionMoneyContext","setStatus","t","L","window","load","switchTab",bind+";bindCollectionStage();")(id=>els[id],current,x=>Math.round(x*100),x=>x/100,ctx,(_,m)=>errors.push(m),x=>x,()=>({effectiveLanguage:()=>lang}),{InstallationsServiceSafe:{completeCollectionStage:async p=>calls.push(p)}},async()=>{},()=>{});
   await els.installationExecutionCollectionSubmit.click();
   results.push({name:[lang,contract,coverage,amount,method,reference].join(" "),pass:ok?calls.length===1&&errors.length===0&&calls[0].amountCollected===amount&&calls[0].paymentMethod===method&&calls[0].attachment===file&&calls[0].notes==="Done":calls.length===0&&errors.length===1});
  }
 }
 return results;
}
verify(fs.readFileSync('assets/js/installation-execution.js','utf8')).then(r=>{assert.deepEqual(r.filter(x=>!x.pass),[]);console.log('P10_DRIVER_COLLECTION_PASS '+r.length+'/'+r.length)}).catch(e=>{console.error(e);process.exitCode=1});
