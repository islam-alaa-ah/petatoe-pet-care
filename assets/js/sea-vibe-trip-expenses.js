/* New-trip manual expenses reuse the existing trip and expense writers with stable replay keys. */
(function(){
  'use strict';
  const PREFIX='sea-vibe:trip-entry:v1:',UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  let rows=[],pending=null,editing=false,busy=false,revision=0,observedUser=null;
  const $=id=>document.getElementById(id),L=()=>window.PetatoeLocalization?.effectiveLanguage?.()==='en'?'en':'ar';
  const t=(key,vars={})=>window.PetatoeLocalization?.t?.('seaVibe.tripExpenses.'+key,vars)||key;
  const esc=value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const snapshot=()=>window.SeaVibeService?.getSnapshot?.()||{expenseCatalog:[],paymentMethods:[],trips:[]};
  const can=(screen,action)=>(window.CustomerPermissions?.canAction?.(screen,action)??window.PermissionEngine?.can?.(screen,action))===true;
  const owner=()=>window.PetatoeReadBatch.captureOwner();
  const key=user=>PREFIX+encodeURIComponent(user);
  const nonce=()=>globalThis.crypto?.randomUUID?.()||`${Date.now()}-${Math.random().toString(36).slice(2)}`;
  function failure(label,code='TRIP_EXPENSE_DRAFT'){const error=new Error(t(label));error.code=code;return error;}
  function show(label,type='info'){const status=$('seaVibeTripFormStatus');if(status){status.textContent=label;status.className='data-status '+(label?type:'hidden');}}
  function requirePermissions(){if(!can('seaVibeTripNew','add')||!can('seaVibeExpenseNew','add'))throw failure('permission','42501');}
  function guard(context){
    window.PetatoeReadBatch.assertOwner(context.owner);requirePermissions();
    if(context.revision!==revision||$('seaVibeTripNewView')?.classList.contains('hidden')!==false)throw failure('cancelled','READ_SESSION_CHANGED');
    if(navigator.onLine===false)throw failure('onlineRequired','TRIP_EXPENSE_ONLINE_REQUIRED');
  }
  function readDraft(){
    const user=owner().user;if(!user)return null;
    let raw;try{raw=localStorage.getItem(key(user));}catch(_){throw failure('storage');}
    if(!raw)return null;
    let draft;try{draft=JSON.parse(raw);}catch(_){throw failure('invalidDraft');}
    if(draft?.version!==1||draft.owner!==user||!draft.record||draft.record.id||!Array.isArray(draft.lines)||!draft.lines.length||typeof draft.tripDone!=='boolean'||!String(draft.tripKey||'').startsWith('sea_vibe:trip-create:')||!String(draft.expenseKey||'').startsWith('sea_vibe:expense-batch-create:')||!Number.isFinite(draft.createdAt)||draft.createdAt>Date.now()+60000||draft.tripDone&&!UUID.test(draft.tripId||''))throw failure('invalidDraft');
    if(Date.now()-draft.createdAt>90*86400000)throw failure('expiredDraft');
    validateLines(draft.lines,{references:false});return draft;
  }
  function persist(draft){
    try{const value=JSON.stringify(draft);localStorage.setItem(key(draft.owner),value);if(localStorage.getItem(key(draft.owner))!==value)throw Error('Storage verification failed');}
    catch(_){throw failure('storage');}
  }
  function catalog(){return (snapshot().expenseCatalog||[]).filter(row=>row.isActive!==false&&!row.isSystem&&row.allowTrip!==false);}
  const refName=row=>L()==='en'?(row.nameEn||row.nameAr||''):(row.nameAr||row.nameEn||'');
  function validateLines(lines,{references=true}={}){
    const available=new Set(catalog().map(row=>String(row.id)));
    const paymentMethods=new Set((snapshot().paymentMethods||[]).filter(row=>row.isActive!==false).map(row=>String(row.id)));
    return lines.map(line=>{
      const amount=String(line.amount??'').trim();
      if(!UUID.test(line.catalogId||'')||references&&!available.has(line.catalogId))throw failure('itemRequired');
      if(!/^\d{1,12}(\.\d{1,2})?$/.test(amount)||Number(amount)<=0||!Number.isSafeInteger(Math.round(Number(amount)*100)))throw failure('invalidAmount');
      if(line.paymentMethodId&&(!UUID.test(line.paymentMethodId)||references&&!paymentMethods.has(line.paymentMethodId)))throw failure('invalidPayment');
      return {catalogId:line.catalogId,amount:Number(amount),paymentMethodId:line.paymentMethodId||'',notes:String(line.notes||'').trim()};
    });
  }
  function render(){
    const section=$('seaVibeTripManualExpenses'),container=$('seaVibeTripManualExpenseRows');if(!section||!container)return;
    const hidden=editing||!can('seaVibeExpenseNew','add');section.hidden=hidden;section.classList.toggle('hidden',hidden);
    const s=snapshot(),items=catalog();
    container.innerHTML=rows.map((row,index)=>`<article class="sea-vibe-trip-expense-row" data-sv-trip-expense-row="${esc(row.key)}"><div class="sea-vibe-trip-expense-head"><strong>${esc(t('row',{number:index+1}))}</strong><button type="button" class="icon-btn" data-sv-remove-trip-expense="${esc(row.key)}" aria-label="${esc(t('remove',{number:index+1}))}" ${pending?'disabled':''}>×</button></div><div class="sea-vibe-trip-expense-fields"><label><span>${esc(t('item'))}</span><select data-sv-trip-expense-field="catalogId" required><option value="">${esc(t('selectItem'))}</option>${[...items,...(s.expenseCatalog||[]).filter(item=>pending&&String(item.id)===row.catalogId&&!items.some(other=>other.id===item.id))].map(item=>`<option value="${esc(item.id)}" ${String(item.id)===row.catalogId?'selected':''}>${esc(refName(item))}</option>`).join('')}</select></label><label><span>${esc(t('amount'))}</span><input data-sv-trip-expense-field="amount" type="number" inputmode="decimal" min="0.01" step="0.01" required value="${esc(row.amount)}"></label><label><span>${esc(t('payment'))}</span><select data-sv-trip-expense-field="paymentMethodId"><option value="">—</option>${(s.paymentMethods||[]).filter(item=>item.isActive!==false||pending&&item.id===row.paymentMethodId).map(item=>`<option value="${esc(item.id)}" ${String(item.id)===row.paymentMethodId?'selected':''}>${esc(refName(item))}</option>`).join('')}</select></label><label><span>${esc(t('notes'))}</span><input data-sv-trip-expense-field="notes" value="${esc(row.notes)}"></label></div></article>`).join('');
    lock();
  }
  function lock(){
    const fields=$('seaVibeTripEntryFields'),submit=document.querySelector('#seaVibeTripForm button[type="submit"]'),add=$('seaVibeTripAddExpenseBtn');
    if(fields)fields.disabled=busy||!!pending;
    if(submit){submit.disabled=busy||!can(editing?'seaVibeTrips':'seaVibeTripNew',editing?'edit':'add');submit.setAttribute('data-petatoe-i18n',pending?'seaVibe.tripExpenses.'+(pending.tripDone?'resumeExpenses':'retry'):'seaVibe.trip.save');submit.textContent=pending?t(pending.tripDone?'resumeExpenses':'retry'):window.PetatoeLocalization?.t?.('seaVibe.trip.save')||t('saveTrip');}
    if(add)add.disabled=busy||!!pending||editing||!can('seaVibeExpenseNew','add');
  }
  function restoreRecord(draft){
    const fields={seaVibeTripId:draft.tripDone?draft.tripId:'',seaVibeTripType:draft.record.tripTypeId,seaVibeTripDate:draft.record.date,seaVibeTripStartTime:draft.record.startTime,seaVibeTripDuration:draft.record.durationHours,seaVibeTripPeople:draft.record.peopleCount,seaVibeTripValue:draft.record.totalValue,seaVibeTripNotes:draft.record.notes,seaVibeTripCustomerId:draft.record.customerId||'',seaVibeTripCustomerNumberSearch:draft.record.customerNumber||'',seaVibeTripCustomerNameSearch:draft.record.customerName||''};
    for(const [name,value]of Object.entries(fields)){const input=$(name);if(input)input.value=String(value??'');}
    $('seaVibeTripType')?.dispatchEvent(new Event('change',{bubbles:true}));
    if(draft.tripDone){const trip=(snapshot().trips||[]).find(row=>row.id===draft.tripId);if(trip&&$('seaVibeTripSerialPreview'))$('seaVibeTripSerialPreview').value=trip.serial;}
  }
  function reset(options={}){
    if(busy)return;editing=options.editing===true;rows=[];pending=null;
    if(!editing){try{pending=readDraft();if(pending){rows=pending.lines.map((line,index)=>({...line,amount:String(line.amount),key:'resumed-'+index}));restoreRecord(pending);show(t(pending.tripDone?'pendingExpenses':'pendingTrip'));}}catch(error){show(error.message,'error');}}
    render();
  }
  function requiresSave(){if(editing)return false;return !!(rows.length||pending||readDraft());}
  async function save(record){
    if(busy)throw failure('saving','TRIP_EXPENSE_BUSY');
    const context={owner:owner(),revision};guard(context);busy=true;
    try{
      pending=readDraft()||pending;
      if(!pending){
        if(record.id)throw failure('newOnly');const lines=validateLines(rows);if(!lines.length)throw failure('itemRequired');
        pending={version:1,owner:context.owner.user,createdAt:Date.now(),record:JSON.parse(JSON.stringify({...record,id:''})),lines,tripKey:'sea_vibe:trip-create:'+nonce(),expenseKey:'sea_vibe:expense-batch-create:'+nonce(),tripDone:false,tripId:''};
        try{persist(pending);}catch(error){pending=null;throw error;}
      }
      lock();guard(context);
      if(!pending.tripDone){
        show(t('savingTrip'));
        const id=await window.SeaVibeService.saveTrip(JSON.parse(JSON.stringify(pending.record)),{operationKey:pending.tripKey,skipOfflineQueue:true});
        guard(context);if(!UUID.test(id||''))throw failure('incomplete');
        pending={...pending,tripId:id,tripDone:true};persist(pending);guard(context);restoreRecord(pending);lock();
      }
      guard(context);show(t('savingExpenses'));
      await window.SeaVibeService.addExpenses(pending.lines.map(line=>({...line,scope:'trip',tripId:pending.tripId,assetId:'',date:pending.record.date,taxCode:'none',paymentAccountId:'',file:null})),{operationKey:pending.expenseKey,skipOfflineQueue:true});
      guard(context);const id=pending.tripId;
      try{localStorage.removeItem(key(pending.owner));if(localStorage.getItem(key(pending.owner))!==null)throw Error('Storage clear failed');}catch(_){throw failure('storage');}
      pending=null;rows=[];render();return id;
    }catch(error){
      if(error?.code==='READ_SESSION_CHANGED')throw error;
      if(pending?.tripDone){const wrapped=failure('partial');wrapped.cause=error;throw wrapped;}
      throw error;
    }finally{busy=false;lock();}
  }
  document.addEventListener('click',event=>{
    const add=event.target.closest?.('#seaVibeTripAddExpenseBtn'),remove=event.target.closest?.('[data-sv-remove-trip-expense]');
    if(!add&&!remove)return;event.preventDefault();
    try{
      requirePermissions();if(editing||pending||busy)return;
      if(add){rows.push({key:nonce(),catalogId:'',amount:'',paymentMethodId:'',notes:''});render();$('seaVibeTripManualExpenseRows')?.querySelector('[data-sv-trip-expense-row]:last-child select')?.focus();}
      if(remove){rows=rows.filter(row=>row.key!==remove.dataset.svRemoveTripExpense);render();}
    }catch(error){show(error.message,'error');}
  });
  function input(event){
    const field=event.target.closest?.('[data-sv-trip-expense-field]'),node=field?.closest('[data-sv-trip-expense-row]');if(!field||!node||pending||busy)return;
    const row=rows.find(item=>item.key===node.dataset.svTripExpenseRow);if(row&&['catalogId','amount','paymentMethodId','notes'].includes(field.dataset.svTripExpenseField))row[field.dataset.svTripExpenseField]=field.value;
  }
  document.addEventListener('input',input);document.addEventListener('change',input);
  window.addEventListener('sea-vibe-data-updated',()=>{if(!editing&&!busy)render();});
  window.addEventListener('petatoe-language-changed',()=>{render();});
  window.addEventListener('kyum-view-changed',event=>{if(event.detail?.view!=='seaVibeTripNew')revision++;});
  observedUser=owner().user;
  for(const name of ['customer-auth-ready','kyum-auth-state-changed'])window.addEventListener(name,()=>{const current=owner().user;if(current===observedUser)return;observedUser=current;revision++;if(!busy)reset({editing});else{rows=[];pending=null;render();}});
  document.addEventListener('DOMContentLoaded',()=>{render();});
  window.SeaVibeTripExpenses=Object.freeze({version:'18.56.159-SVTRIP02',reset,requiresSave,save});
})();
