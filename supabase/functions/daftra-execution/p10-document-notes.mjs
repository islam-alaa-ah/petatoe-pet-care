// Exact document notes; never use notes as evidence of segregated customer credit.
const validNumber=n=>typeof n==="string"&&/^[A-Za-z0-9/_-]{1,64}$/.test(n);
const validId=n=>typeof n==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(n);
export function contractReceiptNotes(number,receiptId){
 if(!validNumber(number)||!validId(receiptId))throw Error("P10_RECEIPT_CONTRACT_REFERENCE_HOLD");
 return "دفعة على حساب العقد رقم "+number+" | PETATOE-P10:"+receiptId.toLowerCase();
}
export function collectionInvoiceNotes(intent){
 if(!intent||typeof intent.reference!=="string"||!intent.reference)throw Error("P10_INVOICE_REFERENCE_HOLD");
 if(!Object.hasOwn(intent,"contractSession"))return intent.reference;
 const c=intent.contractSession;
 if(!c||typeof c!=="object"||Array.isArray(c)||Object.keys(c).sort().join(",")!=="contractNumber,ordinal,sessionCount"||!validNumber(c.contractNumber)||!Number.isInteger(c.ordinal)||!Number.isInteger(c.sessionCount)||c.ordinal<1||c.ordinal>c.sessionCount||c.sessionCount>120||!/^PETATOE-[a-f0-9]{64}$/.test(intent.reference))throw Error("P10_CONTRACT_SESSION_REFERENCE_HOLD");
 return intent.reference+" | جلسة "+c.ordinal+" من "+c.sessionCount+" — من العقد رقم "+c.contractNumber;
}
// Broader discovery only; exact note AND po_number are still required by readback.
export function collectionReferenceMatches(row,reference){
 return row?.po_number===reference||row?.notes===reference||(typeof row?.notes==="string"&&row.notes.startsWith(reference+" | "));
}
