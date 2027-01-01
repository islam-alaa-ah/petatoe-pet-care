const fs=require('node:fs');const assert=require('node:assert/strict');
function verify(src){
 const start=src.indexOf(" function detailPanel(h,mode)"),end=src.indexOf('  if(mode==="contractsRenewals"){',start);
 const part=src.slice(start,end)+"\n h.append(panel);\n}";
 const el=(tag,text="",className="")=>{const n={tag,textContent:text,className,children:[],append(...items){this.children.push(...items)},addEventListener(){},querySelectorAll(){return []}};n.classList={add(...names){n.className+=" "+names.join(" ")}};return n};
 const card=(title,...items)=>{const x=el("section","","p10-card");x.append(el("h3",title),...items);return x};
 const row=(...items)=>{const x=el("div","","p10-row");x.append(...items);return x};
 const flatten=n=>[n,...n.children.flatMap(flatten)];
 const results=[];
 for(const lang of [false,true])for(const ready of [false,true])for(const state of ["not_dispatched","sent_unknown","verified"]){
  const root=el("div"),actions=[];const f={declared_received:"100.00",remaining_against_declarations:"935.00",local_contract_balance:{},receipts:[{id:"r",reference:"ref",received_date:"2027-01-01",amount:"100.00",method:"card"}],dispatch:{ready,receipts:[{id:"r",state,remote_id:17}]},capture_ready:true,reviews:[]};
  const fn=new Function("detail","finance","operational","data","el","card","row","t","en","localContractBalanceCard","canChange","canRemoteReceipt","receiptAction","button","field","receiptDateField","receiptRouteFields","dueRows","core","validateReceiptDate","change","root",part+";detailPanel(root,'contractsReceipts');");
  const button=(text,cb)=>{const b=el("button",text);b.cb=cb;return b};
  fn({contract:{number:"CTR",name:"Name",customer_name:"Name",start:"2027-01-01",end:"2027-01-29",value:"1035.00",status:"نشط"}},f,{}, {financial_ready:ready},el,card,row,x=>x,()=>lang,()=>card("balance"),()=>true,()=>true,(id,action)=>actions.push(action),button,()=>el("label"),()=>el("label"),()=>({method:el("label"),treasury:el("label")}),[],{},()=>{},()=>{},root);
  const panel=root.children[0],all=flatten(panel),byClass=k=>all.find(x=>x.className.split(/\s+/).includes(k)),form=byClass("p10-receipt-form"),history=byClass("p10-receipt-history"),ack=byClass("p10-receipt-ack"),send=all.find(x=>x.tag==="button"&&x.textContent===(lang?"Send receipt to Daftra":"إرسال سند القبض إلى دفترة")),recover=all.find(x=>x.tag==="button"&&x.textContent===(lang?"Reconcile without resending":"استكمال المطابقة دون إعادة إرسال"));
  let pass=!!form&&!!history&&!!ack&&panel.children.indexOf(form)<panel.children.indexOf(history)&&actions.length===0&&(state==="not_dispatched"?!!send&&send.disabled===!ready&&!recover:state==="sent_unknown"?!!recover&&!send:!send&&!recover);
  if(send&&ready){send.cb();pass=pass&&actions[0]==="contract_receipt_send"}else if(recover){recover.cb();pass=pass&&actions[0]==="contract_receipt_recover"}
  results.push({lang,ready,state,pass});
 }
 return results;
}
const r=verify(fs.readFileSync('assets/js/contracts-workspace.mjs','utf8'));assert.deepEqual(r.filter(x=>!x.pass),[]);console.log('P10_RECEIPTS_WORKSPACE_PASS '+r.length);
