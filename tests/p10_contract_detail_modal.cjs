const fs=require('node:fs');const assert=require('node:assert/strict');
function verify(src,schedule,execution,css){
 const results=[];
 function check(n,f){try{results.push({name:n,pass:!!f()})}catch(e){results.push({name:n,pass:false,error:e.message})}}
 const start=src.indexOf("function contractSessionIdentity("),end=src.indexOf("\nfunction init(core)",start);
 const identity= start>=0&&end>=0?new Function(src.slice(start,end)+";return contractSessionIdentity;")():null;
 const c={number:"CTR-2027-1000003"},s={ordinal:2,request_id:"f38a6c95-8f0a-4da0-b056-a951c8f42896",request_number:"INS-2026-000877"};
 check("contract identity uses serial and appointment number",()=>{const v=identity(c,s,5);return v.contractNumber===c.number&&v.appointmentNumber===s.request_number&&v.session==="2/5"});
 check("missing appointment number never leaks UUID",()=>{const v=identity(c,{...s,request_number:null},5);return v.appointmentNumber==="—"&&!JSON.stringify(v).includes(s.request_id)});
 check("details button opens modal not inline panel",()=>src.includes('button(t("details"),()=>openListDetail(c.id))')&&!src.includes("draw();h.append(cs);detailPanel(h,view);"));
 check("native modal survives re-render",()=>src.includes('dialog.showModal()')&&src.includes('if(child!==listDetailDialog)child.remove()'));
 check("modal close invalidates pending detail read",()=>src.includes('detailSerial++;detailId="";detail=finance=operational=dueRows=null;')&&src.includes('listDetailDialog=null;'));
 check("modal prevents close during active reschedule",()=>src.includes('if(busy)e.preventDefault()')&&src.includes('if(!busy)dialog.close()'));
 check("pending operation retry remains in modal",()=>src.includes('(listDetailDialog?.querySelector(".p10-detail-body")||h).append(button(t("pendingAction")'));
 check("reschedule retains immutable session id and existing gate",()=>src.includes('change("reschedule",{session_id:s.id,...draftSlot},"confirmReschedule")')&&src.includes('submit.disabled=!data.booking_ready||busy||Boolean(pendingChange)'));
 check("detail has structured sections",()=>src.includes("p10-detail-session-grid")&&src.includes("p10-detail-balance")&&src.includes("contractTable("));
 const line=schedule.split("\n").find(x=>x.includes("if(quotation)quotation.textContent="));
 check("schedule assignment uses verified contract number",()=>{const f=new Function("quotation","r","window","t",line);const q={};f(q,{quotationNumber:"Q-22",contractMarker:{number:c.number}},{InstallationsService:{contractLabel:r=>"عقد "+r.contractMarker.number+" · جلسة 2/5"}},()=> "بدون عقد");return q.textContent.includes(c.number)&&!q.textContent.includes("Q-22")});
 check("ordinary quotation retained",()=>{const f=new Function("quotation","r","window","t",line);const q={};f(q,{quotationNumber:"Q-22"},{InstallationsService:{contractLabel:()=>""}},()=> "بدون عقد");return q.textContent==="Q-22"});
 check("execution selector includes contract marker",()=>execution.split("\n").find(x=>x.startsWith("function currentSelectorHtml")).includes("contractLabel(r)"));
 check("responsive detail styling",()=>css.includes(".p10-detail-session-grid")&&css.includes(".p10-detail-dialog"));
 return results;
}
const r=verify(...['assets/js/contracts-workspace.mjs','assets/js/installation-scheduling.js','assets/js/installation-execution.js','assets/css/contracts-workspace.css'].map(p=>fs.readFileSync(p,'utf8')));assert.deepEqual(r.filter(x=>!x.pass),[]);console.log('P10_DETAIL_PASS '+r.length);
