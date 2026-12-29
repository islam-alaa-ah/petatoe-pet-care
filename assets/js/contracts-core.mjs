/* P10.02 candidate: integer-money and schedule validation; server is authoritative. */
function createContractCore(){
  const slots=Object.freeze(["12:00","14:00","16:00","18:00","20:00","22:00"]);
  const uuid=x=>typeof x==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
  function minor(v){const s=String(v);if(!/^\d{1,10}(?:\.\d{1,2})?$/.test(s))throw Error("INVALID_MONEY");const [a,b=""]=s.split(".");return Number(a)*100+Number(b.padEnd(2,"0"))}
  const decimal=n=>`${Math.floor(n/100)}.${String(n%100).padStart(2,"0")}`;
  function date(v){if(typeof v!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(v))throw Error("INVALID_DATE");const d=new Date(v+"T00:00:00Z");if(!Number.isFinite(+d)||d.toISOString().slice(0,10)!==v)throw Error("INVALID_DATE");return v}
  // Receipt date is the actual collection date, not contract/session/dispatch date.
  function receiptDate(v,today){date(v);date(today);if(v<"2000-01-01"||v>today)throw Error("P10_INVALID_RECEIPT_DATE");return v}
  function addDays(v,n){date(v);if(!Number.isInteger(n)||Math.abs(n)>3660)throw Error("INVALID_DAY_OFFSET");const d=new Date(v+"T00:00:00Z");d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10)}
  const weekday=v=>new Date(date(v)+"T00:00:00Z").getUTCDay();
  // Same four-decimal inclusive input / two-decimal net storage as P09.31 confirmation.
  function grossUnits(v){const s=String(v??'').trim();if(!/^\d{1,8}(?:\.\d{1,4})?$/.test(s))return null;const [a,b='']=s.split('.');return BigInt(a)*10000n+BigInt(b.padEnd(4,'0'))}
  function grossText(net){try{const cents=BigInt(minor(net));if(cents>1000000000n)return '';const g=cents*115n;return String(g/10000n)+'.'+String(g%10000n).padStart(4,'0').replace(/(\d{2})0{1,2}$/,'$1')}catch{return ''}}
  function grossToNet(gross,qty){const g=grossUnits(gross);if(g===null||!Number.isSafeInteger(qty)||qty<1||qty>10000)return null;const n=(g+57n)/115n,q=BigInt(qty),round=v=>(v+50n)/100n;if(n>1000000000n||round(g*q)!==round(n*115n*q))return null;return decimal(Number(n))}
  function sessionValue(s){if(!Array.isArray(s.services)||!s.services.length||s.services.length>100)throw Error("SERVICES_REQUIRED");let net=0,requested=0n,stored=0n;const ids=new Set();for(const l of s.services){if(!uuid(l.service_type_id)||ids.has(l.service_type_id)||!Number.isInteger(l.quantity)||l.quantity<1||l.quantity>10000)throw Error("INVALID_SERVICE");ids.add(l.service_type_id);const unit=minor(l.unit_price),q=BigInt(l.quantity);const g=l.gross_price===undefined?BigInt(unit)*115n:grossUnits(l.gross_price);if(g===null||l.gross_price!==undefined&&grossToNet(l.gross_price,l.quantity)!==decimal(unit))throw Error('GROSS_PRICE_NOT_EXACT');requested+=g*q;stored+=BigInt(unit)*115n*q;net+=unit*l.quantity;if(!Number.isSafeInteger(net)||net>999999999999)throw Error("AMOUNT_LIMIT")}if((requested+50n)/100n!==(stored+50n)/100n)throw Error('GROSS_TOTAL_NOT_EXACT');const vat=Math.floor((net*15+50)/100),gross=net+vat,discount=minor(s.discount??"0");if(discount>gross)throw Error("DISCOUNT_EXCEEDS_GROSS");return {net,vat,gross,discount,total:gross-discount}}
  function normalizeAnimals(rows=[]){if(!Array.isArray(rows)||rows.length>100)throw Error("P10_INVALID_ANIMALS");return rows.map(a=>{if(!a||typeof a!=="object"||Array.isArray(a)||Object.keys(a).some(k=>!["pet_name","pet_type","breed","pet_size","quantity"].includes(k)))throw Error("P10_INVALID_ANIMAL_ROW");for(const k of ["pet_name","pet_type","breed","pet_size"])if(a[k]!=null&&typeof a[k]!=="string")throw Error("P10_INVALID_ANIMAL_ROW");const nm=(a.pet_name??"").trim(),typ=(a.pet_type??"").trim(),breed=(a.breed??"").trim(),sz=(a.pet_size??"").trim(),q=Number(a.quantity);if((!nm&&!typ)||nm.length>120||typ.length>80||breed.length>120||sz.length>80||!Number.isInteger(q)||q<1||q>999)throw Error("P10_INVALID_ANIMAL_ROW");return {pet_name:nm,pet_type:typ,breed:breed||null,pet_size:sz||null,quantity:q}})}
  function validate(p){if(!p||!uuid(p.customer_id)||!uuid(p.neighborhood_id)||typeof p.name!=="string"||!p.name.trim()||p.name.length>180)throw Error("CONTRACT_REQUIRED");const start=date(p.start_date),end=date(p.end_date);if(start>end)throw Error("INVALID_TERM");if(!Array.isArray(p.sessions)||!p.sessions.length||p.sessions.length>120)throw Error("INVALID_SESSION_COUNT");const keys=new Set();let total=0;const sessions=p.sessions.map((s,i)=>{const day=date(s.date);if(day<start||day>end||!slots.includes(s.time)||!uuid(s.team_id)||!uuid(s.car_id)||!Number.isInteger(s.duration)||s.duration<1||s.duration>120)throw Error("INVALID_SCHEDULE");const k=day+"|"+s.time+"|"+s.team_id,car=day+"|"+s.time+"|"+s.car_id+"|car";if(keys.has(k)||keys.has(car))throw Error("DUPLICATE_SLOT");keys.add(k);keys.add(car);const v=sessionValue(s);total+=v.total;if(!Number.isSafeInteger(total)||total>999999999999)throw Error("AMOUNT_LIMIT");return {...s,animals:normalizeAnimals(s.animals),ordinal:i+1,expected_total:decimal(v.total)}});if(minor(p.expected_total)!==total)throw Error("TOTAL_MISMATCH");return {...p,sessions,expected_total:decimal(total)}}
  function applyWeekday(sessions,indexes,target,term){if(!Number.isInteger(target)||target<0||target>6)throw Error("INVALID_WEEKDAY");const selected=new Set(indexes),used=new Set(sessions.filter((s,i)=>!selected.has(i)).map(s=>s.date+"|"+s.time+"|"+s.team_id));return sessions.map((s,i)=>{if(!selected.has(i))return {...s};let d=addDays(s.date,(target-weekday(s.date)+7)%7);while(used.has(d+"|"+s.time+"|"+s.team_id))d=addDays(d,7);if(d<term.start_date||d>term.end_date)throw Error("OUTSIDE_TERM");used.add(d+"|"+s.time+"|"+s.team_id);return {...s,date:d}})}
  // Generate dates only; actual reservation remains the existing server operation.
  function recurringDates({first,frequency,perPeriod,count,start,end}){
    date(first);date(start);date(end);
    if(first<start||first>end||start>end)throw Error("OUTSIDE_TERM");
    if(!["weekly","monthly"].includes(frequency)||!Number.isInteger(count)||count<1||count>120||!Number.isInteger(perPeriod)||perPeriod<1||perPeriod>(frequency==="weekly"?7:28))throw Error("INVALID_RECURRENCE");
    const anchor=new Date(first+"T00:00:00Z"),anchorDay=anchor.getUTCDate();
    const monthAt=n=>{const d=new Date(anchor);d.setUTCDate(1);d.setUTCMonth(d.getUTCMonth()+n);const last=new Date(d);last.setUTCMonth(last.getUTCMonth()+1);last.setUTCDate(0);d.setUTCDate(Math.min(anchorDay,last.getUTCDate()));return d.toISOString().slice(0,10)};
    const out=[];
    for(let i=0;i<count;i++){
      const period=Math.floor(i/perPeriod),index=i%perPeriod;
      const base=frequency==="weekly"?addDays(first,period*7):monthAt(period);
      const next=frequency==="weekly"?addDays(base,7):monthAt(period+1);
      const span=Math.round((Date.parse(next+"T00:00:00Z")-Date.parse(base+"T00:00:00Z"))/86400000);
      const d=addDays(base,Math.floor(index*span/perPeriod));
      if(d<start||d>end)throw Error("OUTSIDE_TERM");
      if(out.length&&d<=out[out.length-1])throw Error("INVALID_RECURRENCE");
      out.push(d);
    }
    return out;
  }
  // Preview never mutates the agreed term. The caller must explicitly approve any extension.
  function recurrencePreview(args){
    date(args.first);date(args.start);date(args.end);
    if(args.start>args.end||args.first<args.start)throw Error('OUTSIDE_TERM');
    const dates=recurringDates({...args,end:'9999-12-31'}),requiredEnd=dates[dates.length-1];
    return {dates,requiredEnd,needsExtension:requiredEnd>args.end};
  }
  function receiptState(contractMinor,actualMinor,verifiedMinor){if(![contractMinor,actualMinor,verifiedMinor].every(Number.isSafeInteger)||contractMinor<0||actualMinor<0||verifiedMinor<0||verifiedMinor>actualMinor||actualMinor>contractMinor)throw Error("INVALID_RECEIPT");return {payment:actualMinor===0?"unpaid":actualMinor===contractMinor?"full":"partial",remaining:contractMinor-actualMinor,verified:verifiedMinor,pending:actualMinor-verifiedMinor}}
  return Object.freeze({slots,minor,decimal,date,receiptDate,addDays,weekday,grossText,grossToNet,sessionValue,normalizeAnimals,validate,applyWeekday,recurringDates,recurrencePreview,receiptState});
}
export const ContractCore = createContractCore();
