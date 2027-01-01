const fs=require('node:fs');
const assert=require('node:assert/strict');
async function verify(source) {
  const bind=source.split('\n').find(x=>x.startsWith('function bindCollectionStage()'));
  if(!bind)throw Error('Missing collection handler');
  const scenarios=[
    [0,'آجل','',true,true,'ar'], [0,'آجل','',true,true,'en'],
    [0,'آجل','',false,true,'ar'], [0,'آجل','ref',true,false,'ar'],
    [1,'آجل','',true,false,'ar'], [0,'نقدي','',true,false,'ar'],
    [207,'نقدي','ref',true,true,'ar'], [208,'نقدي','',true,false,'ar'],
    [-1,'آجل','',true,false,'ar'], [207,'','',true,false,'ar']
  ];
  const failures=[];
  for(const [amount,method,reference,hasFile,allowed,lang] of scenarios){
    const file=hasFile?{name:'fixture.jpeg'}:null,els={},calls=[],errors=[];
    for(const [k,v] of Object.entries({Confirm:{checked:true},Submit:{},Amount:{value:String(amount)},Method:{value:method},Reference:{value:reference},Notes:{value:''},Attachment:{files:file?[file]:[]},Status:{}}))
      els['installationExecutionCollection'+k]={...v,addEventListener(ev,fn){this[ev]=fn}};
    new Function('$','current','moneyCents','fromMoneyCents','collectionMoneyContext','setStatus','t','L','window','load','switchTab',bind+';bindCollectionStage();')(
      id=>els[id],{id:'request',visitId:'visit'},x=>Math.round(x*100),x=>x/100,()=>({remainingCents:20700}),
      (_,m)=>errors.push(m),x=>x,()=>({effectiveLanguage:()=>lang}),
      {InstallationsServiceSafe:{completeCollectionStage:async p=>calls.push(p)}},async()=>{},()=>{});
    await els.installationExecutionCollectionSubmit.click();
    const p=calls[0];
    const pass=allowed?calls.length===1&&errors.length===0&&p.id==='request'&&p.visitId==='visit'&&p.amountCollected===amount&&p.paymentMethod===method&&p.reference===reference&&p.attachment===file:calls.length===0&&errors.length===1;
    if(!pass)failures.push({amount,method,reference,hasFile,lang,calls:calls.length,errors});
  }
  return {total:scenarios.length,failures};
}
verify(fs.readFileSync('assets/js/installation-execution.js','utf8')).then(r=>{assert.deepEqual(r.failures,[]);console.log('DEFERRED_ATTACHMENT_PASS '+r.total+'/'+r.total)}).catch(e=>{console.error(e);process.exitCode=1});
