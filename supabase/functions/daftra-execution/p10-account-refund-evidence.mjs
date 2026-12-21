import {approvedTreasuryCategory} from './treasury-account-category.mjs';
// P10.04 candidate only. No network I/O or financial authority. The available monetary credit and OAuth posting path remain unverified.
export function buildAccountRefundCandidate(input,clientGroup,treasuryGroup){
 const id=x=>["number","string"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
 const same=(a,b)=>String(a)===String(b);
 const account=(g,entity,entityId,cat)=>{
  const a=g?.rows?.[0];
  return g?.reason==="ACCOUNT_NATIVE_MATCH"&&Array.isArray(g.rows)&&g.rows.length===1&&id(a?.id)&&a.entity_type===entity&&same(a.entity_id,entityId)&&same(a.journal_cat_id,cat)&&same(a.type,1)&&same(a.branch_id,1)&&same(a.is_hidden,0)&&(a.disabled==null||same(a.disabled,0))?Number(a.id):null;
 };
 const hold={state:"hold",reason:"P10_REFUND_CANDIDATE_HOLD",dispatchAllowed:false,refundAllowed:false,availableCredit:null,financialPostingVerified:false,writeAttempts:0};
 try{
  if(!input||input.branchId!==1||input.currency!=="SAR"||!id(input.clientId)||!id(input.treasuryId)||typeof input.operationId!=="string"||!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(input.operationId)||typeof input.contractNumber!=="string"||!/^[A-Za-z0-9/_-]{1,64}$/.test(input.contractNumber)||typeof input.date!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(input.date)||new Date(input.date+"T00:00:00Z").toISOString().slice(0,10)!==input.date||typeof input.amount!=="string"||!/^(?:0|[1-9]\d{0,11})\.\d{2}$/.test(input.amount)||input.amount==="0.00")return hold;
  const clientAccountId=account(clientGroup,"client",input.clientId,31),treasuryAccountId=account(treasuryGroup,"treasury",input.treasuryId,approvedTreasuryCategory(input.treasuryId));
  if(!clientAccountId||!treasuryAccountId||clientAccountId===treasuryAccountId)return {...hold,reason:"P10_REFUND_ACCOUNT_HOLD"};
  const note="رد رصيد حساب العميل — العقد رقم "+input.contractNumber+" | PETATOE-P10-REFUND:"+input.operationId;
  return {...hold,state:"candidate",reason:"P10_REFUND_PREVIEW_ONLY",plan:{operationId:input.operationId,clientId:Number(input.clientId),treasuryId:Number(input.treasuryId),clientAccountId,treasuryAccountId,branchId:1,currency:"SAR",date:input.date,amount:input.amount,note},preview:{Expense:{amount:input.amount,date:input.date,currency_code:"SAR",journal_account_id:clientAccountId,treasury_id:Number(input.treasuryId),note,unique_id:input.operationId}}};
 }catch{return hold}
}
export function verifyAccountRefundEvidence(candidate,expectedRemoteId,expenses,journals){
 const id=x=>["number","string"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
 const same=(a,b)=>String(a)===String(b);
 const minor=x=>{if(!["number","string"].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,12})?$/.test(String(x)))throw Error("amount");const [a,b=""]=String(x).split(".");if(/[1-9]/.test(b.slice(2)))throw Error("fraction");return BigInt(a)*100n+BigInt(b.slice(0,2).padEnd(2,"0"))};
 const zeroOrNull=x=>x===null||minor(x)===0n;
 const result=(status,expenseId=null,journalId=null)=>({status,expenseId,journalId,dispatchAllowed:false,refundAllowed:false,financialPostingVerified:false,availableCredit:null,writeAttempts:0});
 try{
  const p=candidate?.plan;
  if(candidate?.state!=="candidate"||candidate.dispatchAllowed!==false||!p||!id(expectedRemoteId)||p.branchId!==1||p.currency!=="SAR"||!id(p.clientId)||!id(p.treasuryId)||!id(p.clientAccountId)||!id(p.treasuryAccountId)||same(p.clientAccountId,p.treasuryAccountId)||typeof p.note!=="string"||typeof p.operationId!=="string"||!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(p.operationId)||!p.note.endsWith("PETATOE-P10-REFUND:"+p.operationId)||minor(p.amount)<=0n)return result("scope_hold");
  if(!Array.isArray(expenses)||!Array.isArray(journals))return result("read_hold");
  if(expenses.length===0)return result("expense_not_visible");
  if(expenses.length!==1)return result("expense_conflict");
  const e=expenses[0],amount=minor(p.amount);
  if(!e||!same(e.id,expectedRemoteId)||!same(e.branch_id,1)||e.currency_code!=="SAR"||e.status!=="issued"||!same(e.is_income,0)||e.date!==p.date||e.note!==p.note||!same(e.journal_account_id,p.clientAccountId)||!same(e.treasury_id,p.treasuryId)||!(e.client_id===null||same(e.client_id,p.clientId))||e.supplier_id!==null||e.source_id!==null||e.source_type!==null||!same(e.recurring_expense_id,0)||!(e.accounts_data==="[]"||(Array.isArray(e.accounts_data)&&e.accounts_data.length===0))||minor(e.amount)!==amount||![0n,amount].includes(minor(e.total))||e.tax1_id!==null||e.tax2_id!==null||!["tax1_amount","tax2_amount","tax1_value","tax2_value"].every(k=>zeroOrNull(e[k]))||(Object.hasOwn(e,"unique_id")&&e.unique_id!==p.operationId))return result("expense_conflict");
  if(journals.length===0)return result("journal_not_visible");
  if(journals.length!==1)return result("journal_conflict");
  const j=journals[0];
  if(!id(j?.id)||j.entity_type!=="expense"||!same(j.entity_id,e.id)||!same(j.branch_id,1)||j.date!==p.date||j.currency_code!=="SAR"||!same(j.draft,0)||!same(j.is_automatic,1)||minor(j.currency_rate)!==100n||!["total_debit","total_credit","currency_debit","currency_credit"].every(k=>minor(j[k])===amount))return result("journal_conflict");
  if(Array.isArray(j.JournalTransaction)&&Array.isArray(j.journal_transaction))return result("journal_conflict");
  const rows=j.JournalTransaction??j.journal_transaction;
  if(!Array.isArray(rows)||rows.length!==2||rows.some(x=>!id(x?.id))||new Set(rows.map(x=>String(x.id))).size!==2)return result("journal_conflict");
  for(const [sub,acc,d,c] of [["account",p.clientAccountId,amount,0n],["treasury",p.treasuryAccountId,0n,amount]]){
   const hits=rows.filter(x=>x.subkey===sub);if(hits.length!==1)return result("journal_conflict");const x=hits[0];
   if(!same(x.journal_id,j.id)||!same(x.journal_account_id,acc)||x.currency_code!=="SAR"||minor(x.currency_rate)!==100n||minor(x.debit)!==d||minor(x.credit)!==c||minor(x.currency_debit)!==d||minor(x.currency_credit)!==c||x.tax_id!==null||!zeroOrNull(x.tax_debit)||!zeroOrNull(x.tax_credit))return result("journal_conflict");
  }
  return result("document_journal_structure_match",Number(e.id),Number(j.id));
 }catch{return result("evidence_conflict")}
}
