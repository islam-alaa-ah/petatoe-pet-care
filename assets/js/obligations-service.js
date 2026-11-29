(function(){
 'use strict';
 const VERSION='18.56.150-OBL04';
 const currentUser=()=>window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id||null;
 const errors=Object.freeze({DENIED:'denied',INVALID_INPUT:'invalidInput',INVALID_AMOUNT:'invalidAmount',INVALID_DATE:'invalidDate',NOT_FOUND:'notFound',CONFLICT:'conflict',ARCHIVED:'archived',SCHEDULE_LOCKED:'scheduleLocked',REQUIRED_REASON:'requiredReason',POSITIVE_PAYMENT:'positivePayment',ALREADY_PAID:'alreadyPaid',NOT_LATEST_PAYMENT:'notLatestPayment',REQUEST_MISMATCH:'requestMismatch',EXPORT_LIMIT:'exportLimit',INVALID_PERIOD:'invalidPeriod'});
 async function rpc(name,args){
  if(navigator.onLine===false)throw Object.assign(new Error('offline'),{translationKey:'obligations.error.offline',definite:true});
  if(!window.customerSupabase)throw Object.assign(new Error('setup'),{translationKey:'obligations.error.backendUnavailable',definite:true});
  const account=currentUser();
  const {data,error}=await window.customerSupabase.rpc(name,args);
  if(account!==currentUser())throw Object.assign(new Error('session'),{translationKey:'obligations.error.sessionChanged',definite:true});
  if(error){const match=/OBL_([A-Z_]+)/.exec(error.message||'');throw Object.assign(new Error(error.message||'RPC'),{code:error.code,translationKey:'obligations.error.'+(errors[match?.[1]]||((error.code==='PGRST202'||error.code==='42883')?'backendUnavailable':'invalidInput')),definite:Boolean(match||/^22|^23|^42|^PGRST/.test(error.code||''))});}
  return data;
 }
 window.ObligationsService=Object.freeze({version:VERSION,list:filter=>rpc('obligations_snapshot',{p_filter:filter}),detail:id=>rpc('obligations_snapshot',{p_filter:{mode:'detail',id}}),command:(action,payload,id)=>rpc('obligations_command',{p_action:action,p_payload:payload,p_request_id:id}),currentUser});
})();
