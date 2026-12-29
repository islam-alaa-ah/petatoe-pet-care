// UNWIRED DRAFT: pure calculation only. No remote write, API adapter or financial authority.
// availableCredit must come from a verified native available-credit source, not a ledger net.
const id=x=>typeof x==='string'&&/^[1-9]\d{0,14}$/.test(x);
const minor=x=>{if(typeof x!=='string'||!/^\d{1,12}(?:\.\d{1,2}0*)?$/.test(x))throw Error('P10_ALLOCATION_PRECISION_HOLD');const [a,b='']=x.split('.');return BigInt(a)*100n+BigInt(b.slice(0,2).padEnd(2,'0'))};
const fmt=x=>String(x/100n)+'.'+String(x%100n).padStart(2,'0');
const hold=reason=>({state:'hold',reason,dispatchAllowed:false,writeAttempts:0,amount:null});
export function previewCreditAllocation({scope,invoice,balance,operation}={}){
 try{
  if(operation==='sent_unknown')return hold('P10_ALLOCATION_RECOVERY_ONLY');
  if(operation!=='new')return hold('P10_ALLOCATION_ALREADY_RESERVED');
  if(scope?.verified!==true||scope.invoiceJournalVerified!==true||scope.sessionLinkVerified!==true||scope.pendingReceipt!==false||scope.refundPending!==false||!id(scope.clientId)||!id(scope.invoiceId)||scope.branchId!=='1'||scope.currency!=='SAR'||!/^PETATOE-[a-f0-9]{64}$/.test(scope.reference??''))return hold('P10_ALLOCATION_SCOPE_HOLD');
  if(invoice?.id!==scope.invoiceId||invoice.clientId!==scope.clientId||invoice.branchId!==scope.branchId||invoice.currency!==scope.currency||invoice.reference!==scope.reference||invoice.valid!==true||invoice.finalized!==true||invoice.refundFree!==true)return hold('P10_ALLOCATION_INVOICE_HOLD');
  const gross=minor(invoice.gross),paid=minor(invoice.paid),unpaid=minor(invoice.unpaid);
  if(gross<=0n||gross!==minor(scope.gross)||paid+unpaid!==gross)return hold('P10_ALLOCATION_TOTAL_HOLD');
  if(invoice.paymentEvidenceVerified!==true||minor(invoice.verifiedClientCredit)!==paid)return hold('P10_ALLOCATION_PAYMENT_HOLD');
  if(unpaid===0n)return {state:'no_action',reason:'P10_ALLOCATION_ALREADY_PAID',dispatchAllowed:false,writeAttempts:0,amount:'0.00',unpaidAfter:'0.00'};
  if(balance?.source!=='native_available_credit'||balance.coverageVerified!==true||balance.fresh!==true||balance.clientId!==scope.clientId||balance.currency!==scope.currency||balance.branchId!==scope.branchId||balance.automaticPayment!==false)return hold('P10_ALLOCATION_BALANCE_HOLD');
  // A policy for other unpaid invoices is not yet verified; never silently spend a pooled balance.
  if(minor(balance.otherOutstanding)>0n)return hold('P10_ALLOCATION_OTHER_INVOICES_REVIEW');
  const available=minor(balance.availableCredit),apply=available<unpaid?available:unpaid;
  return {state:apply===0n?'no_action':'preview',reason:apply===0n?'P10_ALLOCATION_NO_CREDIT':'P10_ALLOCATION_PREVIEW_ONLY',dispatchAllowed:false,writeAttempts:0,amount:fmt(apply),unpaidAfter:fmt(unpaid-apply),availableAfter:fmt(available-apply)};
 }catch{return hold('P10_ALLOCATION_EVIDENCE_HOLD')}
}
