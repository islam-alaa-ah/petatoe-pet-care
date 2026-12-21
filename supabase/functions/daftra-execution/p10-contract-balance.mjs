// Contract-specific estimate and current customer ledger. No dispatch or payout authority.
const id=x=>["number","string"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
const same=(a,b)=>String(a)===String(b);
const money=x=>{if(!["number","string"].includes(typeof x)||!/^(?:0|[1-9]\d{0,12})(?:\.\d{1,2}0*)?$/.test(String(x)))throw Error("P10_BALANCE_MONEY_HOLD");const [a,b=""]=String(x).split(".");return BigInt(a)*100n+BigInt(b.slice(0,2).padEnd(2,"0"))};
const fmt=x=>String(x/100n)+"."+String(x%100n).padStart(2,"0");
const net=x=>{const d=money(x?.debit),c=money(x?.credit);if(d>0n&&c>0n)throw Error("P10_BALANCE_NET_HOLD");return d-c};
const hold=reason=>({state:"hold",reason,proposedRefund:null,customerDebit:null,customerCredit:null,contractRemaining:null,protectedValue:null,priorObservedRefund:null,contractRefundEstimate:null});
const day=x=>typeof x==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&new Date(x+"T00:00:00Z").toISOString().slice(0,10)===x;
export function normalizeContractLedger(data,accountId,from,to){
 if(!id(accountId)||!day(from)||!day(to)||from>to)throw Error("P10_LEDGER_INPUT_HOLD");
 const f=data?.filters,a=data?.accounts?.[0],m=data?.meta,rows=data?.rows;
 const one=(x,v)=>Array.isArray(x)&&x.length===1&&same(x[0],v);
 if(data?.report?.key!=="ledger"||data.report.currency!=="SAR"||f?.date_from!==from||f?.date_to!==to||!one(f.journal_account_id,accountId)||!one(f.journals_branch_id,1)||!one(f.fy_id,0)||f.currency!=="SAR"||f.display_all_accounts!=="1"||f.journal_cat_id!==null||f.staff_id!==null||f.accounts_branch!==null||!Array.isArray(f.cost_center_id)||f.cost_center_id.length||!Array.isArray(f.tags)||f.tags.length||!Array.isArray(data.accounts)||data.accounts.length!==1||!same(a?.account_id,accountId)||a.currency!=="SAR"||!Array.isArray(rows)||rows.length>7000||m?.account_count!==1||m.row_count!==rows.length||a.rows!==rows.length)throw Error("P10_LEDGER_SCOPE_HOLD");
 let balance=net(a.opening),debits=0n,credits=0n,last=from;const seen=new Set(),out=[];
 for(const r of rows){
  if(!same(r.account_id,accountId)||r.currency!=="SAR"||!id(r.journal_id)||!id(r.transaction_id)||seen.has(String(r.transaction_id))||!day(r.date)||r.date<last||r.date<from||r.date>to||typeof r.description!=="string")throw Error("P10_LEDGER_ROW_HOLD");
  seen.add(String(r.transaction_id));last=r.date;const d=money(r.debit),c=money(r.credit);if(d>0n&&c>0n)throw Error("P10_LEDGER_ROW_HOLD");balance+=d-c;debits+=d;credits+=c;
  if(net(r.balance)!==balance)throw Error("P10_LEDGER_RUNNING_HOLD");
  out.push({journalId:String(r.journal_id),transactionId:String(r.transaction_id),date:r.date,description:r.description,debit:fmt(d),credit:fmt(c)});
 }
 const tot=data.totals?.SAR;
 if(Object.keys(data.totals??{}).length!==1||money(a.period.debit)!==debits||money(a.period.credit)!==credits||net(a.closing)!==balance||money(tot?.debit)!==debits||money(tot?.credit)!==credits||net(tot?.balance)!==balance)throw Error("P10_LEDGER_TOTAL_HOLD");
 return {accountId:String(accountId),from,to,customerDebit:fmt(balance>0n?balance:0n),customerCredit:fmt(balance<0n?-balance:0n),rows:out};
}
export function calculateContractRefundEstimate(scope,observed,ledger){
 try{
  if(observed?.observed!==true||observed.reason!=="P10_POOLED_DOCUMENTS_OBSERVED"||observed.pendingReceiptCount!==0||observed.reviewCount!==0||!ledger||!Array.isArray(scope.sessions)||!Array.isArray(scope.refundEvidence)||!Array.isArray(ledger.rows)||scope.refundEvidence.length>1000)return hold("P10_BALANCE_EVIDENCE_HOLD");
  const value=money(scope.contractValue);let sessionTotal=0n,protectedValue=0n;
  for(const s of scope.sessions){if(typeof s.protected!=="boolean"||s.state==="linked"&&!s.protected)return hold("P10_BALANCE_SESSION_HOLD");const v=money(s.amount);sessionTotal+=v;if(s.protected)protectedValue+=v;}
  if(sessionTotal!==value||protectedValue<money(observed.sessionGross))return hold("P10_BALANCE_CONTRACT_TOTAL_HOLD");
  const credit=money(ledger.customerCredit),debit=money(ledger.customerDebit);
  if(credit>0n&&debit>0n)return hold("P10_BALANCE_LEDGER_HOLD");
  let prior=0n;const seen=new Set();
  for(const x of scope.refundEvidence){
   if(!id(x.journalId)||!id(x.expenseId)||seen.has(String(x.journalId))||!day(x.date))return hold("P10_BALANCE_REFUND_HISTORY_HOLD");
   seen.add(String(x.journalId));const v=money(x.amount);
   const hits=ledger.rows.filter(r=>same(r.journalId,x.journalId)&&r.date===x.date);
   if(hits.length!==1||money(hits[0].debit)!==v||money(hits[0].credit)!==0n)return hold("P10_BALANCE_REFUND_HISTORY_HOLD");
   prior+=v;
  }
  const paid=money(observed.contractReceiptTotal),remaining=value-protectedValue,due=paid>protectedValue+prior?paid-protectedValue-prior:0n;
  const estimate=due<remaining?due:remaining,proposed=estimate<credit?estimate:credit;
  // A net credit can contain other contracts, credit notes or outside payments.
  // These amounts are an upper bound for review, not verified cash available.
  return {state:"estimate",reason:"P10_BALANCE_PROPOSED_ONLY",proposedRefund:fmt(proposed),customerDebit:fmt(debit),customerCredit:fmt(credit),contractRemaining:fmt(remaining),protectedValue:fmt(protectedValue),priorObservedRefund:fmt(prior),contractRefundEstimate:fmt(estimate)};
 }catch{return hold("P10_BALANCE_EVIDENCE_HOLD")}
}
