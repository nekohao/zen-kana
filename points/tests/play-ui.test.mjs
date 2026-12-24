// Isolated local regression for the mobile dial, choice sheets and admin estimates.
import assert from 'node:assert/strict';
import {pathToFileURL} from 'node:url';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
const {chromium}=await import(pathToFileURL(process.argv[2]));
const server=spawn(process.execPath,['points/tests/family-preview.mjs'],{env:{...process.env,POINTS_PREVIEW_PORT:'0'},stdio:['ignore','pipe','inherit']});
let browser;
try{
 const [message]=await Promise.race([once(server.stdout,'data'),once(server,'exit').then(()=>{throw Error('Preview startup failed')})]);
 const base=new URL(String(message).trim().split(' ').at(-1)).origin;
 assert.equal(new URL(base).hostname,'127.0.0.1');
 browser=await chromium.launch({headless:true,executablePath:process.argv[3]});
 for(const role of ['guest','admin']){
  const p=await browser.newPage({viewport:{width:390,height:844},hasTouch:true,reducedMotion:'reduce'});
  const sample=async name=>{
   if(process.env.POINTS_RENDER_SAMPLE!==name&&!(process.env.POINTS_RENDER_SAMPLE==='dialogs'&&['picker-duo','shop','odds','admin-bag'].includes(name)))return;
   await p.locator('#pointsApp').evaluate(e=>Promise.all(e.getAnimations({subtree:true}).filter(a=>a.effect.getTiming().iterations!==Infinity).map(a=>a.finished.catch(()=>{}))));
   console.log('sample:'+ (await p.screenshot({type:'jpeg',quality:80})).toString('base64'));
  };
  const errors=[];
  p.setDefaultTimeout(6500);
  p.on('pageerror',error=>{errors.push(error.message);console.error(error.message);});
  await p.route('**/*',route=>new URL(route.request().url()).origin===base?route.continue():route.abort());
  await p.goto(base+'/preview/index.html?demo=1&role='+role);
  const el=id=>p.locator(id);
  const click=id=>el(id).click();
  const visible=id=>el(id).waitFor({state:'visible'});
  await visible('#pointsApp:not([inert]) #scoreValue');
  await visible(role==='guest'?'#scoreValue:text-is("100")':'#scoreValue:text-is("90")');
  assert.equal(await el('.app-nav,#kitchenPage,#kitchenLayer,#familyScoreSettings,[data-notice-category="kitchen"]').count(),0);
  assert.equal(await el('[data-metric]').count(),3);
  for(const width of [320,390,430]){
   await p.setViewportSize({width,height:width===320?640:844});
   for(const metric of ['score','fat','wheel']){
    await click('[data-metric="'+metric+'"]');
    await visible('#pointsApp[data-ui-theme="'+metric+'"]');
    const dial=el(metric==='wheel'?'#wheelDisk':metric==='fat'?'.fat-lens':'#scoreRefreshBtn .score-lens');
    await dial.evaluate(e=>Promise.all(e.getAnimations({subtree:true}).filter(a=>a.effect.getTiming().iterations!==Infinity).map(a=>a.finished.catch(()=>{}))));
    const r=await dial.boundingBox();
    assert.ok(r&&Math.abs(r.width-r.height)<2&&r.x>=0&&r.y>0,metric+' circle');
    if(metric==='wheel')await visible('.wheel-pointer-gem');
    else assert.notEqual(await dial.evaluate(e=>getComputedStyle(e).backgroundImage),'none',metric+' original lens');
    if((process.env.POINTS_RENDER_SAMPLE===metric+width||process.env.POINTS_RENDER_SAMPLE==="all"&&width===390)&&role==='guest')console.log('sample:'+ (await p.screenshot({type:'jpeg',quality:80})).toString('base64'));
    if(metric==='wheel'){
     const labels=await el('.wheel-prize').evaluateAll(items=>items.map(e=>({...e.getBoundingClientRect().toJSON(),opacity:getComputedStyle(e).opacity})));
     assert.equal(labels.length,7);assert.ok(labels.every(l=>l.opacity==="1"));
     for(let i=0;i<labels.length;i++)for(const other of labels.slice(i+1)){
      const a=labels[i];
      assert.ok(a.right<=other.left||a.left>=other.right||a.bottom<=other.top||a.top>=other.bottom, width+' label collision '+i+' '+JSON.stringify([a,other]));
     }
     if(role==='guest')await el('#wheelItemNotice').click({trial:true});
     await el('#spinWheelActionBtn').click({trial:true});
    }

   }
  }
  if(role==='guest'){
   await click('#spinWheelActionBtn');await visible('#wheelResultLayer.open');await click('#wheelResultDoneBtn');
   for(const code of ['duo','stars','heart']){
    await click('#wheelItemNotice'); await click('[data-tool="'+code+'"]');
    await sample('picker-'+code);
    if(code==='duo')await click('[data-side="moon"]');
    await click('#wheelToolConfirmBtn');
    if(code==='heart'){
     await visible('#wheelDecisionLayer.open,#wheelResultLayer.open');
     if(await el('#wheelDecisionLayer').isVisible())await click('#wheelDecisionAcceptBtn');
    }
    await visible('#wheelResultLayer.open');
    if(code==='stars')for(let i=0;i<3;i++)await click('#starPieces button:enabled');
    assert.match(await el('#wheelResultPrize').textContent(),/^¥[1-9]/);
    await click('#wheelResultDoneBtn');
   }
   await click('[data-metric="score"]');await click('#redeemRewardBtn');
   await sample('shop');
   assert.deepEqual(await el('[data-reward]').evaluateAll(rows=>rows.map(r=>r.dataset.reward)),['wheel_ticket']);
   await click('[data-gift]');await click('#shopWeeklyGiftConfirmBtn');await click('#shopRevealDoneBtn');
   await click('[data-reward="wheel_ticket"]');await click('#shopItemConfirmBtn');await visible('#shopBalanceValue:text-is("90")');
  }else{
   await click('#settingsBtn');await click('#openWheelProbabilityBtn');
   await visible('#costForecast strong:text-is("¥30.00")');await sample('odds');await click('#wheelProbabilityPlusBtn');
   assert.notEqual(await el('#costForecast strong').textContent(),'¥30.00');
   await click('#resetWheelProbabilityDefaultBtn');
   assert.deepEqual(await el('[data-wheel-prob]').evaluateAll(rows=>rows.map(r=>Number(r.value))),[15,35,30,9,6,3,2]);
   await visible('#costForecast strong:text-is("¥30.00")');
   await click('#closeWheelProbabilityBtn');await click('#settingsBtn');await click('#openAdminInventoryBtn');
   await sample('admin-bag');
   await click('[data-adjust="stars"][data-by="1"]');
   await el('#playLetter').fill('本地演示');await click('#sendLetter');await visible('#sendLetter:disabled');
  }
  assert.deepEqual(errors,[]);console.log(role+' passed');await p.close();
 }
}finally{await browser?.close();server.kill();}
