// Node 22+ and Chrome. Loopback only, synthetic records, fresh disposable browser profile.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { accessSync, constants, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { setTimeout as wait } from 'node:timers/promises';
import { once } from 'node:events';

const project=resolve(import.meta.dirname,'../..');
const browser=process.env.LOOKUP_CHROME||'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
accessSync(browser, constants.X_OK);
let origin, doc=null, revision=0, outage=false, auth=true, loseReply=false;
let image, missingArtRequests=0, artVersion=0, indexed=[];
let homes=0, posts=0, probes=0, autoLogin=false, deny=false, gatewayDown=false, bare204=false;
const server=createServer(async(req,res)=>{
  if ('http://'+req.headers.host!==origin) return res.writeHead(403).end();
  const path=new URL(req.url,origin);
  const file=path.pathname.replace(/^\/app\/lookupcards\//,'')||'index.html';
  res.setHeader('Cache-Control','private, no-store');
  res.setHeader('Content-Security-Policy',"default-src 'none'; connect-src 'self'; style-src 'self'; script-src 'self'; worker-src 'self'; frame-src 'self'; manifest-src 'self'; img-src 'self' data:; frame-ancestors 'self'; form-action 'none'; base-uri 'none'");
  res.setHeader('Referrer-Policy','same-origin');
  if (req.method==='POST') posts++;
  // The simulated fnOS homepage owns authentication. It never receives a real
  // cookie, NAS address, or app data. The app can only verify a session via GET.
  if (path.pathname==='/') {
    homes++;
    res.setHeader('Content-Type','text/html');
    return res.end(autoLogin?'<script src="/renew-fixture.js"></script>':'<p>测试登录页</p>');
  }
  if (path.pathname==='/renew-fixture.js') {
    return res.writeHead(200,{'Content-Type':'text/javascript'}).end('fetch("/renew-fixture")');
  }
  if (path.pathname==='/renew-fixture') {
    if (autoLogin) auth=true;
    return res.end('ok');
  }
  if (file==='api/session') {
    probes++;
    assert.equal(req.method,'GET');
    assert.equal(req.headers['x-lookupcards-client'],'web');
  }
  if (gatewayDown) return res.writeHead(503).end();
  if (deny) return res.writeHead(403).end();
  if (!auth) return res.writeHead(200,{'Content-Type':'text/plain'}).end('invalid token');
  if (file==='api/session') {
    if (!bare204) res.setHeader('X-LookUpCards-Session','active');
    return res.writeHead(204).end();
  }
  if (file==='api/artwork') {
    assert.equal(req.headers['x-lookupcards-client'],'web');
    res.setHeader('Content-Type','application/json');
    return res.end(JSON.stringify({ids:indexed,version:String(artVersion)}));
  }
  if (file.startsWith('api/artwork/')) {
    if (image && file==='api/artwork/'+doc.cards[0].id) return res.writeHead(200,{'Content-Type':'image/jpeg'}).end(image);
    missingArtRequests++;
    return res.writeHead(404).end();
  }
  if (file==='api/sync') {
    if (req.headers['x-lookupcards-client']!=='web') return res.writeHead(403).end();
    if (outage) return res.writeHead(503).end();
    if (req.method==='POST') {
      assert.equal(req.headers['content-type'],'application/json');
      assert.equal(req.headers.origin,origin);
      let body='';
      req.setEncoding('utf8');
      for await (const chunk of req) body+=chunk;
      const payload=JSON.parse(body);
      if (payload.revision!==revision) return res.writeHead(409).end();
      doc=payload.document;
      revision++;
      if (loseReply) { loseReply=false; return res.writeHead(503).end() }
    } else if (revision && path.searchParams.get('revision')===String(revision)) return res.writeHead(204).end();
    res.setHeader('Content-Type','application/json');
    return res.end(JSON.stringify({revision,updatedAt:Date.now(),document:doc}));
  }
  if (!/^((BankMarks|NetworkMarks)\/)?[a-zA-Z0-9_-]+\.(css|html|js|png|svg|webmanifest)$/.test(file)) return res.writeHead(404).end();
  const dir=file.startsWith('BankMarks/')||file.startsWith('NetworkMarks/')?'../Resources':file==='icon.png'?'package/app/www':'www';
  const types={svg:'image/svg+xml',js:'text/javascript',css:'text/css',html:'text/html',webmanifest:'application/manifest+json',png:'image/png'};
  res.setHeader('Content-Type',types[file.split('.').at(-1)]);
  try { res.end(readFileSync(join(project,dir,file))) } catch { res.writeHead(404).end() }
});
await new Promise(ok=>server.listen(0,'127.0.0.1',ok));
origin='http://127.0.0.1:'+server.address().port;
const profile = mkdtempSync(join(tmpdir(), 'lookupcards-mobile-'));
const chrome = spawn(browser, [
  '--headless=new', '--disable-background-networking', '--no-first-run', '--disable-gpu',
  '--disable-extensions', '--disable-sync', '--remote-debugging-pipe', '--user-data-dir=' + profile, 'about:blank'
], {stdio:['ignore','ignore','ignore','pipe','pipe']});

// A private pipe avoids a debugging listener and never attaches to the user's browser.
let incoming = '', serial = 0, sessionId;
const callbacks = new Map(), errors = [];
chrome.stdio[4].setEncoding('utf8').on('data', chunk => {
  incoming += chunk;
  while (incoming.includes('\0')) {
    const split = incoming.indexOf('\0');
    const response = JSON.parse(incoming.slice(0,split));
    incoming = incoming.slice(split+1);
    if (response.id) callbacks.get(response.id)?.(response);
    if (response.method === 'Runtime.exceptionThrown') errors.push(response.params.exceptionDetails.text);
  }
});
chrome.once('exit', () => {
  for (const callback of callbacks.values()) callback({error:{message:'Browser exited early'}});
});

function cdp(method, params={}) {
  return new Promise((resolve,reject) => {
    const id = ++serial;
    callbacks.set(id, reply => {
      callbacks.delete(id);
      if (reply.error) reject(Error(reply.error.message));
      else resolve(reply.result);
    });
    chrome.stdio[3].write(JSON.stringify({id,sessionId,method,params})+'\0');
  });
}
async function js(expression) {
  const response = await cdp('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});
  if (response.exceptionDetails) throw Error(response.exceptionDetails.exception.description);
  return response.result.value;
}
async function until(predicate, attempts=120) {
  for (let i = 0; i < attempts; i++) {
    try {
      if (await js(predicate)) return;
    } catch (error) {
      if (!/Execution context was destroyed|Cannot find context with specified id|Inspected target navigated/.test(error.message)) throw error;
    }
    await wait(50);
  }
  throw new Error('Timed out waiting for ' + predicate);
}
async function viewport(width, dark=false, height=840, deviceScaleFactor=1) {
  await cdp('Emulation.setDeviceMetricsOverride', {width,height,deviceScaleFactor,mobile:true});
  await cdp('Emulation.setEmulatedMedia', {features:[{name:'prefers-color-scheme',value:dark?'dark':'light'}]});
  await wait(100);
}
async function click(selector) {
  const query = 'document.querySelector(' + JSON.stringify(selector) + ')';
  await until(query+' && !'+query+'.disabled');
  await js(query+'.click()');
}
async function enter(key, value) {
  await js(`(()=>{const node=document.querySelector('[name="${key}"]');node.value=${JSON.stringify(value)};node.dispatchEvent(new Event('change',{bubbles:true}))})()`);
}
async function save() {
  await click('#save');
  await until('!document.querySelector("#editor").closest("dialog").open');
}
async function layout(label) {
  const [width, page, sheet, sheetWidth]=await js('[innerWidth,document.documentElement.scrollWidth,document.querySelector("dialog").scrollWidth,document.querySelector("dialog").clientWidth]');
  assert.equal(width,page,label+' page overflow');
  assert.equal(sheet,sheetWidth,label+' sheet overflow');
}
async function screenshot(name) {
  if (!process.env.LOOKUP_SHOTS) return;
  await wait(300);
  const {data}=await cdp('Page.captureScreenshot',{format:'png'});
  writeFileSync(join(process.env.LOOKUP_SHOTS,name+'.png'),Buffer.from(data,'base64'));
}


// Check the visible viewport, not the document height. A bar that only looks
// correct at the very top of a short page must also remain reachable mid-list.
async function checkDock(label, {position, long=false, keyboard=false, safeBottom=0, safeRight=0}={}) {
  const state=await js(`(async()=>{
    const scroll=document.querySelector('#scroll');
    if (${JSON.stringify(position ?? '')}==='bottom') scroll.scrollTop=scroll.scrollHeight;
    if (${JSON.stringify(position ?? '')}==='middle') scroll.scrollTop=(scroll.scrollHeight-scroll.clientHeight)/2;
    await new Promise(ok=>requestAnimationFrame(()=>requestAnimationFrame(ok)));
    const nav=document.querySelector('nav');
    const buttons=[...nav.querySelectorAll('[data-tab]')];
    const last=[...document.querySelectorAll('#rows [data-open]')].at(-1);
    const bar=nav.getBoundingClientRect();
    const view=visualViewport;
    const hittable=node=>{
      const rect=node.getBoundingClientRect();
      return node.contains(document.elementFromPoint(rect.left+rect.width/2,rect.top+rect.height/2));
    };
    return {
      height:view.height, top:bar.top-view.offsetTop, bottom:bar.bottom-view.offsetTop,
      rightGap:view.width-bar.right, contentGap:view.width-document.querySelector('#rows').getBoundingClientRect().right,
      hittable:buttons.filter(hittable).length,
      horizontalOverflow:Math.max(scroll.scrollWidth-scroll.clientWidth,nav.scrollWidth-nav.clientWidth),
      lastBottom:last?.getBoundingClientRect().bottom-view.offsetTop,
      lastReachable:last && hittable(last),
      scrollTop:scroll.scrollTop, documentTop:window.scrollY,
    };
  })()`);
  const reason=label+' '+JSON.stringify(state);
  await layout(label);
  assert.equal(state.horizontalOverflow,0,reason);
  if (keyboard) return; // The virtual keyboard may legitimately hide navigation.
  assert.equal(state.documentTop,0,reason);
  assert.equal(state.hittable,4,reason);
  assert(state.top>=0 && state.bottom<=state.height+1 && state.height-state.bottom<=safeBottom+28,reason);
  assert(state.height-state.bottom>=safeBottom-1,reason);
  assert(state.rightGap>=safeRight-1 && state.contentGap>=safeRight-1,reason);
  if (position==='bottom') {
    assert(state.lastReachable && state.lastBottom<=state.top+1,reason);
  }
  if (long) assert(state.scrollTop>0,reason);
}
async function navigationChecks() {
  // The zero/short states should occupy the available height, not just the content.
  await viewport(390,false,844);
  await checkDock('one benefit',{position:'bottom'});
  const baseCard=doc.cards[0], baseEntry=doc.spending.entries[0], baseBenefit=doc.benefits[0];
  for (let i=1;i<=40;i++) {
    const id=crypto.randomUUID();
    doc.cards.push({...baseCard,id,bank:i%2?'招商银行':'交通银行',name:'示例旅行白金卡 '+i,
                    lastFour:String(1000+i)});
    doc.spending.entries.push({...baseEntry,cardID:id,id:crypto.randomUUID(),
      paymentStatus:i%2?'paid':'planned',amount:13517*i,recipient:'示例商户 '+i,
      memo:i%3?'':'出行与餐饮 · 会员活动消费'});
    doc.benefits.push({...baseBenefit,cardID:id,id:crypto.randomUUID(),title:'旅行服务 · 示例权益 '+i,linked:false});
  }
  revision++;
  await click('#sync');
  await until('document.querySelectorAll("#rows [data-open]").length===41');
  await until('document.querySelector("#toast").hidden');
  for (const tab of ['cards','ledger','benefits']) {
    await click('[data-tab='+tab+']');
    await checkDock(tab+' top');
    assert.equal(await js('document.querySelector("#scroll").scrollTop'),0,tab+' opens at top');
    await checkDock(tab+' halfway',{position:'middle',long:true});
    await checkDock(tab+' last row',{position:'bottom',long:true});
  }
  await screenshot('benefits-bottom');
  await viewport(951,true,669,3);
  await click('[data-tab=cards]');
  assert.equal(await js('document.querySelectorAll(".card").length'),42);
  await checkDock('42 cards landscape',{position:'bottom',long:true});
  await js(`document.body.style.setProperty('--right','84px');
    document.body.style.setProperty('--bottom','34px')`);
  for (const position of ['middle','bottom']) {
    await checkDock('42 cards asymmetric insets '+position,{position,long:true,safeBottom:34,safeRight:84});
  }
  await screenshot('cards-bottom-951');
  await js(`document.body.style.removeProperty('--right');
    document.body.style.removeProperty('--bottom')`);
  await click('[data-tab=ledger]');
  for (const [width,height,dark] of [[320,568,false],[390,724,true],[844,390,true],[390,844,true]]) {
    await viewport(width,dark,height);
    await checkDock('resize '+width+'x'+height,{position:'bottom',long:true});
    if (width===320 || width===844) await screenshot('ledger-bottom-'+width);
  }
  await click('#rows .row:last-child');
  await js('document.querySelector("[name=memo]").focus()');
  await viewport(390,true,437);
  await checkDock('sheet keyboard',{keyboard:true});
  await js('document.activeElement.blur()');
  await viewport(390,true,844);
  await click('#cancel');
  await checkDock('close sheet',{position:'bottom',long:true});
  await screenshot('ledger-return');
  await click('[data-tab=cards]');
  await js('document.querySelector("#query").focus()');
  await viewport(320,false,292);
  await checkDock('search keyboard',{keyboard:true});
  // Safari may reduce just visualViewport.height, leaving layout height unchanged.
  await js(`Object.defineProperty(visualViewport,'height',{configurable:true,value:innerHeight-140});
    visualViewport.dispatchEvent(new Event('resize'))`);
  await until('document.body.hasAttribute("data-keyboard")');
  await js('delete visualViewport.height; document.activeElement.blur()');
  await viewport(320,false,568);
  await checkDock('search blur');
  await click('[data-tab=ledger]');
  await checkDock('return to ledger');
  await checkDock('narrow last row',{position:'bottom',long:true});
  // A page restored from browser history can retain its pre-suspension keyboard flag.
  doc.spending.entries.at(-1).recipient='恢复后读取的新收款对象';
  revision++;
  await js(`document.body.setAttribute('data-keyboard','');
    dispatchEvent(new PageTransitionEvent('pageshow',{persisted:true}))`);
  await until('document.querySelector("#rows").textContent.includes("恢复后读取的新收款对象")');
  await checkDock('page resume',{position:'bottom',long:true});
}

async function checkArtwork() {
  await until('document.querySelector(".card .network.visa")?.naturalWidth>0');
  assert.match(await js('document.querySelector(".card:last-child").innerText'),/VISA · 储蓄卡/);
  assert.equal(await js('document.querySelectorAll(".face").length'),0);
  // Synthetic JPEG only. Exercise late arrivals independently of archive revision.
  image=Buffer.from(await js(`(()=>{
    const canvas=document.createElement('canvas');
    canvas.width=640; canvas.height=404;
    const ctx=canvas.getContext('2d');
    const fill=ctx.createLinearGradient(0,0,640,404);
    fill.addColorStop(0,'#1d306c'); fill.addColorStop(1,'#396b9e');
    ctx.fillStyle=fill; ctx.fillRect(0,0,640,404);
    ctx.strokeStyle='#8dc8df66'; ctx.lineWidth=2;
    for(let i=0;i<10;i++){ctx.beginPath();ctx.arc(645,407,140+i*19,0,Math.PI*2);ctx.stroke()}
    ctx.fillStyle='#fff'; ctx.font='bold 42px system-ui'; ctx.fillText('TEST CARD',44,85);
    ctx.font='bold 30px system-ui';ctx.fillText('DEMO',483,355);
    return canvas.toDataURL('image/jpeg').split(',')[1];
  })()`),'base64');
  indexed=doc.cards.map(c=>c.id.toUpperCase());
  artVersion++;
  await click('[data-tab=ledger]');
  await click('[data-tab=cards]');
  await until('document.querySelector(".card .face.ready")?.naturalWidth===640');
  await until('!document.querySelector(".card:last-child .face")');
  assert(missingArtRequests>0,'stale artwork index must fall back to network logo on 404');
  assert.equal(await js('getComputedStyle(document.querySelector(".visa")).visibility'),'visible');
  assert.equal(await js('document.querySelector(".card .face").clientWidth'),86);
  assert.equal(await js('document.querySelector(".card .face").clientHeight'),54);
  await screenshot('cards-artwork');
  await click('.card');
  await until('document.querySelector(".preview .face.ready")?.clientWidth>220');
  await screenshot('preview-artwork');
  await click('#cancel');
  await until('document.querySelector("#sync").innerText.includes("已连接")');
  indexed=[];
  artVersion++;
  await click('#sync');
  await until('!document.querySelector(".card .face")');
  await until('document.querySelector(".card .unionpay").naturalWidth>0');
  assert.equal(await js('getComputedStyle(document.querySelector(".unionpay")).visibility'),'visible');
}

async function recoveryChecks() {
  const restored=()=>until('document.querySelector("#page")?.hidden===false && !document.querySelector("#nas-login") && document.querySelector("#sync")?.innerText.includes("已连接")');
  const title=text=>until(`document.querySelector("#recovery-title")?.innerText.includes(${JSON.stringify(text)})`,240);
  const newLaunch=async suffix=>{
    // No previous app page can assist this navigation; the installed worker
    // must supply a safe login UI even when every app asset is inaccessible.
    const target=await cdp('Target.createTarget',{url:'about:blank'});
    sessionId=(await cdp('Target.attachToTarget',{...target,flatten:true})).sessionId;
    await cdp('Page.enable');
    await cdp('Runtime.enable');
    await viewport(390);
    await cdp('Page.navigate',{url:origin+'/app/lookupcards/'+suffix});
    await until('!!document.querySelector("#recovery-title") && !document.querySelector("#page")');
    assert.doesNotMatch(await js('document.body.innerText'),/invalid token|示例商户|示例旅行白金卡/i);
    assert.equal(await js('!!navigator.serviceWorker?.controller'),true);
  };
  await viewport(390);
  await until('!!navigator.serviceWorker?.controller && document.querySelector("#worker-state")?.textContent.includes("已启用")');
  assert.equal(await js('navigator.serviceWorker.getRegistration().then(r=>r.scope)'),origin+'/app/lookupcards/');
  await restored();

  // A failed submission must not be replayed silently after signing in.
  await click('[data-tab=ledger]');
  await click('#add');
  await enter('amount','28.99');
  await enter('recipient','仅在内存中保留的草稿');
  const beforePosts=posts, beforeRevision=revision;
  auth=false;
  await click('#save');
  await until('!!document.querySelector(".recovery")');
  assert.equal(await js('document.querySelector("#page").hidden && document.querySelector("nav").hidden && !document.querySelector("#editor").closest("dialog").open'),true);
  assert.equal(await js('document.querySelector(".write-warning").hidden'),false);
  assert.doesNotMatch(await js('document.body.innerText'),/invalid token|仅在内存中保留的草稿|示例商户/);
  await click('#sign-in');
  await until('document.querySelector("#nas-login")?.open && !!document.querySelector("#nas-login iframe")');
  assert.equal(await js('document.querySelector("#nas-login iframe").src'),origin+'/');
  await click('#exit-login');
  await title('请先登录飞牛');
  assert.equal(await js('!!document.querySelector("#nas-login iframe")'),false);
  assert.equal(await js('document.querySelector("#page").hidden'),true);
  await screenshot('recover-draft');
  await click('#sign-in');
  await until('document.querySelector("#nas-login")?.open');
  const beforeProbe=probes;
  auth=true;
  await click('#check-login');
  await until('document.querySelector("#editor")?.closest("dialog").open && !document.querySelector("#nas-login")');
  assert(probes>beforeProbe,'login must be checked against api/session');
  assert.equal(await js('document.querySelector("[name=recipient]").value'),'仅在内存中保留的草稿');
  assert.equal(await js('document.querySelector("[name=amount]").value'),'28.99');
  assert.match(await js('document.querySelector("#error").innerText'),/核对/);
  assert.equal(posts,beforePosts+1);
  assert.equal(revision,beforeRevision);
  await screenshot('restored-draft');
  await save();
  assert.equal(posts,beforePosts+2);
  assert.equal(revision,beforeRevision+1);
  assert.equal(doc.spending.entries.filter(r=>r.recipient==='仅在内存中保留的草稿').length,1);
  console.log('PASS · login cancelled and retried, draft restored, no POST replay');

  const savedPosts=posts;
  const beforeCold=homes;
  auth=false;
  autoLogin=true;
  await newLaunch('?launch');
  await restored();
  assert.equal(homes,beforeCold+1);
  assert.equal(await js('location.pathname+location.search'),'/app/lookupcards/');
  assert.match(await js('document.querySelector("#rows").innerText'),/仅在内存中保留的草稿/);

  // A return to the foreground should re-read the archive after renewal.
  auth=false;
  await js('document.dispatchEvent(new Event("visibilitychange"))');
  await title('正在恢复连接');
  await restored();
  assert.equal(homes,beforeCold+2);

  // A bare 204 without the app-specific response header is not proof of
  // authorization. Do not restore the profile until the real marker arrives.
  autoLogin=false;
  auth=false;
  await click('#sync');
  await until('!!document.querySelector("#nas-login iframe")');
  await click('#sign-in');
  await click('#exit-login');
  await title('请先登录飞牛');
  assert.equal(await js('document.querySelector("#page").hidden'),true);
  auth=true; bare204=true;
  await click('#recheck');
  await title('暂时连不上 NAS');
  assert.equal(await js('document.querySelector("#page").hidden'),true);
  bare204=false;
  await click('#recheck');
  await restored();
  console.log('PASS · cold HTTP 200 invalid token, silent renewal, foreground expiry and session marker');

  deny=true;
  const beforeDenied=homes;
  await newLaunch('index.html');
  await title('没有访问权限');
  assert.equal(homes,beforeDenied,'403 may not attempt silent login');
  assert.equal(await js('!!document.querySelector("iframe")'),false);
  await screenshot('recover-denied');
  deny=false;
  await click('#recheck');
  await restored();

  auth=false;
  await newLaunch('');
  await title('请先登录飞牛');
  assert.equal(homes,beforeDenied+1);
  assert.equal(await js('!!document.querySelector("iframe")'),false);
  for (const width of [320,390,820]) {
    await viewport(width,width===820);
    assert.equal(await js('document.documentElement.scrollWidth'),width);
  }
  await screenshot('recover-login');
  auth=true;
  await js('window.dispatchEvent(new PageTransitionEvent("pageshow",{persisted:true}))');
  await restored();
  gatewayDown=true;
  await newLaunch('');
  await title('暂时连不上 NAS');
  assert.equal(homes,beforeDenied+1);
  gatewayDown=false;
  await click('#recheck');
  await restored();
  assert.equal(posts,savedPosts);
  assert.deepEqual(await js('caches.keys()'),[]);
  assert.equal(await js('localStorage.length'),0);
  assert.equal(await js('Object.values(sessionStorage).every(s=>/^\\d+$/.test(s))'),true);
  console.log('PASS · worker denied/offline paths, retry, cold login timeout, resume and no cached records');
}


async function mileageChecks() {
  await viewport(390,false,844);
  assert.equal(await js('document.querySelectorAll("nav [data-tab]").length'),4);
  doc.mileageComparison = {
    annualSpend:120000, maximumSpend:600000,
    plans:[{
      id:crypto.randomUUID().toUpperCase(), title:'示例里程回本方案', bank:'示例银行',
      valuePerTenThousand:600, paymentFeePercent:0.38,
      annualFee:{method:'刚性年费',cash:480,spend:0,points:0,copay:0,purchaseTarget:0,expectedPurchases:0},
      redemption:{tiered:false,pointsPerMile:10,firstLimit:0,thresholdUnit:'里程',laterPointsPerMile:10,annualMileLimit:10000,step:1}
    }]
  };
  revision++;
  await click('[data-tab=mileage]');
  await js('window.dispatchEvent(new Event("online"))');
  await until('document.querySelector("#heading").textContent==="里程测算" && document.querySelector("#rows").innerText.includes("示例里程回本方案")');
  assert.equal(await js('document.querySelector("#add").hidden'),true,'mileage hides add');
  assert.match(await js('document.querySelector("#rows").innerText'),/¥120,000/);

  await click('[data-filter=compare]');
  await until('!!document.querySelector("#calc-threshold")');
  assert.equal(await js('document.querySelector("#searchbox").hidden'),true,'search hidden in compare');
  assert.equal(await js('document.querySelector("#calc-threshold").textContent'),'¥456');
  assert.match(await js('document.querySelector("#calc-verdict").textContent'),/换里程票更划算/);

  const postsBeforeCalc = posts;
  await js(`(()=>{const el=document.querySelector('input[type=number][data-calc="ticket"]');el.value='300';el.dispatchEvent(new Event('input',{bubbles:true}))})()`);
  assert.equal(await js('document.querySelector("#calc-threshold").textContent'),'¥456');
  assert.match(await js('document.querySelector("#calc-verdict").textContent'),/现金买票更划算（省 ¥156）/);

  await click('[data-calc-preset="fee"][data-value="0"]');
  assert.equal(await js('document.querySelector("#calc-threshold").textContent'),'¥0');
  await click('[data-calc-preset="fee"][data-value="0.4"]');
  assert.equal(await js('document.querySelector("#calc-threshold").textContent'),'¥480');

  await click('[data-calc-check="hasFee"]');
  await until('!document.querySelector(".calc-fee-box").hidden');
  assert.equal(await js('document.querySelector("#calc-threshold").textContent'),'¥600');

  await js(`(()=>{const el=document.querySelector('input[type=number][data-calc="value"]');el.value='900';el.dispatchEvent(new Event('input',{bubbles:true}))})()`);
  assert.equal(await js('document.querySelector("#calc-threshold").textContent'),'¥600','valuation must not alter critical price');

  await click('[data-calc-check="hasFee"]');
  assert.equal(await js('document.querySelector("#calc-threshold").textContent'),'¥480');

  await wait(150);
  assert.equal(posts,postsBeforeCalc,'calculator must not POST to NAS');
  assert.equal(await js('localStorage.length'),0,'calculator must not use localStorage');

  for (const [w,d,h] of [[320,false,568],[390,true,724],[844,true,390],[390,false,844]]) {
    await viewport(w,d,h);
    await layout('mileage calc '+w+'x'+h);
    await checkDock('mileage calc '+w+'x'+h);
  }

  for (let i=1;i<=12;i++) {
    doc.mileageComparison.plans.push({...doc.mileageComparison.plans[0],id:crypto.randomUUID().toUpperCase(),title:'示例回本方案 '+i});
  }
  revision++;
  await click('[data-filter=repay]');
  await js('window.dispatchEvent(new Event("online"))');
  await until('document.querySelector("#rows").innerText.includes("示例回本方案 12")');
  await checkDock('mileage repay top');
  await viewport(390,false,844);
  await click('[data-tab=cards]');
}

const timer = setTimeout(() => chrome.kill(), 100000);
try {
  const target = await cdp('Target.createTarget',{url:'about:blank'});
  sessionId = (await cdp('Target.attachToTarget',{...target,flatten:true})).sessionId;
  await cdp('Page.enable');
  await cdp('Runtime.enable');
  await viewport(390);
  await cdp('Page.navigate',{url:origin+'/app/lookupcards/'});
  await until('document.querySelector("#page")?.hidden===false');
  assert.match(await js('document.body.innerText'),/还没有卡片/);
  await click('#add');
  await enter('name','测试信用卡');
  await enter('bank','建设银行');
  await enter('lastFour','0031');
  await enter('network','银联');
  await enter('annualFee','1234-5678-1234-5678');
  await click('#save');
  assert.equal(revision,0);
  await enter('annualFee','测试年费');
  await save();
  assert.equal(doc.schema,1);
  assert.equal(doc.cards[0].lastFour,'0031');
  assert.equal(doc.cards[0].tailOnly,true);
  doc.cards[0].tailOnly=false;
  doc.cards.push({...doc.cards[0],bank:'农业银行',name:'示例储蓄卡',network:'Visa',type:'debit',lastFour:'4002',id:crypto.randomUUID()});
  doc.bankProfiles=[{id:crypto.randomUUID(),name:'测试银行',notes:'不应丢失'}];
  revision++;
  await click('#sync');
  await until('document.querySelectorAll(".card").length===2');
  await until('document.querySelector(".mark img").naturalWidth>0');
  await screenshot('cards');
  await checkArtwork();
  await click('.card');
  assert.equal(await js('document.querySelector("[name=lastFour]").disabled'),true);
  await enter('creditLimit','20,000 元');
  await save();
  assert.equal(doc.cards[0].creditLimit,'20,000 元');
  await click('[data-tab=ledger]');
  await click('#add');
  await enter('amount','12.01+2.19');
  await enter('recipient','☀️');
  await enter('channel','微信');
  await enter('memo','<img src=x onerror=alert(1)>');
  await enter('paymentStatus','planned');
  await save();
  assert.equal(doc.spending.entries[0].amount,1420);
  assert.equal(doc.spending.entries[0].paymentStatus,'planned');
  assert.equal(await js('!!document.querySelector("img[src=x]")'),false);
  await click('.row');
  await enter('paymentStatus','paid');
  await enter('memo','示例消费');
  await enter('orderAmount','15.90');
  await screenshot('edit');
  outage=true;
  await click('#save');
  await until('!document.querySelector("#error").hidden');
  assert.equal(await js('document.querySelector("[name=memo]").value'),'示例消费');
  outage=false;
  await save();
  assert.equal(doc.spending.entries[0].paymentStatus,'paid');
  assert.equal(doc.spending.entries[0].orderAmount,1590);
  await click('#add');
  await enter('amount','182.63');
  await enter('paymentStatus','planned');
  await enter('recipient','咖啡店');
  await enter('channel','支付宝');
  loseReply=true;
  await click('#save');
  await until('!document.querySelector("#error").hidden');
  await save();
  assert.equal(doc.spending.entries.length,2);
  assert.match(await js('document.querySelector("#totals").innerText'),/14.20/);
  await viewport(390,true);
  await screenshot('ledger');
  for (const width of [320,390,768,1024]) {
    for (const dark of [false,true]) {
      await viewport(width,dark);
      await layout('ledger');
      await click('.row');
      await layout('editor');
      await click('#cancel');
    }
  }
  await click('[data-tab=benefits]');
  await click('#add');
  await enter('title','示例权益 · 每月消费');
  await enter('cardID',doc.cards[0].id);
  await enter('details','公开规则 https://example.com/benefits?id=1234567890123456');
  await enter('progress','30');
  await enter('target','50');
  await enter('category','消费达标');
  await save();
  assert.equal(doc.benefits[0].bank,'建设银行');
  assert.equal(doc.benefits[0].progress,30);
  await click('.row');
  await click('[name=isCompleted]');
  doc.cards[0].name='另一台设备修改的名称';
  revision++;
  await click('#save');
  await until('document.querySelector("#error").innerText.includes("其他记录")');
  await save();
  assert.equal(doc.benefits[0].isCompleted,true);
  assert.equal(doc.cards[0].name,'另一台设备修改的名称');
  doc.benefits[0].linked=true;
  doc.benefits[0].details='既有活动编号 1234567890123456';
  revision++;
  await click('#sync');
  await until('!!document.querySelector(".sub svg")');
  await viewport(390);
  await screenshot('benefits');
  await click('.row');
  assert.equal(await js('document.querySelector("[name=isCompleted]").disabled'),true);
  assert.equal(await js('document.querySelector("[name=day]").disabled'),true);
  await enter('title','仅编辑标题');
  await save();
  assert.equal(doc.benefits[0].details,'既有活动编号 1234567890123456');
  await click('.row');
  await enter('details','本机待保存内容');
  doc.benefits[0].details='新内容';
  revision++;
  await click('#save');
  await until('document.querySelector("#error").innerText.includes("避免覆盖")');
  assert.equal(await js('document.querySelector("[name=details]").value'),'本机待保存内容');
  assert.equal(doc.benefits[0].details,'新内容');
  await click('#cancel');
  await click('.row');
  await enter('details','核对后编辑');
  await save();
  assert.equal(doc.benefits[0].details,'核对后编辑');
  assert.equal(doc.bankProfiles[0].notes,'不应丢失');
  await navigationChecks();
  await mileageChecks();
  await recoveryChecks();
  assert.deepEqual(errors,[]);
  console.log('PASS · cards, artwork and fallbacks, ledger, benefits, protected suffix and Apple links, revision conflicts, retry, auth, narrow layouts, light/dark, long lists, mileage calculator and repay sync, bottom tabs, keyboard resize, rotation, asymmetric insets and page resume.');
} catch(error) {
  console.error(errors,await js('document.body.innerText.slice(-500)'));
  throw error;
} finally {
  clearTimeout(timer);
  server.close();
  if (chrome.exitCode===null && chrome.signalCode===null) {
    const ended=once(chrome,'exit');
    chrome.kill();
    await ended;
  }
  rmSync(profile,{recursive:true,force:true,maxRetries:5,retryDelay:120});
}
