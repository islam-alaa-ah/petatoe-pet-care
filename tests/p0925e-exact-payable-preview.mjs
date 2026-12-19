// P09.25E arithmetic-only unit tests. All data synthetic. No remote access or dispatch.
import {reviewPrecisionContract,reviewExactPayable4dp} from "../supabase/functions/daftra-execution/financial-v3-preview.mjs";
import assert from "node:assert/strict";
const lines=[{id:"a",quantity:2,unit_price:"10.43",line_total:"20.86"},{id:"b",quantity:2,unit_price:"10.43",line_total:"20.86"},{id:"c",quantity:2,unit_price:"10.43",line_total:"20.86"},{id:"d",quantity:2,unit_price:"10.43",line_total:"20.86"},{id:"e",quantity:1,unit_price:"100.00",line_total:"100.00"},{id:"f",quantity:1,unit_price:"75.65",line_total:"75.65"}];
const base={reason:"LINE_GROSS_ROUNDING_HOLD",lineCount:6,collectionAmountMatched:true,quantitiesRecorded:false,totals:{beforeNet:"259.09",beforeVat:"38.86",beforeGross:"297.95",discountGross:"0.00",net:"259.09",vat:"38.86",gross:"297.95"}};
const result=reviewPrecisionContract(base,lines),candidate=result.exactPayableCandidate;
assert.equal(result.dispatchAllowed,false);assert.equal(candidate.mathVerified,true);assert.equal(candidate.candidateExactGross,"297.9500");assert.equal(candidate.adjustment,"-0.0035");assert.equal(candidate.sumRoundedGrossLines,"297.95");assert.equal(candidate.roundedNetUnitsAndLinesPreserved,true);assert.equal(candidate.remotePrecisionVerified,false);assert.equal(candidate.financialApproved,false);assert.equal(candidate.dispatchAllowed,false);assert.equal(candidate.writeAttempts,0);
assert.equal(reviewExactPayable4dp({...base,collectionAmountMatched:false},lines).mathVerified,false);
assert.equal(reviewExactPayable4dp(base,[...lines.slice(0,5),{...lines[5],id:"a"}]).mathVerified,false);
console.log("P0925E arithmetic-only PASS; remote acceptance remains HOLD");
