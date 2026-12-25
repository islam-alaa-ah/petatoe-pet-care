/* BI04B4 — restricted BIFF8 export reader. No formulas, macros, external fetch, or arbitrary workbook parsing. */
const fail=()=>{throw Error('BI_XLS_FORMAT');};
const require=(c)=>{if(!c)fail();};
const norm=s=>typeof s==='string'?s.replace(/^\uFEFF+/,'').trim():s;
const MAX=2*1024*1024;
export function readExpenseXls(buffer){
 const a=new Uint8Array(buffer),v=new DataView(a.buffer,a.byteOffset,a.byteLength),u16=o=>v.getUint16(o,true),u32=o=>v.getUint32(o,true);
 require(a.length>=1024&&a.length<=MAX&&a.length%512===0&&[208,207,17,224,161,177,26,225].every((x,i)=>a[i]===x));
 require(u16(26)===3&&u16(28)===65534&&u16(30)===9&&u32(56)===4096&&u32(72)===0);
 const count=a.length/512-1,nfat=u32(44);require(nfat>0&&nfat<=109);
 const sect=n=>{require(Number.isInteger(n)&&n>=0&&n<count);return a.subarray((n+1)*512,(n+2)*512);};
 const fat=[];const fatIds=new Set();for(let i=0;i<nfat;i++){const n=u32(76+4*i);require(!fatIds.has(n));fatIds.add(n);const b=sect(n),d=new DataView(b.buffer,b.byteOffset,b.byteLength);for(let k=0;k<128;k++)fat.push(d.getUint32(k*4,true));}
 const used=new Set(fatIds);function stream(start,limit){const chunks=[];let n=start;while(n!==0xfffffffe){require(n<count&&!used.has(n)&&chunks.length<limit);used.add(n);chunks.push(sect(n));n=fat[n];}const out=new Uint8Array(chunks.length*512);chunks.forEach((b,i)=>out.set(b,i*512));return out;}
 const dir=stream(u32(48),16);const dd=new DataView(dir.buffer);let wb=null;for(let i=0;i<dir.length;i+=128){const type=dir[i+66];if(type===0)continue;const len=dd.getUint16(i+64,true);require(len>=2&&len<=64&&len%2===0);let name='';for(let j=0;j<len-2;j+=2)name+=String.fromCharCode(dd.getUint16(i+j,true));if(type===5){require(name==='Root Entry');continue;}require(type===2&&name==='Workbook'&&wb===null&&dd.getUint32(i+124,true)===0);const size=dd.getUint32(i+120,true);require(size>=4096&&size<=MAX);const bytes=stream(dd.getUint32(i+116,true),Math.ceil(size/512));require(bytes.length===Math.ceil(size/512)*512);wb=bytes.subarray(0,size); }
 require(wb!==null);const dv=new DataView(wb.buffer,wb.byteOffset,wb.byteLength);let offset=0,phase=0,sheet=0,strings=null,rows=[];const metadata=new Set([0x42,0x3d,0x22,0x31,0xe0,0x293,0x92,0x1c1,0x1ae,0x17,0x2a,0x2b,0x82,0x80,0x81,0x14,0x15,0x83,0x84,0x26,0x27,0x28,0x29,0xa1,0x55,0x7d,0x200,0x23e,0x1d,0x867]);
 while(offset<wb.length){require(offset+4<=wb.length);const type=dv.getUint16(offset,true),len=dv.getUint16(offset+2,true),end=offset+4+len;require(end<=wb.length&&len<=8224);const p=new DataView(wb.buffer,wb.byteOffset+offset+4,len);const g16=i=>p.getUint16(i,true),g32=i=>p.getUint32(i,true);
  if(type===0x809){require(len>=4&&g16(0)===0x600&&((phase===0&&g16(2)===5)||(phase===2&&g16(2)===16&&offset===sheet)));phase++;}
  else if(type===0xa){require(len===0&&(phase===1||phase===3));phase++;if(phase===4){require(end===wb.length);break;}}
  else if(type===0x85){require(phase===1&&sheet===0&&len>=8&&p.getUint8(4)===0&&p.getUint8(5)===0);sheet=g32(0);}
  else if(type===0xfc){require(phase===1&&strings===null&&len>=8);let k=8;const n=g32(4);require(n<=2000);strings=[];for(let j=0;j<n;j++){require(k+3<=len);const chars=g16(k),flags=p.getUint8(k+2);k+=3;require(chars<=250&&(flags===0||flags===1));const w=flags?2:1;require(k+chars*w<=len);let s='';for(let h=0;h<chars;h++)s+=String.fromCharCode(w===2?g16(k+2*h):p.getUint8(k+h));k+=chars*w;strings.push(s);}require(k===len);}
  else if(type===0xfd||type===0x203){require(phase===3&&len===(type===0xfd?10:14)&&strings);const r=g16(0),c=g16(2);require(r<600&&c<122);let val=type===0xfd?strings[g32(6)]:p.getFloat64(6,true);require(val!==undefined&&(typeof val==='string'||Number.isFinite(val)&&Math.abs(val)<1e12));rows[r]??=[];require(rows[r][c]===undefined);rows[r][c]=val;}
  else require((phase===1||phase===3)&&metadata.has(type));offset=end;
 }
 require(phase===4&&strings&&sheet>0);return Array.from(rows,r=>r||[]);
}
// The export's date/branch/currency filters are not in the workbook. The operator must attest them.
// Decimal rounding to halalas without binary floating-point half-cent drift.
const decimal=v=>{
 require(typeof v==='number'&&Number.isFinite(v)&&Math.abs(v)<1e12);
 const [mantissa,exponent='0']=Math.abs(v).toString().toLowerCase().split('e'),[whole,fraction='']=mantissa.split('.');
 return {digits:BigInt(whole+fraction)*(v<0?-1n:1n),scale:fraction.length-Number(exponent)};
};
const sumCents=values=>{
 const parts=values.map(decimal),scale=Math.max(2,...parts.map(p=>p.scale));
 const raw=parts.reduce((n,p)=>n+p.digits*10n**BigInt(scale-p.scale),0n),div=10n**BigInt(scale-2),magnitude=raw<0n?-raw:raw;
 const rounded=(magnitude+div/2n)/div,result=Number(raw<0n?-rounded:rounded);
 require(Number.isSafeInteger(result)&&Math.abs(result)<=99999999999999);return result;
};
const cents=v=>sumCents([v]);
const sum=a=>a.reduce((s,n)=>s+n,0);
const near=(a,b)=>Math.abs(a-b)<=0.0001*Math.max(1,Math.abs(a)/1e6);
export function inspectExpenseRows(rows){
 require(Array.isArray(rows)&&rows.length<600);
 const hi=rows.findIndex(r=>norm(r.at(-1))==='الإجمالي'&&/^\d{4}-01$/.test(r[1]));require(hi>=0);
 const h=rows[hi],keys=h.slice(1,-1);require(keys.length>=1&&keys.length<=120&&keys.every((k,i)=>/^\d{4}-(0[1-9]|1[0-2])$/.test(k)&&(!i||k===next(keys[i-1]))));
 function next(k){const [y,m]=k.split('-').map(Number);return (m===12?y+1:y)+'-'+String(m===12?1:m+1).padStart(2,'0');}
 const start=rows.findIndex((r,i)=>i>hi&&norm(r[0])==='المصروفات');const end=rows.findIndex((r,i)=>i>start&&norm(r[0])==='إجمالي المصروفات');require(start>hi&&end>start);
 const numeric=r=>{require(r.length===h.length&&r.slice(1).every(x=>typeof x==='number'&&Number.isFinite(x)));const a=r.slice(1);require(near(sum(a.slice(0,-1)),a.at(-1)));return a;};
 const total=numeric(rows[end]),incomeIndex=rows.findIndex((r,i)=>i>hi&&i<start&&norm(r[0])==='إجمالي الإيراد'),profitIndex=rows.findIndex((r,i)=>i>end&&norm(r[0])==='إجمالي الربح');require(incomeIndex>hi&&profitIndex>end);
 const income=numeric(rows[incomeIndex]),profit=numeric(rows[profitIndex]);for(let k=0;k<total.length;k++)require(near(income[k]-total[k],profit[k]));
 let group=null,groups=[];const names=new Set();
 for(let i=start+1;i<end;i++){const r=rows[i],name=norm(r[0]);require(typeof name==='string'&&name&&name.length<=250);
  if(r.length===1){require(!group&&!names.has(name));names.add(name);group={name,accounts:[]};}
  else if(group&&name===group.name+' المجموع'){require(group.accounts.length>0);group.raw=numeric(r);for(let k=0;k<total.length;k++)require(near(sum(group.accounts.map(a=>a.raw[k])),group.raw[k]));groups.push(group);group=null;}
  else{require(group&&!group.accounts.some(a=>a.name===name));group.accounts.push({name,raw:numeric(r)});}
 }
 require(!group&&groups.length>0&&groups.length<=32&&sum(groups.map(g=>g.accounts.length))<=500);
 for(let k=0;k<total.length;k++)require(near(sum(groups.map(g=>g.raw[k])),total[k]));
 return {keys,total,groups,years:[...new Set(keys.map(k=>Number(k.slice(0,4))))]};
}
export function prepareExpenseImport(report,year,through){
 require(Number.isInteger(year)&&year>=2000&&year<=2100&&typeof through==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(through)&&new Date(through+'T00:00:00Z').toISOString().slice(0,10)===through&&through.slice(0,4)===String(year));
 const last=Number(through.slice(5,7)),indices=Array.from({length:last},(_,i)=>report.keys.indexOf(year+'-'+String(i+1).padStart(2,'0')));require(indices.every(i=>i>=0));
 const values=raw=>{require(report.keys.every((k,i)=>!k.startsWith(year+'-')||Number(k.slice(5))<=last||raw[i]===0));const v=indices.map(i=>raw[i]);return [...v.map(cents),...Array(12-last).fill(0),sumCents(v)];};
 const groups=report.groups.map((g,i)=>({key:String(i+1),name:g.name,values:values(g.raw),accounts:g.accounts.map((a,j)=>({key:String(j+1),name:a.name,values:values(a.raw)}))}));
 return {period_year:year,period_through:through,payload:{version:1,source:'DAFTRA_ACCRUAL_XLS_V1',values:values(report.total),groups}};
}
