const fs=require('node:fs');const assert=require('node:assert/strict');
function verify(src,html,app,permissions){
 const checks=[],check=(name,f)=>{try{checks.push({name,pass:!!f()})}catch(e){checks.push({name,pass:false,error:e.message})}};
 const model=src.includes("function dashboardExceptions(")?new Function(src.slice(src.indexOf("function dashboardExceptions("),src.indexOf("\nfunction init(core)"))+";return dashboardExceptions;")():null;
 const c={id:"c",status:"نشط",end_date:"2027-01-10"},s={contract_id:"c",status:"مسند",date:"2027-01-01",time:"12:00",team_id:"t",paused:false,issued:false,pending:false},run=(ss,r={})=>model([c],ss,"2027-01-02",r);
 check("late",()=>run([s]).late.length===1);check("paused",()=>run([{...s,paused:true}]).late.length===0);
 check("unbilled",()=>run([{...s,status:"مكتمل"}]).invoice.length===1);check("pending separate",()=>run([{...s,status:"مكتمل",pending:true}]).pending.length===1&&run([{...s,status:"مكتمل",pending:true}]).invoice.length===0);
 check("unknown invoice",()=>run([{...s,status:"مكتمل",issued:null}]).invoice.length===0);
 check("unassigned",()=>run([{...s,team_id:null}]).unassigned.length===1);check("completed not unassigned",()=>run([{...s,status:"مكتمل",team_id:null}]).unassigned.length===0);
 check("expiry",()=>run([]).expiring.length===1);check("unknown remote",()=>run([]).unknown.length===1);
 check("verified differences",()=>{const r=run([],{c:{verified:true,difference:true,unpaid:[{number:"101",due:100}]}});return r.unknown.length===0&&r.payment.length===1&&r.difference.length===1});
 check("legacy removed",()=>!html.includes('data-view="contractsSessions"')&&!html.includes('id="contractsSessionsView"')&&!app.includes("contractsSessions:"));check("legacy denied",()=>permissions.includes('if (key === "contractsSessions") return false;'));
 check("calendar integrated",()=>src.includes("if(dashboardCalendar)h.append(calendarPanel())"));
 return checks;
}
const r=verify(...['assets/js/contracts-workspace.mjs','index.html','assets/js/app.js','assets/js/permission-engine.js'].map(p=>fs.readFileSync(p,'utf8')));assert.deepEqual(r.filter(x=>!x.pass),[]);console.log('P10_OVERSIGHT_PASS '+r.length);
