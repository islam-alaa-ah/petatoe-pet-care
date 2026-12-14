/* Explicit A4 coordinates keep RTL numbers and the expense amount column inside their cells. */
(function(){
  'use strict';
  const FONT='assets/fonts/am1/DejaVuSans.ttf',LOGO='assets/images/sea-vibe-report-logo.webp';
  const C={ink:[16,45,82],muted:[82,103,131],blue:[24,84,154],gold:[184,137,35],line:[219,229,242],soft:[243,247,253],positive:[17,108,83],negative:[163,39,55],white:[255,255,255]};
  let resourcePromise;
  const clean=value=>String(value??'').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u200e\u200f\u202a-\u202e\u2066-\u2069]/g,'');
  function base64(buffer){let result='';const bytes=new Uint8Array(buffer);for(let i=0;i<bytes.length;i+=16384)result+=String.fromCharCode(...bytes.subarray(i,i+16384));return btoa(result);}
  function resources(){
    if(!resourcePromise)resourcePromise=(async()=>{
      const controller=new AbortController(),timer=setTimeout(()=>controller.abort(),20000);
      try{
        const files=await Promise.all([FONT,LOGO].map(async path=>{const response=await fetch(new URL(path,document.baseURI),{credentials:'same-origin',cache:'force-cache',signal:controller.signal});if(!response.ok)throw Error('TRIP_PDF_ASSET_UNAVAILABLE');return response.arrayBuffer();}));
        return {font:base64(files[0]),logo:new Uint8Array(files[1])};
      }finally{clearTimeout(timer);}
    })().catch(error=>{resourcePromise=null;throw error;});
    return resourcePromise;
  }
  async function create(data,{assertCurrent=()=>{}}={}){
    assertCurrent();if(!window.jspdf?.jsPDF)throw Error('TRIP_PDF_LIBRARY_UNAVAILABLE');
    const assets=await resources();assertCurrent();
    const doc=new window.jspdf.jsPDF({orientation:'portrait',unit:'mm',format:'a4',compress:true,putOnlyUsedFonts:true});
    doc.addFileToVFS('SeaVibeReport.ttf',assets.font);doc.addFont('SeaVibeReport.ttf','SeaVibeReport','normal');doc.setR2L(false);
    const rtl=data.language==='ar',start=10,end=200,width=190,bottom=270,lineHeight=4.7,pad=3.2;
    const label=(key,vars={})=>clean(window.PetatoeLocalization.t('seaVibe.tripSummary.'+key,vars));
    const money=value=>new Intl.NumberFormat('en-US',{minimumFractionDigits:2,maximumFractionDigits:2}).format(value/100);
    let y=0;
    function font(size=9,latin=false){doc.setFont(latin?'helvetica':'SeaVibeReport','normal');doc.setFontSize(size);}
    function text(value,x,at,{size=9,align=rtl?'right':'left',color=C.ink,latin=false,bold=false}={}){
      font(size,latin);doc.setTextColor(...color);doc.setDrawColor(...color);doc.setLineWidth(.06);
      doc.text(clean(value),x,at,{align,renderingMode:bold?'fillThenStroke':'fill'});
    }
    function wrap(value,available,size=9){
      font(size);const result=[];
      const measure=part=>doc.getTextWidth(doc.processArabic(clean(part)));
      for(const paragraph of clean(value).split('\n')){
        if(!paragraph){result.push('');continue;}
        let line='';
        for(const word of paragraph.split(/\s+/)){
          let candidate=line?line+' '+word:word;
          if(measure(candidate)<=available){line=candidate;continue;}
          if(line){result.push(line);line='';}
          let fragment='';
          for(const character of word){if(fragment&&measure(fragment+character)>available){result.push(fragment);fragment='';}fragment+=character;}
          line=fragment;
        }
        result.push(line);
      }
      return result.length?result:[''];
    }
    function header(first){
      assertCurrent();doc.setFillColor(...C.white);doc.rect(0,0,210,297,'F');doc.setFillColor(36,116,216);doc.rect(0,0,210,1,'F');
      const logoWidth=first?38:20,logoX=rtl?start:end-logoWidth;
      doc.addImage(assets.logo,'WEBP',logoX,first?8:5,logoWidth,logoWidth*1196/1284,'sea-vibe-logo','FAST');
      const edge=rtl?end:start,align=rtl?'right':'left';
      text('SEA VIBE',edge,first?16:11,{size:first?16:12,align,latin:true,color:C.gold,bold:true});
      text(label('title',{number:data.number}),edge,first?28:20,{size:first?17:11,align,bold:true});
      text(data.serial,edge,first?39:27,{size:9,align,latin:true,color:C.muted});
      const rule=first?49:33;doc.setDrawColor(...C.gold);doc.setLineWidth(.5);doc.line(start,rule,end,rule);y=rule+10;
    }
    function nextPage(){doc.addPage();header(false);}
    function field(key,value,x,at,cellWidth,{numeric=false}={}){
      const edge=rtl?x+cellWidth:x;const lines=wrap(value,cellWidth,10);
      if(at+6+lines.length*lineHeight>180)throw Error('TRIP_PDF_METADATA_TOO_LARGE');
      text(label(key),edge,at,{size:8,color:C.muted});
      lines.forEach((line,index)=>text(line,edge,at+6+index*lineHeight,{size:10,bold:true,latin:numeric}));
      return at+6+lines.length*lineHeight;
    }
    header(true);
    const cellWidth=58,cellX=index=>rtl?end-cellWidth-index*66:start+index*66;
    const date=rtl?data.date.split('-').reverse().join(' / '):new Intl.DateTimeFormat('en-GB',{year:'numeric',month:'long',day:'numeric',timeZone:'Asia/Riyadh'}).format(new Date(data.date+'T12:00:00+03:00'));
    const firstRow=Math.max(field('date',date,cellX(0),y,cellWidth,{numeric:rtl}),field('time',data.startTime,cellX(1),y,cellWidth,{numeric:true}),field('duration',data.duration===.5?label('halfHour'):label('hours',{count:data.duration}),cellX(2),y,cellWidth));
    y=firstRow+7;
    const secondRow=Math.max(field('type',data.type,cellX(0),y,cellWidth),field('people',String(data.people),cellX(1),y,cellWidth,{numeric:true}));
    const customerEnd=field('customer',data.customerName,cellX(2),y,cellWidth);
    const numberEnd=field('customerNumber',data.customerNumber,cellX(2),customerEnd+3,cellWidth,{numeric:/^[\d\s+().-]+$/.test(data.customerNumber)});
    y=Math.max(secondRow,numberEnd)+6;
    const cards=[['tripValue',data.totals.value],['expenseTotal',data.totals.expenses],[data.totals.profit<0?'netLoss':'netProfit',data.totals.profit]];
    for(let i=0;i<cards.length;i++){
      const x=rtl?end-60.7-i*64.65:start+i*64.65,edge=rtl?x+56.7:x+4,[key,value]=cards[i];
      doc.setFillColor(...C.soft);doc.roundedRect(x,y,60.7,30,2.5,2.5,'F');doc.setDrawColor(...(i===2?C.gold:C.line));doc.setLineWidth(.45);doc.line(x+1,y+30,x+59.7,y+30);
      text(label(key),edge,y+7,{size:8,color:C.muted});
      font(17,true);const amount=money(value),size=Math.min(17,17*52/Math.max(52,doc.getTextWidth(amount)));
      text(amount,edge,y+18,{size,latin:true,bold:true,color:i===2?(value<0?C.negative:C.positive):C.ink});
      text(label('sar'),edge,y+25,{size:7,color:C.muted});
    }
    y+=40;text(label('status')+': '+label(data.status),rtl?end:start,y,{size:8,color:C.muted});y+=10;
    const columns=rtl?[{key:'item',x:150,w:50},{key:'description',x:50,w:100},{key:'amount',x:10,w:40}]:[{key:'item',x:10,w:50},{key:'description',x:60,w:100},{key:'amount',x:160,w:40}];
    const [itemCol,descriptionCol,amountCol]=columns;
    function tableHeader(){
      text(label('expenseDetails'),rtl?end:start,y,{size:11,bold:true});y+=5;
      doc.setFillColor(...C.blue);doc.rect(start,y,width,11,'F');
      for(const column of columns)text(label(column.key),rtl?column.x+column.w-pad:column.x+pad,y+7,{size:8.5,color:C.white,bold:true});
      y+=11;
    }
    function newTablePage(){nextPage();tableHeader();}
    tableHeader();
    for(let index=0;index<data.expenses.length;index++){
      const row=data.expenses[index],items=wrap(row.label,itemCol.w-2*pad,8.8),descriptions=wrap(row.description,descriptionCol.w-2*pad,8.4);
      let cursor=0,first=true;const count=Math.max(items.length,descriptions.length);
      const required=count*lineHeight+2*pad;
      if(required<=205&&y+required>bottom)newTablePage();
      while(cursor<count){
        let capacity=Math.floor((bottom-y-2*pad)/lineHeight);
        if(capacity<1){newTablePage();capacity=Math.floor((bottom-y-2*pad)/lineHeight);}
        const take=Math.min(count-cursor,capacity),height=Math.max(12,take*lineHeight+2*pad);
        if(y+height>bottom){newTablePage();continue;}
        doc.setFillColor(...(index%2?C.soft:C.white));doc.rect(start,y,width,height,'F');
        for(let line=0;line<take;line++){
          if(items[cursor+line])text(items[cursor+line],rtl?itemCol.x+itemCol.w-pad:itemCol.x+pad,y+pad+3+line*lineHeight,{size:8.8});
          if(descriptions[cursor+line])text(descriptions[cursor+line],rtl?descriptionCol.x+descriptionCol.w-pad:descriptionCol.x+pad,y+pad+3+line*lineHeight,{size:8.4});
        }
        if(first)text(money(row.amount),amountCol.x+amountCol.w-pad,y+pad+3,{size:10,align:'right',latin:true});
        doc.setDrawColor(...C.line);doc.setLineWidth(.2);doc.line(start,y+height,end,y+height);y+=height;cursor+=take;first=false;
      }
      if(index%25===24){await new Promise(resolve=>setTimeout(resolve,0));assertCurrent();}
    }
    if(!data.expenses.length){text(label('noExpenses'),rtl?end-pad:start+pad,y+8,{size:9});y+=15;}
    if(y+12>bottom)newTablePage();
    doc.setFillColor(...C.soft);doc.rect(start,y,width,12,'F');doc.setDrawColor(...C.gold);doc.setLineWidth(.5);doc.line(start,y,end,y);
    text(label('expenseTotal'),rtl?end-pad:start+pad,y+8,{size:9,bold:true});text(money(data.totals.expenses),amountCol.x+amountCol.w-pad,y+8,{size:10,align:'right',latin:true,bold:true});y+=23;
    const noteLines=wrap(data.notes||'—',width-6,9);
    function notesHeader(){if(y+17>bottom)nextPage();text(label('notes'),rtl?end:start,y,{size:11,bold:true});y+=7;}
    notesHeader();
    for(const line of noteLines){if(y+lineHeight>bottom){nextPage();notesHeader();}text(line,rtl?end-3:start+3,y,{size:9,color:C.muted});y+=lineHeight;}
    const pages=doc.getNumberOfPages();
    for(let number=1;number<=pages;number++){
      assertCurrent();doc.setPage(number);doc.setDrawColor(...C.line);doc.setLineWidth(.25);doc.line(start,279,end,279);
      text(label('internal')+' - SEA VIBE',rtl?end:start,284,{size:7,color:C.muted});
      text(label('generatedAt')+': '+data.generatedAt,rtl?end:start,289,{size:6.7,color:C.muted});
      text(label('page',{number,total:pages}),rtl?start:end,287,{size:7,align:rtl?'left':'right',color:C.muted});
    }
    doc.setProperties({title:'SEA VIBE - Trip Summary '+clean(data.serial),subject:'Trip summary',author:'SEA VIBE',creator:'SEA VIBE'});
    const serial=String(data.serial).replace(/[^a-zA-Z0-9_-]/g,'_');assertCurrent();
    return new File([doc.output('arraybuffer')],`SEA-VIBE-Trip-Summary-${serial}.pdf`,{type:'application/pdf'});
  }
  window.SeaVibeTripPdf=Object.freeze({version:'18.56.159-SVTRIP02',create});
})();
