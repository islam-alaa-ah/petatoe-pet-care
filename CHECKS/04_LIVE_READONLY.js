(async()=>{
 'use strict';
 const result={phase:'OBL-04-LIVE-READONLY',checkedAt:new Date().toISOString(),businessWritesPerformed:false,screenFiltersModified:false};
 result.bundle={service:window.ObligationsService?.version||null,ui:window.ObligationsUI?.version||null};
 result.sessionPresent=Boolean(window.CustomerAuth?.getState?.()?.user?.id);
 try{const r=await fetch('./version.json',{cache:'no-store'});result.manifestVersion=r.ok?(await r.json()).version:null;}catch{result.manifestVersion=null;}
 if(!result.sessionPresent||result.bundle.service!=='18.56.150-OBL04'||result.bundle.ui!=='18.56.150-OBL04'||result.manifestVersion!=='18.56.150'){result.status='STOP_SESSION_OR_FRONTEND_NOT_READY';console.log(JSON.stringify(result,null,2));return result;}
 const keys=['filter.year','filter.month','kpi.next30','kpi.currentMonth','kpi.nextMonth','kpi.monthLabel','help.calendarKpis','help.monthTable','error.invalidPeriod','release.calendarTitle','release.calendarNote1','release.calendarNote2',...Array.from({length:12},(_,i)=>'month.'+(i+1))].map(k=>'obligations.'+k);
 const catalog=window.PetatoeLocalization.getRows(),map=new Map(catalog.map(r=>[r.key,r]));
 result.newTranslations={expected:24,present:keys.filter(k=>map.has(k)).length,incomplete:keys.filter(k=>!map.get(k)?.complete).length};
 if(result.newTranslations.present!==24||result.newTranslations.incomplete){result.status='STOP_TRANSLATIONS_NOT_READY';console.log(JSON.stringify(result,null,2));return result;}
 const selections=[{}, {year:2000,month:1}, {year:2100,month:12}],reads=[];
 for(const p of selections){const start=performance.now();try{const d=await window.ObligationsService.list({...p,mode:'dues',page:1,size:25});reads.push({ok:true,elapsedMs:Math.round(performance.now()-start),sampledRows:d.items.length,total:d.total,apiVersion:d.api_version,businessToday:d.business_today,calendar:d.calendar_kpis});}catch(e){reads.push({ok:false,errorCode:e.code||null,translationKey:e.translationKey||null,elapsedMs:Math.round(performance.now()-start)});}}
 result.reads=reads.map(({calendar,...rest})=>({...rest,calendarAmountsAreDecimalStrings:calendar?['unpaid_10_days','unpaid_30_days','current_month','next_month'].every(k=>typeof calendar[k]==='string'&&/^\d+(\.\d{1,2})?$/.test(calendar[k])):null}));
 const allOk=reads.every(r=>r.ok&&r.apiVersion==='18.56.150-OBL04'&&r.calendar&&['unpaid_10_days','unpaid_30_days','current_month','next_month'].every(k=>typeof r.calendar[k]==='string'&&/^\d+(\.\d{1,2})?$/.test(r.calendar[k])));
 if(allOk){const daySame=reads.every(r=>r.businessToday===reads[0].businessToday);result.businessDateStable=daySame;result.calendarTotalsIndependentOfSelectedPeriod=daySame&&reads.every(r=>JSON.stringify(r.calendar)===JSON.stringify(reads[0].calendar));result.status=daySame?(result.calendarTotalsIndependentOfSelectedPeriod?'READS_AND_PERIOD_INDEPENDENCE_PASS_NORMAL_SCREENS_PENDING':'REVIEW_VALUES_OR_CONCURRENT_CHANGES'):'BUSINESS_DATE_CHANGED_RERUN';}
 else result.status=reads.every(r=>r.errorCode==='42501')?'EXPECTED_ACCESS_DENIAL':'READ_OR_API_REVISION_REVIEW_REQUIRED';
 const form=document.getElementById('oblFilterForm');result.screenControls={yearPresent:Boolean(form?.elements?.year),monthPresent:Boolean(form?.elements?.month),legacyDateInputsPresent:Boolean(form?.elements?.from||form?.elements?.to)};
 result.notice='Read-only sequential probes. No writes, browser export rendering, full scope proof, concurrency proof, or visual/device QA performed by this script.';
 console.log(JSON.stringify(result,null,2));return result;
})();
