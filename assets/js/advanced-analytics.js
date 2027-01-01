(()=>{
  'use strict';
  const $=id=>document.getElementById(id);
  const tr=(key)=>window.PetatoeLocalization?.t?.('advancedAnalytics.'+key)||key;
  const mayView=()=>window.PermissionEngine?.canView?.('advancedAnalytics')===true&&window.PermissionEngine?.canView?.('salesReports')===true;
  const page=500,maxPages=200;
  let monthly=new Map(), loaded=false, loading=false, shown=false;
  const cents=n=>{const x=Number(n);if(!Number.isFinite(x)||!Number.isSafeInteger(Math.round(x*100)))throw Error('INVALID_AMOUNT');return Math.round(x*100);};
  const amount=n=>(n/100).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2})+' SAR';
  const status=k=>{if($('a17Status'))$('a17Status').textContent=tr(k);};
  function clear(){monthly=new Map();loaded=false;for(const id of ['a17Kpis','a17SalesChart','a17SalesBody','a17SalesFoot','a17SalesRankingChart','a17SalesRankingBody','a17SalesRankingFoot'])$(id)?.replaceChildren();}
  function makeOptions(id,pairs){const el=$(id);if(!el)return;const old=el.value;el.replaceChildren();for(const [v,label] of pairs){const opt=document.createElement('option');opt.value=v;opt.textContent=label;el.append(opt);}if(pairs.some(([v])=>v===old))el.value=old;}
  function selectFilters(){const ys=[...new Set([...monthly.keys()].map(x=>x.slice(0,4)))].sort().reverse();makeOptions('a17Year',ys.map(y=>[y,y]));makeOptions('a17Month',[['',tr('allMonths')],...Array.from({length:12},(_,i)=>[String(i+1).padStart(2,'0'),new Intl.DateTimeFormat(window.PetatoeLocalization?.effectiveLanguage?.()==='en'?'en-US':'ar-EG-u-ca-gregory-nu-latn',{month:'long'}).format(new Date(2026,i,1))])]);}
  async function load(){if(loading)return;if(!mayView()){clear();status('blocked');return;}loading=true;clear();status('loading');if($('a17Refresh'))$('a17Refresh').disabled=true;
    try{
      if(navigator.onLine===false||!window.customerSupabase?.rpc)throw Error('OFFLINE');
      let seen=new Set(),raw=new Map(),complete=false,total=0;
      for(let i=0;i<maxPages;i++){
        const {data,error}=await window.customerSupabase.rpc('sales_reports_rows_r44r38r20r35').range(i*page,(i+1)*page-1);
        if(error)throw error;if(!Array.isArray(data))throw Error('INVALID_RPC');
        for(const r of data){const id=(r.is_historical?'h:':'c:')+r.row_id;if(!r.row_id||seen.has(id))throw Error('DUPLICATE_ID');seen.add(id);
          const d=String(r.invoice_date||'').slice(0,10);if(!/^\d{4}-\d{2}-\d{2}$/.test(d)||Number.isNaN(Date.parse(d+'T00:00:00Z')))throw Error('INVALID_DATE');
          const key=d.slice(0,7);const value=cents(r.amount_incl_tax);total+=value;if(!Number.isSafeInteger(total))throw Error('OVERFLOW');raw.set(key,(raw.get(key)||0)+value);
        }
        if(data.length<page){complete=true;break;}
      }
      if(!complete||!seen.size)throw Error('INCOMPLETE_PAGINATION');
      monthly=raw;loaded=true;selectFilters();render();status('loaded');document.dispatchEvent(new CustomEvent('petatoe:a17-sales-verified')); 
    }catch(e){console.error('A17.2 sales snapshot',e);clear();status('failed');}
    finally{loading=false;if($('a17Refresh'))$('a17Refresh').disabled=false;}
  }
  const shift=(key,months)=>{const [y,m]=key.split('-').map(Number);const d=new Date(Date.UTC(y,m-1+months,1));return d.getUTCFullYear()+'-'+String(d.getUTCMonth()+1).padStart(2,'0');};
  const make=(tag,attrs={},txt)=>{const el=document.createElement(tag);for(const [k,v] of Object.entries(attrs))el.setAttribute(k,String(v));if(txt!==undefined)el.textContent=txt;return el;};
  function render(){if(!loaded||!mayView()){clear();status('blocked');return;}const year=$('a17Year')?.value;if(!year)return;const month=$('a17Month')?.value||'';
    const periods=month?[year+'-'+month]:Array.from({length:12},(_,i)=>year+'-'+String(i+1).padStart(2,'0'));
    const today=new Date();const localYear=today.getFullYear(),localMonth=today.getMonth()+1;
    // Exclude future periods; partial current calendar month/year is explicitly not a reliable growth comparison.
    const used=periods.filter(p=>p<=`${localYear}-${String(localMonth).padStart(2,'0')}`);
    const cells=used.map(key=>({key,base:shift(key,-12),current:monthly.get(key)||0,reference:monthly.get(shift(key,-12))||0}));
    const sc=cells.reduce((n,r)=>n+r.current,0),sb=cells.reduce((n,r)=>n+r.reference,0);
    const partial=cells.some(r=>r.key===`${localYear}-${String(localMonth).padStart(2,'0')}`)||cells.some(r=>r.base===`${localYear}-${String(localMonth).padStart(2,'0')}`);
    const growth=!partial&&sb>0?((sc-sb)/sb*100).toFixed(1)+'%':tr('unavailable');
    $('a17Kpis').replaceChildren();for(const [k,v] of [['total',amount(sc)],['growth',growth],['periodMonths',String(cells.length)]]){const card=make('div',{class:'a17-kpi','data-a17-metric':k});card.append(make('span',{},tr(k)),make('strong',{},v));$('a17Kpis').append(card);}
    const root=$('a17SalesChart');root.replaceChildren();if(!cells.length){root.textContent=tr('noData');return;}
    // The displayed reference is the same calendar month in the preceding year.
    // Derive every visible year label from the actual calculated periods.
    const currentYear=String(year),referenceYear=String(Number(year)-1);
    const english=window.PetatoeLocalization?.effectiveLanguage?.()==='en';
    const currentText=english?'Current':'الحالية';
    const referenceText=english?'Reference':'المرجعية';
    const diffText=english?'Difference':'الفرق';
    const percentText=english?'Change (%)':'نسبة التغير (%)';
    const titleText=english?`Monthly sales comparison: ${currentYear} vs ${referenceYear}`:`مقارنة المبيعات الشهرية: ${currentYear} مقابل ${referenceYear}`;
    const header=$('a17SalesPanel')?.querySelector('.a17-panel-title h4');
    if(header){header.removeAttribute('data-petatoe-i18n');header.textContent=titleText;}
    const legend=make('div',{class:'a17-sales-year-legend','aria-label':titleText});
    legend.style.cssText='display:flex;flex-wrap:wrap;gap:12px 24px;align-items:center;justify-content:center;margin:12px 0 8px;font-weight:700';
    for(const [label,color] of [[`${currentText} (${currentYear})`,'#16886c'],[`${referenceText} (${referenceYear})`,'#a3aab5']]){
      const item=make('span',{class:'a17-sales-year-legend-item'});
      item.style.cssText='display:inline-flex;align-items:center;gap:8px;direction:rtl';
      const swatch=make('span',{'aria-hidden':'true'});swatch.style.cssText=`display:inline-block;width:23px;height:4px;border-radius:5px;background:${color}`;
      item.append(swatch,make('span',{},label));legend.append(item);
    }
    root.append(legend);
    const tableHeaders=$('a17SalesDetails')?.querySelectorAll('thead th');
    if(tableHeaders?.length>=4){
      // Don't let the localization engine subsequently overwrite dynamic year headings.
      const labels=[tr('period'),`${currentText} (${currentYear})`,`${referenceText} (${referenceYear})`,`${diffText} (${currentYear} − ${referenceYear})`,percentText];
      const headRow=tableHeaders[0]?.parentElement;
      if(headRow && tableHeaders.length===4)headRow.append(make('th',{},percentText));
      headRow?.querySelectorAll('th').forEach((th,i)=>{if(i<labels.length){th.removeAttribute('data-petatoe-i18n');th.textContent=labels[i];}});
    }
    // Keep all five sales comparison columns aligned in the same fixed layout,
    // independent of Arabic/English direction and global table styles.
    const salesTable=$('a17SalesDetails')?.querySelector('table');
    if(salesTable){
      salesTable.classList.add('a17-sales-comparison-table');
      let cols=salesTable.querySelector(':scope > colgroup');
      if(!cols){cols=make('colgroup');salesTable.insertBefore(cols,salesTable.firstChild);}
      cols.replaceChildren();
      for(const width of ['16%','21%','21%','21%','21%'])cols.append(make('col',{style:`width:${width}`}));
    }
    // SVG is intentionally informational only: no external charting library or inline event handlers.
    const ns='http://www.w3.org/2000/svg',svg=document.createElementNS(ns,'svg');svg.setAttribute('viewBox','0 0 900 275');svg.setAttribute('role','img');svg.setAttribute('aria-label',tr('salesTitle'));svg.setAttribute('preserveAspectRatio','xMidYMid meet');
    const create=(tag,props)=>{const el=document.createElementNS(ns,tag);for(const [k,v] of Object.entries(props))el.setAttribute(k,String(v));return el;};
    const max=Math.max(1,...cells.flatMap(r=>[r.current,r.reference]));const w=820,h=198,ox=50,oy=18;const x=i=>ox+(cells.length===1?w/2:i*w/(cells.length-1));const y=v=>oy+h-(v/max*h);
    for(let j=0;j<=4;j++){const yy=oy+j*h/4;svg.append(create('line',{x1:ox,y1:yy,x2:ox+w,y2:yy,stroke:'currentColor','stroke-opacity':'.12'}));}
    for(const [key,color] of [['reference','#a3aab5'],['current','#16886c']]){
      const path=cells.map((r,i)=>(i?'L':'M')+x(i).toFixed(2)+','+y(r[key]).toFixed(2)).join(' ');
      svg.append(create('path',{d:path,fill:'none',stroke:color,'stroke-width':3,'stroke-linejoin':'round','stroke-linecap':'round'}));
      cells.forEach((r,i)=>{
        const point=create('circle',{cx:x(i),cy:y(r[key]),r:5,fill:color});
        const period=key==='current'?r.key:r.base;
        const tip=create('title',{});
        tip.textContent=`${period} — ${key==='current'?currentText:referenceText}: ${amount(r[key])}`;
        point.append(tip);svg.append(point);
      });
    }
    cells.forEach((r,i)=>{const tx=create('text',{x:x(i),y:252,'text-anchor':'middle','font-size':cells.length>8?12:14,fill:'currentColor'});tx.textContent=r.key.slice(5);svg.append(tx);});root.append(svg);
    const body=$('a17SalesBody'),foot=$('a17SalesFoot');body.replaceChildren();foot.replaceChildren();
    const changePercent=(current,reference)=>reference===0?tr('unavailable'):((current-reference)/Math.abs(reference)*100).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2})+'%';
    const decorateChange=(td,difference)=>{
      // Green = increase, red = decrease, neutral = unchanged. No styling of underlying monetary amounts.
      td.style.setProperty('color',difference>0?'#13835f':difference<0?'#c53542':'inherit','important');
      td.style.fontWeight='700';
      td.style.direction='ltr';
      td.style.unicodeBidi='isolate';
    };
    for(const r of cells){
      const trEl=make('tr'),delta=r.current-r.reference;
      const values=[r.key,amount(r.current),amount(r.reference),amount(delta),changePercent(r.current,r.reference)];
      values.forEach((value,i)=>{
        const td=make('td',{},value);
        if(i===3||i===4)decorateChange(td,delta);
        trEl.append(td);
      });
      body.append(trEl);
    }
    const row=make('tr'),sumDifference=sc-sb;
    row.style.setProperty('background-color','#1e559d','important');
    [tr('totalRow'),amount(sc),amount(sb),amount(sumDifference),changePercent(sc,sb)].forEach(value=>{
      const td=make('td',{},value);
      td.style.setProperty('background-color','#1e559d','important');
      td.style.setProperty('color','#ffffff','important');
      td.style.fontWeight='700';
      row.append(td);
    });
    foot.append(row);
    renderSalesRanking(year,month);
    if(partial)status('incomplete');else if(!sb)status('zeroBase');else status('loaded');
  }
  function renderSalesRanking(year,month){
    const chart=$('a17SalesRankingChart'),body=$('a17SalesRankingBody'),foot=$('a17SalesRankingFoot'),note=$('a17SalesRankingNote');
    if(!chart||!body||!foot)return;
    chart.replaceChildren();body.replaceChildren();foot.replaceChildren();
    const now=new Date(),currentKey=`${now.getFullYear()}-${String(now.getMonth()+1).padStart(2,'0')}`;
    const keys=(month?[year+'-'+month]:Array.from({length:12},(_,i)=>year+'-'+String(i+1).padStart(2,'0'))).filter(key=>key<currentKey);
    const entries=keys.map(key=>({key,value:monthly.get(key)||0})).sort((a,b)=>b.value-a.value||a.key.localeCompare(b.key));
    const total=entries.reduce((n,r)=>n+r.value,0),max=Math.max(1,...entries.map(x=>x.value));
    note.textContent=tr('rankingNote');
    if(!entries.length){chart.textContent=tr('noCompletedMonths');return;}
    if(!total){chart.textContent=tr('noData');return;}
    for(const r of entries){
      const row=make('div',{class:'a17-sales-rank-row'}),label=make('span',{class:'a17-sales-rank-label'},r.key);
      const track=make('div',{class:'a17-sales-rank-track'}),fill=make('div',{class:'a17-sales-rank-fill'});
      fill.style.width=(r.value/max*100).toFixed(2)+'%';track.append(fill);
      row.append(label,track,make('strong',{class:'a17-sales-rank-value'},amount(r.value)));chart.append(row);
      const trEl=make('tr');for(const val of [r.key,amount(r.value),(r.value/total*100).toFixed(2)+'%'])trEl.append(make('td',{},val));body.append(trEl);
    }
    const trEl=make('tr');for(const val of [tr('totalRow'),amount(total),'100.00%'])trEl.append(make('td',{},val));foot.append(trEl);
  }
  function activate(){if(!mayView()){clear();status('blocked');return;}if(!loaded)load();else render();}
  document.addEventListener('DOMContentLoaded',()=>{document.querySelector('[data-a17-navigation]')?.addEventListener('click',event=>{const button=event.target.closest('button[data-a17-target]');if(!button)return;const target=$(button.dataset.a17Target);if(target&&!target.closest('.hidden'))target.scrollIntoView({behavior:'smooth',block:'start'});});$('a17Refresh')?.addEventListener('click',load);$('a17Apply')?.addEventListener('click',render);$('a17Compare')?.addEventListener('change',render);$('a17SalesRankingToggle')?.addEventListener('click',()=>{const pane=$('a17SalesRankingDetails'),btn=$('a17SalesRankingToggle');if(!pane||!btn)return;pane.hidden=!pane.hidden;btn.setAttribute('aria-expanded',String(!pane.hidden));btn.textContent=tr(pane.hidden?'showDetails':'hideDetails');});$('a17SalesToggle')?.addEventListener('click',()=>{const pane=$('a17SalesDetails');if(!pane)return;pane.hidden=!pane.hidden;$('a17SalesToggle').setAttribute('aria-expanded',String(!pane.hidden));$('a17SalesToggle').textContent=tr(pane.hidden?'showDetails':'hideDetails');});});
  window.addEventListener('petatoe-language-changed',()=>{if(loaded){selectFilters();render();}});
  window.AdvancedAnalyticsUI={activate,render,getVerifiedSalesMonths:()=>loaded&&mayView()?new Map(monthly):null};
})();
