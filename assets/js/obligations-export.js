(function(){
 'use strict';
 const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 async function pdf(config){
  if(!window.html2canvas||!window.jspdf?.jsPDF)throw Error('PDF');
  const doc=new window.jspdf.jsPDF({orientation:'landscape',unit:'mm',format:'a4',compress:true});
  const host=document.createElement('section'),rtl=config.language==='ar';host.dir=rtl?'rtl':'ltr';host.style.cssText='position:fixed;left:-20000px;top:0;width:1400px;padding:24px;background:white;color:#102d51;font-family:Tahoma,Arial,sans-serif;z-index:-1';document.body.append(host);
  try{
   for(let i=0;i<config.rows.length;i+=15){
    if(config.shouldContinue&&!config.shouldContinue())throw Error('Session changed');
    const summary=config.summary&&i+15>=config.rows.length?config.summary:null;
    const left=summary?summary.amountIndex:0,right=summary?config.columns.length-left-1:0;
    const footer=summary?`<tfoot><tr><th colspan="${left}" style="padding:12px;border-top:2px solid #2379ee;background:#eaf2fd">${esc(summary.label)}</th><td style="padding:12px;border-top:2px solid #2379ee;background:#eaf2fd;font-weight:bold;white-space:nowrap">${esc(summary.amount)}</td>${right?`<td colspan="${right}" style="padding:12px;border-top:2px solid #2379ee;background:#eaf2fd">${esc(summary.note)}</td>`:''}</tr></tfoot>`:'';
    host.innerHTML=`<header style="display:flex;align-items:center;justify-content:space-between;padding:22px;background:#06192c;color:#fff;border-bottom:4px solid #e6b74d"><div><b style="font-size:22px">PETATOE</b><p>Enterprise CRM</p></div><div><h1 style="margin:0">${esc(config.title)}</h1><p>${esc(config.subtitle)}</p></div><div style="font-size:12px">${config.filters.map(([k,v])=>`<div>${esc(k)}: ${esc(v)}</div>`).join('')}<div>${esc(config.countLabel)}</div><div>${esc(config.generatedLabel)}: ${esc(config.generatedAt)}</div></div></header><table style="width:100%;border-collapse:collapse;text-align:${rtl?'right':'left'}"><thead><tr>${config.columns.map(c=>`<th style="background:#eaf2fd;border:1px solid #ccd9ed;padding:10px">${esc(c.label)}</th>`).join('')}</tr></thead><tbody>${config.rows.slice(i,i+15).map(r=>'<tr>'+config.columns.map(c=>`<td style="padding:10px;border:1px solid #dce5f0;font-size:12px;overflow-wrap:anywhere;max-width:220px">${esc(c.value(r))}</td>`).join('')+'</tr>').join('')}</tbody>${footer}</table>`;
    const canvas=await window.html2canvas(host,{scale:1.25,useCORS:true,backgroundColor:'#fff',logging:false,windowWidth:1400,scrollX:0,scrollY:0});
    const width=doc.internal.pageSize.getWidth()-12,height=doc.internal.pageSize.getHeight()-12;
    const pixelsPerPage=Math.max(1,Math.floor(height*canvas.width/width));
    for(let y=0;y<canvas.height;y+=pixelsPerPage){if(i||y)doc.addPage();const slice=document.createElement('canvas');slice.width=canvas.width;slice.height=Math.min(pixelsPerPage,canvas.height-y);slice.getContext('2d').drawImage(canvas,0,y,canvas.width,slice.height,0,0,canvas.width,slice.height);doc.addImage(slice.toDataURL('image/jpeg',.92),'JPEG',6,6,width,slice.height*width/slice.width,undefined,'FAST');slice.width=0;slice.height=0;}
    canvas.width=0;canvas.height=0;
   }
   return new File([doc.output('blob')],config.fileName+'.pdf',{type:'application/pdf'});
  }finally{host.remove();}
 }
 window.ObligationsExport=Object.freeze({version:'18.56.151-OBL05',pdf});
})();
