// Calendar dates are local service dates, not UTC instants.
import {ContractCore as core} from './contracts-core.mjs';
export function calendarRange(anchor,mode){
 core.date(anchor);
 if(mode==='day')return {from:anchor,to:anchor,days:[anchor]};
 let from,to;
 if(mode==='week'){from=core.addDays(anchor,-core.weekday(anchor));to=core.addDays(from,6)}
 else if(mode==='month'){const first=anchor.slice(0,7)+'-01',d=new Date(first+'T00:00:00Z');d.setUTCMonth(d.getUTCMonth()+1);const last=core.addDays(d.toISOString().slice(0,10),-1);from=core.addDays(first,-core.weekday(first));to=core.addDays(last,6-core.weekday(last))}
 else throw Error('P10_CALENDAR_MODE');
 const days=[];for(let x=from;x<=to;x=core.addDays(x,1))days.push(x);
 if(days.length>42)throw Error('P10_CALENDAR_RANGE');
 return {from,to,days};
}
export function moveCalendar(anchor,mode,direction){
 core.date(anchor);if(![-1,1].includes(direction))throw Error('P10_CALENDAR_DIRECTION');
 if(mode==='day'||mode==='week')return core.addDays(anchor,direction*(mode==='week'?7:1));
 if(mode!=='month')throw Error('P10_CALENDAR_MODE');
 const d=new Date(anchor.slice(0,7)+'-01T00:00:00Z');d.setUTCMonth(d.getUTCMonth()+direction);return d.toISOString().slice(0,10);
}
export function calendarEntries(rows,drafts,team){
 const filtered=[...rows,...drafts].filter(x=>!team||x.team_id===team);
 const buckets=new Map();for(const x of filtered){if(!buckets.has(x.day))buckets.set(x.day,[]);buckets.get(x.day).push(x)}
 for(const v of buckets.values())v.sort((a,b)=>String(a.slot).localeCompare(String(b.slot))||String(a.id).localeCompare(String(b.id)));
 return buckets;
}
// Only definite overlap is flagged; missing data does not prove availability.
export function observedConflict(draft,rows,drafts){
 const active=x=>x.kind==='draft'||['بانتظار الجدولة','مجدولة','قيد التنفيذ','بانتظار التأكيد'].includes(x.status);
 return [...rows,...drafts].some(x=>x.id!==draft.id&&x.day===draft.day&&String(x.slot).slice(0,5)===String(draft.slot).slice(0,5)&&active(x)&&((draft.team_id&&draft.team_id===x.team_id)||(draft.car_id&&draft.car_id===x.car_id)));
}
