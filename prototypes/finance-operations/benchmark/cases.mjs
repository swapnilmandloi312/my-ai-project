// Artificial data only. Expected outcomes are authored in this file, not inferred
// from matcher output. The fixed seed only varies identifiers and monetary amounts.
const SCENARIOS=['exact','split','partial','overpaid','unpaid','wrong_vendor','wrong_currency',
  'wrong_po','missing_ref','unknown_ref','po_suggestion','fuzzy_ref','ambiguous','duplicate_payment','duplicate_invoice','linked_hold'];
export function createCases(seed=91703, replications=16) {
  if (!Number.isSafeInteger(seed) || seed<0 || seed>0xffffffff ||
      !Number.isInteger(replications) || replications<1 || replications>100)
    throw new TypeError('invalid fixture settings');
  let state=seed;
  const rand=()=>{state=(Math.imul(1664525,state)+1013904223)>>>0;return state;};
  const cases=[];
  for (const scenario of SCENARIOS) for (let n=0;n<replications;n++) {
    const code=String(cases.length).padStart(4,'0');
    const inv={id:'DEMO-INV-'+code+'-A',vendorId:'DEMO-V-'+(rand()%13),
      poId:'DEMO-PO-'+code,currency:['USD','EUR','INR'][rand()%3],amountMinor:String(500+rand()%40000)};
    const p={...inv,id:'DEMO-PAY-'+code+'-A',invoiceId:inv.id};
    const second={...p,id:'DEMO-PAY-'+code+'-B'};
    const alt={...inv,id:inv.id.slice(0,-1)+'B'};
    const C={id:scenario+'-'+n,scenario,invoices:[inv],payments:[p],
      expected:{rejected:false,matched:1,held:0,suggestions:0,ambiguous:0,rule:null,delta:'0',candidateIds:[],paymentRules:[]}};
    const set=(x)=>Object.assign(C.expected,x);
    const held=(rule,candidateIds=[],ambiguous=0)=>set({matched:0,held:1,suggestions:candidateIds.length,
      ambiguous,rule:'NO_APPLICABLE_PAYMENT',delta:'-'+inv.amountMinor,candidateIds,paymentRules:[rule]});
    switch(scenario) {
      case 'split': { const v=Number(p.amountMinor);p.amountMinor=String(Math.floor(v/3));
        second.amountMinor=String(v-Number(p.amountMinor));C.payments.push(second);break; }
      case 'partial':p.amountMinor=String(Number(p.amountMinor)-1);set({matched:0,rule:'UNDERPAID',delta:'-1'});break;
      case 'overpaid':p.amountMinor=String(Number(p.amountMinor)+1);set({matched:0,rule:'OVERPAID',delta:'1'});break;
      case 'unpaid':C.payments=[];set({matched:0,rule:'NO_APPLICABLE_PAYMENT',delta:'-'+inv.amountMinor});break;
      case 'wrong_vendor':p.vendorId='DEMO-OTHER-V';held('VENDOR_MISMATCH');break;
      case 'wrong_currency':p.currency='JPY';held('CURRENCY_MISMATCH');break;
      case 'wrong_po':p.poId='DEMO-OTHER-PO';held('PO_MISMATCH');break;
      case 'missing_ref':p.invoiceId=null;p.poId='DEMO-OTHER-PO';held('MISSING_INVOICE_REFERENCE');break;
      case 'unknown_ref':p.invoiceId='DEMO-UNKNOWN';held('UNKNOWN_INVOICE_REFERENCE');break;
      case 'po_suggestion':p.invoiceId=null;held('UNREFERENCED_PO_REVIEW',[inv.id]);break;
      case 'fuzzy_ref':p.invoiceId=inv.id.slice(0,-1)+'X';held('FUZZY_REFERENCE_REVIEW',[inv.id]);break;
      case 'ambiguous':p.invoiceId=inv.id.slice(0,-1)+'X';C.invoices.push(alt);held('AMBIGUOUS_REVIEW',[inv.id,alt.id],1);break;
      case 'duplicate_payment':C.payments.push({...p});set({rejected:true});break;
      case 'duplicate_invoice':C.invoices.push({...inv});set({rejected:true});break;
      case 'linked_hold':second.vendorId='DEMO-OTHER-V';C.payments.push(second);
        set({matched:0,held:1,paymentRules:['VENDOR_MISMATCH']});break;
    }
    cases.push(C);
  }
  return {scope:'artificial_test_cases_only',seed,replications,cases};
}
