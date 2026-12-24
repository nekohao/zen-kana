// Shared app chrome across pages, roles and metric themes; localhost only.
import assert from 'node:assert/strict';
import {pathToFileURL} from 'node:url';
import path from 'node:path';
const {chromium}=await import(pathToFileURL(process.argv[2]));
const browser=await chromium.launch({headless:true,executablePath:process.argv[3]});
const origin='http://127.0.0.1:'+Number(process.env.POINTS_PREVIEW_PORT||4180);
const errors=[];let checks=0;
const check=(a,b,label)=>{assert.deepEqual(a,b,label);checks++;};
async function settle(p){await p.locator('#pointsApp').evaluate(el=>Promise.all(el.getAnimations({subtree:true}).filter(a=>a.effect.getTiming().iterations!==Infinity).map(a=>a.finished.catch(()=>{}))));}
async function page(role){
 const p=await browser.newPage({viewport:{width:390,height:844},hasTouch:true});
 p.on('pageerror',e=>errors.push(e.message));
 await p.route('**/*',r=>new URL(r.request().url()).origin===origin?r.continue():r.abort());
 await p.goto(origin+'/preview/index.html?role='+role+'&demo=1');
 await p.locator('.points-access-locked').waitFor({state:'detached'});return p;
}
async function header(p){return p.locator('#pointsApp').evaluate(app=>{
 const h=app.querySelector('.topbar');
 return [...h.querySelectorAll('.app-brand-title,.app-brand-icon,.points-top-actions button')].map(e=>{
  const r=e.getBoundingClientRect(),s=getComputedStyle(e);
  return {x:Math.round(r.x),y:Math.round(r.y),w:e.classList.contains('app-brand-title')?null:Math.round(r.width),h:Math.round(r.height),color:s.color,background:s.backgroundColor,radius:s.borderRadius,font:s.fontSize};
 });
});}
async function switches(p){return p.locator('#pointsApp').evaluate(app=>{
 const e=app.querySelector('#metricSwitch');
 const r=e.getBoundingClientRect();
 return {x:r.x,y:r.y,width:r.width,height:r.height,buttons:[...new Set([...e.querySelectorAll('button')].map(b=>{const r=b.getBoundingClientRect();return JSON.stringify({y:r.y,height:r.height});}))]};
});}
async function common(p,id){
 await p.locator('#'+id+'[data-ui-theme="shared"]').waitFor();await settle(p);
 return p.locator('#'+id).evaluate(layer=>{
  const panel=layer.querySelector('[role="dialog"],[role="alertdialog"]');
  const r=panel.getBoundingClientRect();
  const selectors=layer.id==='settingsLayer'?['.settings-sheet','.sheet-title','.settings-group','.settings-row','.settings-label']:['.points-todo-panel','.points-todo-panel h2','.points-todo-panel>header','.points-todo-panel>footer'];
  return {theme:layer.dataset.uiTheme,box:[r.x,r.y,r.width,r.height].map(Math.round),styles:selectors.map(selector=>{
   const e=layer.querySelector(selector),s=getComputedStyle(e);
   return {background:s.backgroundImage,fill:s.backgroundColor,color:s.color,font:s.fontSize,weight:s.fontWeight,radius:s.borderRadius,line:s.lineHeight,minHeight:s.minHeight};
  })};
 });
}
async function windows(p){
 await p.locator('header [aria-label="设置"]:visible').click();
 const settings=await common(p,'settingsLayer');
 await p.getByRole('button',{name:'关闭设置',exact:true}).click();
 await p.locator('#settingsLayer').waitFor({state:'hidden'});
 await p.locator('[data-todo-action="open"]:visible').click();
 await p.locator('#pointsTodoTotal').filter({hasText:'项待办'}).waitFor();
 const notices=await common(p,'pointsMessagesLayer');
 await p.locator('[data-todo-action="close"]').click();
 await p.locator('#pointsMessagesLayer').waitFor({state:'hidden'});
 return {settings,notices};
}
try{
 for(const role of ['admin','guest']){
  const p=await page(role);
  check(await p.locator('script[data-points-asset="kitchen"],script[data-points-asset="kitchen-api"]').count(),0,'retired scripts absent');
  check(await p.locator('#settingsLayer').count(),1,'one settings instance');
  check(await p.locator('#pointsMessagesLayer').count(),1,'one notification center');
  for(const size of [{width:320,height:640},{width:390,height:844},{width:430,height:932},{width:1200,height:900}]){
   await p.setViewportSize(size);let reference=null,top=null,tabs=null;
   for(const metric of ['score','wheel','fat']){
    await p.locator('[data-metric="'+metric+'"]').click();
    await p.locator('#pointsApp[data-ui-theme="'+metric+'"]').waitFor();await settle(p);
    const current=await windows(p);reference??=current;
    check(current,reference,role+' '+size.width+' '+metric+' shared windows');
    const h=await header(p);top??=h;check(h,top,'metric does not restyle app controls');
    check(await p.locator('.app-nav,#kitchenPage,#kitchenLayer,#familyScoreSettings').count(),0,'no household entry or surface');
    tabs??=await switches(p);check(await switches(p),tabs,'metric switches stay anchored');
   }
   check(await p.locator('#pointsApp').evaluate(e=>e.scrollWidth<=e.clientWidth+1),true,'no page overflow');
   if(process.env.POINTS_QA_DIR&&role==='guest'&&size.width===390){
    await p.screenshot({path:path.join(process.env.POINTS_QA_DIR,'world-shared-frame.png')});
    await p.locator('header [aria-label="设置"]:visible').click();await settle(p);
    await p.screenshot({path:path.join(process.env.POINTS_QA_DIR,'shared-settings.png')});
    await p.getByRole('button',{name:'关闭设置',exact:true}).click();
   }
  }
  await p.emulateMedia({reducedMotion:'reduce'});
  await p.locator('[data-metric="score"]').click();
  check(await p.locator('.home').evaluate(e=>getComputedStyle(e).animationName),'none','reduced motion');
  check(await p.locator('[data-todo-action="open"]:visible').count(),1,'one active notification entry');
  await p.setViewportSize({width:320,height:640});
  await p.locator('[data-metric="fat"]').tap();
  await p.locator('#overviewBtn').tap();
  const trend=p.locator('[data-fat-section="trend"]'), records=p.locator('[data-fat-section="records"]');
  const content=p.locator('.fat-overview-scroll');
  await p.locator('#fatChart:visible').waitFor();
  check(await p.locator('[data-fat-week="3"]').getAttribute('aria-label').then(text=>text.includes('最低体重')),true,'one day is enough for the weekly low');
  await records.tap();
  await p.locator('.fat-record-line').first().waitFor();
  const scroll=await content.evaluate(el=>{el.scrollTop=140;return el.scrollTop;});
  check(scroll>0,true,'records scroll independently');
  await settle(p);
  const position=(await records.boundingBox()).y;
  check(await records.evaluate(el=>{
   const r=el.getBoundingClientRect();return r.height>=44 && document.elementFromPoint(r.x+r.width/2,r.bottom-1)===el;
  }),true,'whole touch target works inside the switch');
  await trend.focus();await trend.press('Enter');
  check(await trend.getAttribute('aria-pressed'),'true','keyboard switches back to trend');
  check((await records.boundingBox()).y,position,'switch stays in place across views');
  await p.locator('[data-fat-week="2"]').tap();
  check(await p.locator('#fatWeekValue').textContent(),'−1.65公斤','weekly lightest uses the lightest daily reading');
  await records.tap();
  check(await content.evaluate(el=>el.scrollTop),scroll,'switching back restores record scroll');
  await p.getByRole('button',{name:'关闭减脂总览'}).tap();
  await p.setViewportSize({width:390,height:844});
  if(role==='admin'){
   await p.locator('header [aria-label="设置"]:visible').click();
   const devices=p.locator('#pointsAccessDevices'),list=p.locator('#pointsAccessDeviceList');
   check(await devices.getAttribute('aria-expanded'),'false','devices initially collapsed');
   await devices.click();await list.locator('time').waitFor();
   check(await devices.getAttribute('aria-expanded'),'true','devices expanded');
   check(await list.locator('.points-module-updates,button').count(),0,'device list has no activity or actions');
   check((await list.locator('time').innerText()).includes('接入'),true,'device entry includes access time');
   await devices.click();check(await list.isVisible(),false,'second click collapses devices');
   await devices.click();await list.locator('time').waitFor();
   await p.getByRole('button',{name:'关闭设置',exact:true}).click();
   await p.locator('header [aria-label="设置"]:visible').click();
   check(await list.isVisible(),false,'settings reopening collapses devices');
   await p.getByRole('button',{name:'关闭设置',exact:true}).click();
  }
  await p.close();
 }
 const legacy=await page('admin');
 await legacy.goto(origin+'/preview/index.html?role=admin&demo=1&open=kitchen&family_task=42');
 await legacy.locator('#pointsApp:not([inert]) #scoreValue').waitFor();
 check(await legacy.locator('#kitchenPage,.app-nav').count(),0,'old household link opens world');
 await legacy.locator('#settingsBtn').click();
 check(await legacy.locator('#settingsLayer.open').isVisible(),true,'settings available from old link');
 await legacy.close();
 check(errors,[],'no client exceptions');
 console.log(checks+' shared headers, settings, notifications, responsive layout and legacy link checks passed.');
}finally{await browser.close();}
