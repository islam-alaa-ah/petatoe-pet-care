const fs=require('node:fs');const assert=require('node:assert/strict');
function verify(loc,work,pay,contact){
 const cases=[];
 function run(name,f){try{cases.push({name,pass:!!f()})}catch(e){cases.push({name,pass:false,error:e.message})}}
 const source=loc.slice(loc.indexOf("  function latinDigits("),loc.indexOf("  function applyStatic("));
 function fake(type,value,mode="",special=false){
  const cls=new Set(special?["appointment-contact-date-input"]:[]),attrs=new Map(),handlers={};
  const node={type,value,inputMode:mode,dataset:{},lang:"ar",dir:"rtl",classList:{add:x=>cls.add(x),remove:x=>cls.delete(x),contains:x=>cls.has(x),toggle:(x,b)=>b?cls.add(x):cls.delete(x)},addEventListener:(n,f)=>handlers[n]=f,removeAttribute:x=>attrs.delete(x),getAttribute:x=>attrs.get(x)||"",setAttribute:(x,v)=>attrs.set(x,v),parentElement:{classList:{contains:x=>x==="petatoe-temporal-field"},querySelector:()=>({setAttribute(){}})}};
  return {node,handlers,cls};
 }
 for(const language of ["ar","en"]){
  const number=fake("number","1035.25"),date=fake("date","2027-01-01"),month=fake("month","2027-01"),time=fake("time","13:45"),contactDate=fake("date","2027-01-01","",true),decimal=fake("text","123.45","decimal"),name=fake("text","عميل ١٢٣");
  const inputSet=[number.node,date.node,month.node,time.node,contactDate.node,decimal.node,name.node];
  const document={querySelectorAll:s=>inputSet.filter(x=>s.includes(".appointment-contact-date-input")?x.classList.contains("appointment-contact-date-input"):s.includes('input[type="date"]')?["date","month"].includes(x.type)||x.dataset.petatoeTemporalType:s.includes('input[type="number"]')?(x.type==="number"||s.includes('input[type="time"]')&&x.type==="time"||s.includes('inputmode="decimal"')&&x.inputMode==="decimal"):false)};
  const functions=new Function("document","effectiveLanguage","t",source+";return {applyInputLocale,latinDigits,parseTemporalValue,temporalLocale};")(document,()=>language,x=>x);
  functions.applyInputLocale(document);
  run(language+" numeric fields use Latin locale, same value",()=>number.node.lang==="en-US"&&number.node.dir==="ltr"&&number.node.value==="1035.25"&&number.cls.has("petatoe-latin-number-input"));
  run(language+" date uses ISO text and existing calendar owner",()=>date.node.type==="text"&&date.node.value==="2027-01-01"&&date.node.dataset.petatoeTemporalType==="date"&&date.cls.has("petatoe-temporal-input"));
  run(language+" month uses ISO text and existing calendar owner",()=>month.node.type==="text"&&month.node.value==="2027-01"&&month.node.dataset.petatoeTemporalType==="month");
  run(language+" time keeps native value and Latin locale",()=>time.node.type==="time"&&time.node.value==="13:45"&&time.node.lang==="en-US");
  run(language+" contact date retains native type and Latin locale",()=>contactDate.node.type==="date"&&contactDate.node.lang==="en-GB"&&contactDate.node.value==="2027-01-01");
  run(language+" Arabic/Persian date typing becomes Latin ISO",()=>{if(!date.handlers.input)return false;date.node.value="۲۰۲۷-٠١-٠٢";date.handlers.input();return date.node.value==="2027-01-02"});
  run(language+" Gregorian date parser rejects impossible date",()=>functions.parseTemporalValue("2027-02-30")===null&&functions.parseTemporalValue("2027-02-28").getDate()===28);
  run(language+" explicitly numeric text normalizes digits without changing numeric value",()=>{if(!decimal.handlers.input)return false;decimal.node.value="۱۲٣.٤٥";decimal.handlers.input();return decimal.node.value==="123.45"&&decimal.node.lang==="en-US"});
  run(language+" ordinary text and customer names remain untouched",()=>name.node.value==="عميل ١٢٣"&&name.node.lang==="ar"&&!name.handlers.input);
 }
 const display=work.split("\n").find(x=>x.includes("const displayMoney="));
 run("Arabic contract amount displays 1,035.25",()=>new Function("en",display+";return displayMoney;")(()=>false)(103525)==="1,035.25 SAR");
 run("English contract amount displays same number",()=>new Function("en",display+";return displayMoney;")(()=>true)(103525)==="1,035.25 SAR");
 const dateFormat=work.match(/new Date\(model\.asOf\)\.toLocaleString\(en\(\)\?[^;]+?\}\)/)?.[0];
 run("Arabic contract timestamp uses Latin Gregorian year",()=>{const val=new Function("en","model","return "+dateFormat)(()=>false,{asOf:"2027-01-01T12:00:00Z"});return /2027/.test(val)&&!/[٠-٩۰-۹]/.test(val)});
 const p=pay.slice(pay.indexOf("  const latinDigits="),pay.indexOf("  const monthLabel="));
 for(const language of ["ar","en"]){
  const f=new Function("window","lang","esc",p+";return {tierNumberInput,normalizeTierNumberInput};")({},()=>language,x=>String(x));
  run(language+" tier controls accept Latin decimals",()=>{const h=f.tierNumberInput("rate","١٢٣٫٤٥");return h.includes('type="text"')&&h.includes('inputmode="decimal"')&&h.includes('value="123.45"')});
 }
 const c=contact.slice(contact.indexOf("  function openWorkDatePicker("),contact.indexOf("  function bind()",contact.indexOf("  function openWorkDatePicker(")));
 run("Arabic contact opens canonical picker rather than browser picker",()=>{let canonical=0,native=0;const w={PetatoeLocalization:{effectiveLanguage:()=>"ar",openTemporalPicker:()=>{canonical++;return true}}};const f=new Function("window","$","state",c+";return openWorkDatePicker;")(w,()=>({showPicker:()=>native++}),{busy:false});f({type:"click",preventDefault(){}});return canonical===1&&native===0});
 return cases;
}
const r=verify(...['localization-center.js','contracts-workspace.mjs','payroll.js','appointment-contact-data.js'].map(n=>fs.readFileSync('assets/js/'+n,'utf8')));assert.deepEqual(r.filter(x=>!x.pass),[]);console.log('LATIN_DIGITS_PASS '+r.length);
