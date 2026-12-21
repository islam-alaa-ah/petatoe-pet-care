import {approvedTreasuryCategory} from './treasury-account-category.mjs';
// Receipt accounting observation. No dispatch, allocation, refund, or tax approval.
// The client_payment entity type is a candidate until confirmed by a real on-account receipt.
const id=x=>/^[1-9]\d{0,14}$/.test(String(x))&&Number.isSafeInteger(Number(x));
const same=(a,b)=>String(a)===String(b);
const minor=x=>{
 if(!["number","string"].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,12})?$/.test(String(x)))throw Error("P10_JOURNAL_AMOUNT_HOLD");
 const [a,b=""]=String(x).split(".");
 if(b.slice(2).replace(/0/g,"")!=="")throw Error("P10_JOURNAL_FRACTION_HOLD");
 return BigInt(a)*100n+BigInt(b.slice(0,2).padEnd(2,"0"));
};
const rate=x=>minor(x)===100n;
const account=(g,entity,entityId,cat)=>{
 const x=g?.rows?.[0];
 if(g?.reason!=="ACCOUNT_NATIVE_MATCH"||!Array.isArray(g.rows)||g.rows.length!==1||!id(x?.id)||x.entity_type!==entity||!same(x.entity_id,entityId)||!same(x.type,1)||!same(x.journal_cat_id,cat)||!same(x.branch_id,1)||!same(x.is_hidden,0)||x.disabled!=null&&!same(x.disabled,0))return null;
 return String(x.id);
};
export function verifyAccountReceiptJournal(plan,receiptId,clientGroup,treasuryGroup,journals){
 try{
  if(!plan||!id(receiptId)||!id(plan.client_id)||!id(plan.treasury_id)||plan.branch_id!==1||plan.currency_code!=="SAR"||!/^\d{4}-\d{2}-\d{2}$/.test(plan.date)||minor(plan.amount)<=0n)return {status:"scope_hold",journalId:null};
  const client=account(clientGroup,"client",plan.client_id,31),treasury=account(treasuryGroup,"treasury",plan.treasury_id,approvedTreasuryCategory(plan.treasury_id));
  if(!client||!treasury||client===treasury)return {status:"account_hold",journalId:null};
  if(!Array.isArray(journals))return {status:"read_hold",journalId:null};
  if(journals.length===0)return {status:"not_visible",journalId:null};
  if(journals.length!==1)return {status:"conflict",journalId:null};
  const j=journals[0],amount=minor(plan.amount);
  if(!id(j?.id)||j.entity_type!=="client_payment"||!same(j.entity_id,receiptId)||!same(j.branch_id,1)||j.date!==plan.date||j.currency_code!=="SAR"||!same(j.draft,0)||!same(j.is_automatic,1)||!rate(j.currency_rate)||!["total_debit","total_credit","currency_debit","currency_credit"].every(k=>minor(j[k])===amount))return {status:"conflict",journalId:null};
  if(Array.isArray(j.JournalTransaction)&&Array.isArray(j.journal_transaction))return {status:"conflict",journalId:null};
  const rows=j.JournalTransaction??j.journal_transaction;
  if(!Array.isArray(rows)||rows.length!==2||rows.some(x=>!id(x?.id))||new Set(rows.map(x=>String(x.id))).size!==2)return {status:"conflict",journalId:null};
  for(const [sub,acc,d,c] of [["treasury",treasury,amount,0n],["client",client,0n,amount]]){
   const hit=rows.filter(x=>x.subkey===sub);
   if(hit.length!==1)return {status:"conflict",journalId:null};
   const x=hit[0];
   if(!same(x.journal_id,j.id)||!same(x.journal_account_id,acc)||x.currency_code!=="SAR"||!rate(x.currency_rate)||minor(x.debit)!==d||minor(x.credit)!==c||minor(x.currency_debit)!==d||minor(x.currency_credit)!==c)return {status:"conflict",journalId:null};
  }
  return {status:"structure_match",journalId:Number(j.id)};
 }catch{return {status:"conflict",journalId:null}}
}
export async function observeAccountReceiptJournal(plan,receiptId,transport){
 try{
  const client=await transport.readAccountsByEntity("client",String(plan.client_id));
  const treasury=await transport.readAccountsByEntity("treasury",String(plan.treasury_id));
  if(!account(client,"client",plan.client_id,31)||!account(treasury,"treasury",plan.treasury_id,approvedTreasuryCategory(plan.treasury_id)))return {status:"account_hold",journalId:null};
  const journals=await transport.readClientReceiptJournalCandidate(receiptId);
  return verifyAccountReceiptJournal(plan,receiptId,client,treasury,journals);
 }catch{return {status:"read_hold",journalId:null}}
}
