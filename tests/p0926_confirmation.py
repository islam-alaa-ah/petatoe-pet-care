# Offline browser test. Run with Python Playwright and Chromium installed.
from pathlib import Path
from playwright.sync_api import sync_playwright
import re, shutil, os
root=Path(__file__).resolve().parents[1]
dialog=re.search(r'<dialog id="installationQuantityConfirmationDialog".*?</dialog>',(root/'index.html').read_text(),re.S)[0]
source=(root/'assets/js/installation-completion.js').read_text()
source=source.replace('document.addEventListener("DOMContentLoaded",()=>{','window.openTest=openQuantityConfirmation;window.saveTest=saveWorkspace;window.invalidateTest=invalidateP09Review;document.addEventListener("DOMContentLoaded",()=>{')
with sync_playwright() as pw:
 browser=pw.chromium.launch(executable_path=os.environ.get('CHROMIUM_PATH') or shutil.which('chromium'),args=['--no-sandbox'])
 for width in (390,1440):
  for theme in ('light','dark'):
   for lang in ('ar','en'):
    p=browser.new_page(viewport={'width':width,'height':850},color_scheme=theme)
    errors=[]
    p.on('pageerror',lambda err: errors.append(str(err)))
    p.set_default_timeout(3500)
    p.set_content(f'<html lang="{lang}" dir="{"rtl" if lang=="ar" else "ltr"}" data-theme="{theme}"><body><div id="installationCompletionView" class="hidden"></div>{dialog}</body></html>')
    p.add_style_tag(path=str(root/'assets/css/installation-completion.css'))
    p.evaluate("""()=>{
    window.calls=0;window.saved=[];window.writes=0;
    window.CustomerAuth={getState:()=>({user:{id:'a'}})};
    window.CustomerPermissions={canAction:()=>true,currentRole:()=>'super_admin'};
    window.PetatoeLocalization={effectiveLanguage:()=>document.documentElement.lang};
    window.appointment={id:'r',visitId:'v',requestNumber:'INS-2026-000001',customerName:'Fixture'};
    window.line={requestServiceId:'s',serviceTypeId:'t',serviceName:'Service',requestedQuantity:1,quantity:1,remainingQuantity:1,scheduledCurrentQuantity:1,executedQuantity:0,unitPrice:338};
    window.InstallationsServiceSafe={
     requestEditDetail:async()=>({services:[line],collection:{amountCollected:387.90,paymentMethod:'تحويل بنكي'}}),
     requestEditOptions:async()=>({serviceTypes:[{id:'t',name:'Service'}]}),
     completionQuantitySummary:async()=>[line],completionCollectionRecoveryState:async()=>null,
     reviewDaftraIssueHandoff:async()=>{calls++;return {scopeReady:true,generalEligible:true}},
     saveCompletionWorkspace:async x=>saved.push(x.collection.amountCollected),
     prepareDaftraIssuePilot:async()=>{writes++}
    };
    }""")
    p.add_script_tag(content=source)
    p.evaluate("document.dispatchEvent(new Event('DOMContentLoaded'))")
    p.evaluate("openTest(appointment)")
    p.wait_for_function("calls===1")
    assert p.locator('#p09PilotSave').is_visible(),errors
    assert ('تأكيد وإصدار' if lang=='ar' else 'Confirm and issue') in p.locator('#p09PilotSave').inner_text()
    assert p.locator('#installationQuantityAmountCollected').input_value()=='387.90'
    p.evaluate("""()=>{const a=document.querySelector('#installationQuantityAmountCollected');a.value='٣٨٧٫٨٩';for(const e of ['input','change'])a.dispatchEvent(new Event(e,{bubbles:true}))}""")
    assert not p.locator('#p09PilotSave').is_visible()
    p.evaluate("saveTest()")
    assert p.evaluate('saved')==[387.89]
    p.evaluate("""()=>{const a=document.querySelector('#installationQuantityAmountCollected');a.value='390.00';a.dispatchEvent(new Event('change',{bubbles:true}))}""")
    assert p.evaluate("saveTest().then(()=>false,()=>true)")
    p.evaluate("document.getElementById('installationQuantityConfirmationDialog').close()")
    p.wait_for_timeout(40)
    p.evaluate("window.CustomerPermissions.currentRole=()=> 'viewer';openTest(appointment)")
    p.wait_for_timeout(80)
    assert p.evaluate('[calls,writes]')==[1,0]
    assert not errors,errors
    print('PASS',width,theme,lang)
    if width==390 and theme=='light' and lang=='ar':
     p.evaluate("document.getElementById('installationQuantityConfirmationDialog').close()")
     p.wait_for_timeout(50)
     p.evaluate("""async()=>{
      CustomerPermissions.currentRole=()=> 'super_admin';
      window.calls=0;
      InstallationsServiceSafe.reviewDaftraIssueHandoff=async()=>++calls===1?{evidenceRefresh:'pending',scopeReady:true,generalEligible:false}:{scopeReady:true,generalEligible:true};
      await openTest(appointment);
     }""")
     p.wait_for_function("calls===2",timeout=7500)
     assert p.locator('#p09PilotSave').is_visible()
     p.evaluate("""()=>{const x=document.getElementById('installationQuantityNoInvoice');x.checked=true;x.dispatchEvent(new Event('change',{bubbles:true}))}""")
     p.wait_for_timeout(550)
     assert not p.locator('#p09PilotSave').is_visible()
     assert p.evaluate('[calls,writes]')==[2,0]
     assert not errors,errors
    p.close()
 browser.close()
