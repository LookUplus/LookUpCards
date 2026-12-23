'use strict';

const recoveryStyles = `
.recovery{margin:clamp(22px,10vh,100px) auto;max-width:440px;text-align:center;display:grid;gap:18px;padding:32px 20px;justify-items:center;background:var(--surface);border-radius:26px;box-shadow:0 8px 40px #2d31420a}
.recovery [hidden]{display:none!important}
.recovery .app-icon{height:62px;width:62px;stroke:none;fill:none}
.recovery .btn{min-height:46px;border-radius:24px;padding:10px 20px;font-size:.95rem;display:inline-block}
.recovery .btn.quiet{background:var(--wash);color:var(--warm)}
.recovery .btn.primary{background:#ef8354;color:#2a1d1b}
.recovery h1{font-weight:700;font-size:1.35rem;line-height:1.4;margin:0 0 7px}
.recovery p{margin:0;line-height:1.58;color:var(--muted);font-size:.94rem}
.recovery .write-warning{color:var(--warm)}
.recovery details{width:100%;padding-top:12px;border-top:1px solid var(--line);font-size:.87rem}
.recovery summary{cursor:pointer;color:var(--muted);line-height:2}
.recovery details p{margin:10px 0;font-size:.86rem;overflow-wrap:anywhere}
.recovery details a,.recovery details button,#nas-login button{color:var(--warm);font-size:.9rem;background:transparent;padding:8px;text-decoration:none}
.recovery .address{user-select:all;-webkit-user-select:all}
.recovery .session-actions{display:flex;justify-content:center;gap:10px;flex-wrap:wrap}
#nas-login{position:fixed;inset:0;width:100%;max-width:100%;height:100%;height:100dvh;max-height:100%;padding:env(safe-area-inset-top) 0 env(safe-area-inset-bottom);border:none;margin:0;background:var(--surface);color:var(--ink);border-radius:0;box-shadow:none}
#nas-login[open]{display:flex;flex-direction:column}
#nas-login:not([open]){display:none}
#nas-login header{display:flex;margin:0;align-items:center;justify-content:space-between;gap:8px;padding:6px 8px;line-height:1.4}
#nas-login button{min-height:42px;flex:none}
#nas-login strong{font-size:.84rem;overflow-wrap:anywhere}
#nas-login p{font-size:.84rem;padding:0 12px 10px}
#nas-login button{font-weight:600}
#nas-login strong{min-width:0}
#nas-login .login-page{flex:1;min-height:0}
#nas-login iframe{width:100%;height:100%;display:block;background:white;border:0}
`;
// This function is also embedded in the worker's cold-start HTML. Keep it
// self-contained: only public UI and fixed, same-origin routes belong here.
function recoverSession(root, reason, onReady, writing = false) {
  const base = '/app/lookupcards/';
  // Back off after a successful access check followed by another immediate
  // login failure. The only stored value is a timestamp scoped to this tab.
  let recent = false;
  try { recent = Date.now() - Number(sessionStorage.getItem('lookupcards.lastReconnect')) < 15000; } catch {}
  const standalone = matchMedia('(display-mode: standalone)').matches || navigator.standalone;
  root.innerHTML = `<section class="recovery" aria-labelledby="recovery-title">
    <svg class="app-icon" width="62" height="62" viewBox="0 0 64 64" aria-hidden="true">
      <rect width="64" height="64" rx="16" fill="#333749"/>
      <rect x="10" y="16" width="41" height="25" rx="5" fill="#8c98b1" transform="rotate(-11 31 29)"/>
      <rect x="14" y="24" width="41" height="25" rx="5" fill="#f7986c"/>
      <rect x="18" y="30" width="6" height="5" rx="1" fill="#513536"/>
      <path stroke="#513536" stroke-linecap="round" stroke-width="1.8" d="M19 42h10m4 0h5"/>
      <circle cx="48" cy="32" r="1.4" fill="#fff5e5"/>
    </svg>
    <div role="status" aria-live="polite"><h1 id="recovery-title"></h1><p class="detail"></p></div>
    <p class="write-warning" hidden>输入已保留在当前窗口。恢复后请核对，系统不会自动重新提交。</p>
    <div class="session-actions">
      <button type="button" class="btn primary" id="sign-in">登录飞牛</button>
      <button type="button" class="btn quiet" id="recheck">重新检查</button>
    </div>
    <details><summary>仍然打不开？</summary>
      <p class="guide"></p>
      <a href="/" target="_blank" rel="noopener noreferrer">打开飞牛首页</a>
      <button type="button" id="copy-link">复制卡片链接</button>
      <p class="address" hidden></p>
    </details>
    <dialog id="nas-login" aria-label="飞牛登录">
      <header><button type="button" id="exit-login">返回</button><strong></strong>
        <button type="button" id="check-login">检查登录</button></header>
      <p role="status">请在飞牛页面完成登录，验证通过后会自动返回 LookUp Cards。</p>
      <div class="login-page"></div>
    </dialog>
  </section>`;
  const get = s => root.querySelector(s);
  const title = get('h1'), detail = get('.detail'), sign = get('#sign-in');
  const modal = get('#nas-login'), frameArea = get('.login-page');
  const host = get('header strong'), note = get('dialog p');
  host.textContent = location.host;
  get('.write-warning').hidden = !writing;
  get('.guide').textContent = standalone
    ? '主屏幕与浏览器分别保存登录状态。若上方登录页无法使用，可复制卡片链接，在已登录飞牛的浏览器打开。'
    : '请用同一浏览器登录飞牛首页，确认使用获准的账号，再回来点「重新检查」。';
  get('#copy-link').onclick = async event => {
    const address = location.origin + base;
    try {
      await navigator.clipboard.writeText(address);
      event.target.textContent = '已复制';
    } catch {
      get('.address').textContent = address;
      get('.address').hidden = false;
    }
  };

  let frame, timer, probe, finished = false, automatic = false, deadline = 0;
  function stop() {
    clearTimeout(timer);
    probe?.abort();
    probe = null;
  }
  function removeFrame() {
    frame?.remove();
    frame = null;
  }
  function render(state) {
    const offline = state === 'offline', denied = state === 'denied';
    title.textContent = offline ? '暂时连不上 NAS' : denied ? '当前账号没有访问权限' :
      state === 'checking' ? '正在恢复连接…' : '请先登录飞牛';
    detail.textContent = offline ? '请检查网络和 NAS 状态，然后重试。' :
      denied ? '请切换到安装卡片服务时指定的飞牛账号。' :
      state === 'checking' ? '正在确认这台设备的飞牛登录状态。' :
      '在当前窗口完成登录后，会自动返回 LookUp Cards。';
    sign.hidden = offline;
    sign.textContent = denied ? '切换账号' : state === 'checking' ? '手动登录' : '登录飞牛';
    get('#recheck').hidden = state === 'checking';
    get('#recheck').textContent = offline ? '重试' : '重新检查';
  }
  function loadHome() {
    if (frame || window !== window.top) return;
    // Only the official desktop runs inside the frame. Don't read its DOM,
    // cookies, storage or messages. Confirm access with our own endpoint.
    frame = document.createElement('iframe');
    frame.title = '飞牛 NAS';
    frame.referrerPolicy = 'no-referrer';
    frame.src = '/';
    frameArea.append(frame);
  }
  function schedule(ms) {
    clearTimeout(timer);
    if (!finished && !document.hidden) timer = setTimeout(check, ms);
  }
  async function check() {
    if (finished || probe || document.hidden) return;
    clearTimeout(timer);
    const controller = new AbortController();
    probe = controller;
    const timeout = setTimeout(() => controller.abort(), 5000);
    let state = 'offline';
    try {
      const r = await fetch(base + 'api/session', {
        credentials:'same-origin', mode:'same-origin', redirect:'manual', cache:'no-store',
        headers:{'X-LookUpCards-Client':'web', Accept:'application/json'}, signal:controller.signal
      });
      if (r.status === 403) state = 'denied';
      else if (r.status === 401 || r.type === 'opaqueredirect') state = 'login';
      else if (r.status === 204 && r.headers.get('X-LookUpCards-Session') === 'active') state = 'ok';
      // The gateway can send a plain-text login error with HTTP 200.
      else if (r.status === 200) state = 'login';
    } catch { /* Timeout, offline, malformed response: never assume success. */ }
    finally { clearTimeout(timeout); }
    if (finished || controller !== probe) return;
    probe = null;
    if (state === 'ok') {
      finished = true;
      stop();
      modal.close();
      removeFrame();
      document.removeEventListener('visibilitychange', resume);
      window.removeEventListener('online', resume);
      window.removeEventListener('pageshow', resume);
      try { sessionStorage.setItem('lookupcards.lastReconnect', String(Date.now())); } catch {}
      onReady();
      return;
    }
    if (modal.open) {
      note.textContent = state === 'denied' ? '此账号无权访问卡片，请在飞牛内切换账号。' :
        state === 'offline' ? '暂时无法验证。请检查网络，再点「检查登录」。' :
        '请在飞牛页面完成登录，验证通过后会自动返回 LookUp Cards。';
      if (Date.now() < deadline) schedule(2400);
      else note.textContent = '自动检查已暂停。登录完成后请点「检查登录」。';
      return;
    }
    if (automatic && state === 'login' && Date.now() < deadline) {
      schedule(1400);
      return;
    }
    automatic = false;
    removeFrame();
    render(state);
  }
  function resume() {
    if (!document.hidden && (!recent || modal.open)) check();
  }
  function exitLogin() {
    if (finished) return;
    automatic = false;
    stop();
    removeFrame();
    modal.close();
    check();
  }
  get('#exit-login').onclick = exitLogin;
  modal.oncancel = event => { event.preventDefault(); exitLogin(); };
  get('#check-login').onclick = () => { deadline = Date.now() + 120000; check(); };
  get('#recheck').onclick = check;
  sign.onclick = () => {
    if (window !== window.top) {
      // Don't replace an embedded editor with the fnOS desktop.
      window.open('/', '_blank', 'noopener,noreferrer');
      return;
    }
    automatic = false;
    recent = false;
    stop();
    deadline = Date.now() + 120000;
    modal.showModal();
    loadHome();
    schedule(650);
  };
  document.addEventListener('visibilitychange', resume);
  window.addEventListener('online', resume);
  window.addEventListener('pageshow', resume);
  automatic = !recent && reason === 'login' && window === window.top;
  render(automatic ? 'checking' : reason);
  if (automatic) {
    deadline = Date.now() + 7000;
    loadHome();
    schedule(750);
  }
}
