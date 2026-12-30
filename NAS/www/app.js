// The archive and form drafts live in memory only. No analytics, client database or offline copy.
const $ = selector => document.querySelector(selector);
const editor=$('#editor'), dialog=editor.closest('dialog'), query=$('#query');
const escapeHTML = value => String(value ?? '').replace(/[&<>"']/g, c => (
  {'&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;'}[c]));
const icons = {
  cards:'M5 4h14q3 0 3 3v10q0 3-3 3H5q-3 0-3-3V7q0-3 3-3ZM2 9h20M6 15h3',
  ledger:'M4 21V11h3v10zm7 0V3h3v18zm7 0V7h3v14z',
  benefits:'M3 17h18l-2-3V9a7 7 0 0 0-14 0v5zM10 20a2 2 0 0 0 4 0',
  mileage:'M21 16v-2l-8-5V3.5a1.5 1.5 0 0 0-3 0V9l-8 5v2l8-2.5V19l-2 1.5V22l3.5-1 3.5 1v-1.5L13 19v-5.5l8 2.5z',
  bank:'M2 9 12 3l10 6zM5 12v6m5-6v6m4-6v6m5-6v6M2 21h20',
  search:'M17 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0zm-2 5 6 6',
  plus:'M12 4v16M4 12h16', before:'m15 5-7 7 7 7', after:'m9 5 7 7-7 7',
  refresh:'M21 10A9 9 0 0 0 5 6L3 9m0-6v6h6M3 14a9 9 0 0 0 16 4l2-3m0 6v-6h-6',
  check:'M4 12l5 5L20 6', link:'M10 14l4-4m-7 1-2 2a4.3 4.3 0 0 0 6 6l2-2m-2-10 2-2a4.3 4.3 0 0 1 6 6l-2 2',
};
const icon = name => `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${icons[name]}"/></svg>`;
const banks = {
  icbc:'工商银行 工行 工商 中国工商银行', abc:'农业银行 农行 农业 中国农业银行', boc:'中国银行 中行',
  ccb:'建设银行 建行 建设 中国建设银行', bocom:'交通银行 交行', psbc:'邮储银行 邮储 中国邮政储蓄银行',
  cmb:'招商银行 招行 招商', citic:'中信银行 中信 CNCB', pingan:'平安银行 平安', cib:'兴业银行 兴业',
  cgb:'广发银行 广发', spd:'浦发银行 浦发 上海浦东发展银行', cmbc:'民生银行 民生 中国民生银行',
  ceb:'光大银行 光大 中国光大银行', hxb:'华夏银行 华夏', czb:'浙商银行 浙商',
  hsbc:'滙豐銀行 匯豐銀行 汇丰银行 汇丰香港 滙豐 匯豐', sc:'渣打银行 渣打', za:'眾安銀行 众安银行'
};
const logos = new Map(Object.entries(banks).flatMap(([id,text]) => [id,...text.split(' ')].map(s => [s.toLowerCase(),id])));
function logo(bank) { return logos.get(bank?.trim().toLowerCase()) || ''; }
const networkNames=new Map([
  ['unionpay','银联'],['mc','Mastercard'],['mastercard','Mastercard'],
  ['jcb','JCB'],['visa','VISA'],['amex','American Express']
]);
const networkName=raw=>networkNames.get(raw?.trim().toLowerCase()) ?? raw;
function bankName(raw) {
  if (['汇丰银行','汇丰中国','HSBC China'].includes(raw)) return '汇丰银行';
  if (logo(raw)==='hsbc' || ['HSBC HK','香港汇丰','匯豐香港','滙豐香港'].includes(raw)) return '滙豐銀行';
  if (logo(raw)==='za' || ['ZA Bank','ZA Bank Limited'].includes(raw)) return '眾安銀行';
  return raw;
}
function bankMark(bank) {
  const id = logo(bankName(bank));
  return `<span class="mark">${id ? `<img alt="" src="/app/lookupcards/BankMarks/${id}.png">` : icon('bank')}</span>`;
}
const channels = ['微信','支付宝','京东支付','美团支付','抖音支付','多多支付','程支付','Apple Pay','云闪付 / 银联二维码','实体刷卡','其他支付','渠道待核对'];
const scenes = ['普通消费','京东 App','天猫 App','抖音 App','盒马 App / 门店','广发指定茶咖','华住官方渠道','境外华住官方渠道','境外线下','境外线上','内地 / 澳门合格签账'];
const categories = ['年费','消费达标','积分','出行','活动','还款','其他'];
const tabs = {
  cards:{name:'卡片',title:'我的卡片',add:'添加卡片',hint:'搜索银行、卡片或尾号',filters:{all:'全部',credit:'信用卡',debit:'储蓄卡'}},
  ledger:{name:'流水',title:'大额流水',add:'记一笔',hint:'搜索收款对象、渠道或卡片',filters:{all:'全部',paid:'已刷',planned:'待刷'}},
  benefits:{name:'权益',title:'权益与提醒',add:'添加权益',hint:'搜索权益、卡片或细则',filters:{pending:'待办',done:'已完成',all:'全部'}},
  mileage:{name:'里程',title:'里程测算',add:'',hint:'搜索方案名称或备注',filters:{repay:'里程回本',compare:'里程对比'}}
};
const filters = {cards:'all',ledger:'all',benefits:'pending',mileage:'repay'};
const dateOffset = 978307200; // Foundation Date, 2001-01-01 00:00:00 UTC.
const chinaDate = seconds => new Date((seconds + dateOffset + 28800) * 1000).toISOString();
const isoDay = seconds => chinaDate(seconds).slice(0,10);
const today = () => isoDay(Date.now()/1000 - dateOffset);
const toSeconds = (day,time='00:00') => Date.parse(day+'T'+time+':00+08:00')/1000 - dateOffset;
const yearMonth = day => day.slice(0,7);
const prettyMonth = ym => ym.replace('-',' 年 ') + ' 月';
const number = value => value.toLocaleString('zh-CN',{maximumFractionDigits:2});
const money = (cents,currency) => (currency==='hkd'?'HK$':'¥') + (cents/100).toLocaleString('zh-CN',{minimumFractionDigits:cents%100 ? 2 : 0});
const isPlanned = row => row.paymentStatus==='planned';
const cardName = card => card ? [bankName(card.bank),card.name,card.lastFour].filter(Boolean).join(' · ') : '';
const parts = values => values.filter(Boolean).map(escapeHTML).join(' · ');
const empty = (title,hint='') => `<div class="empty">${icon(tab)}<strong>${escapeHTML(title)}</strong>${escapeHTML(hint)}</div>`;

let archive, revision, fetching=false, saving=false, draft, noticeTimer;
let recovering=false, firstLoad=true;
let tab='cards', month=yearMonth(today()), cardIndex=new Map();
const collection = (doc,section) => section==='ledger' ? doc.spending?.entries ?? [] : doc[section];
const matchText = value => String(value ?? '').normalize('NFKC').toLowerCase().replace(/[\ufe0e\ufe0f]/g,'');
const matches = (...values) => values.some(value => matchText(value).includes(matchText(query.value.trim())));

// Photos arrive independently of the private document. Only look up the
// owner's matching UUIDs, and leave a usable fallback while loading or offline.
const artworkPath='/app/lookupcards/api/artwork';
let faces=new Set(), artworkVersion, artworkRequest, retryArt;
function networkLogo(raw) {
  const key=networkName(raw)?.toLowerCase().replace(/\s/g,'') || '';
  const names=[['unionpay',/银联|銀聯|unionpay/],['mastercard',/mastercard|^master$|万事达|萬事達/],
    ['visa',/visa/],['amex',/amex|americanexpress|运通|運通/],['jcb',/jcb/]];
  const hits=names.filter(([,regex])=>regex.test(key));
  return hits.length===1 ? hits[0][0] : null;
}
function cardArt(card,preview=false) {
  const logo=networkLogo(card.network);
  const image=logo ? `<img class="network ${logo}" alt="" src="/app/lookupcards/NetworkMarks/${logo}.svg">` : '';
  return `<span class="art${preview?' preview':''}" data-art="${escapeHTML(card.id.toUpperCase())}">
    ${image}</span>`;
}
function showArtwork() {
  for (const frame of document.querySelectorAll('[data-art]')) {
    const id=frame.dataset.art;
    const existing=frame.querySelector('.face');
    if (existing && faces.has(id) && existing.dataset.version===artworkVersion) continue;
    existing?.remove();
    if (!faces.has(id)) continue;
    const image=new Image();
    image.className='face';
    image.alt='卡面';
    image.dataset.version=artworkVersion;
    image.loading=frame.classList.contains('preview')?'eager':'lazy';
    image.decoding='async';
    image.onload=()=>image.classList.add('ready');
    image.onerror=()=>image.remove();
    frame.append(image);
    image.src=artworkPath+'/'+id;
  }
}
async function fetchArtwork() {
  if (recovering || artworkRequest || tab!=='cards' || document.hidden || !archive?.cards.length) return;
  const controller=new AbortController();
  artworkRequest=controller;
  const timer=setTimeout(()=>controller.abort(),10000);
  try {
    const response=await fetch(artworkPath,{headers:{'X-LookUpCards-Client':'web','Accept':'application/json'},
      credentials:'same-origin',mode:'same-origin',cache:'no-store',redirect:'error',signal:controller.signal});
    if (!response.ok || !response.headers.get('Content-Type')?.includes('application/json')) return;
    const result=await response.json();
    if (!Array.isArray(result.ids) || controller.signal.aborted) return;
    faces=new Set(result.ids.filter(id=>typeof id==='string' && /^[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}$/.test(id)));
    artworkVersion=String(result.version ?? '');
    showArtwork();
  } catch { /* A missing artwork endpoint must not prevent reading or saving the archive. */ }
  finally {
    clearTimeout(timer);
    if (artworkRequest===controller) artworkRequest=undefined;
  }
}
function refreshArtwork() {
  clearTimeout(retryArt);
  if (tab!=='cards' || !archive?.cards.length) return;
  fetchArtwork();
  // Give the Mac time to finish its separate image upload after a profile change.
  retryArt=setTimeout(fetchArtwork,5500);
}
function cardRows() {
  const cards = archive.cards.filter(c => matches(cardName(c),c.bank,c.network,networkName(c.network),c.annualFee) &&
    (filters.cards==='all' || (c.type ?? 'credit')===filters.cards));
  if (!cards.length) return archive.cards.length ? empty('没有符合条件的卡片','试试其他关键词或类型。') :
    empty('NAS 里还没有卡片','已有档案时，先在 Mac 打开「NAS 同步」上传。也可以点右上角添加第一张卡。');
  return `<div class="cards">${cards.map(c => {
    const debit = c.type==='debit';
    const limit = debit ? c.nonCounterLimit : c.creditLimit;
    return `<button type="button" data-open="${escapeHTML(c.id)}" class="card ${logo(bankName(c.bank))}">
      <span class="split"><span class="control">${bankMark(c.bank)}
        <span class="issuer">${escapeHTML(bankName(c.bank) || '未指定银行')}
          <span class="sub">${parts([networkName(c.network),debit?'储蓄卡':'信用卡'])}</span>
        </span></span>${cardArt(c)}</span>
      <strong>${escapeHTML(c.name)}</strong>
      ${limit ? `<span class="small">${debit?'非柜面限额':'信用额度'}　${escapeHTML(limit)}</span>` : ''}
      <span class="split tail"><span>${c.lastFour ? '••••　'+escapeHTML(c.lastFour) : '未填尾号'}</span><span class="small">${escapeHTML(c.expiry)}</span></span>
    </button>`;
  }).join('')}</div>`;
}

function benefitRows() {
  const rows = archive.benefits.filter(b => matches(b.bank,b.title,b.details,b.category,cardName(cardIndex.get(b.cardID))) &&
    (filters.benefits==='all' || (b.isCompleted?'done':'pending')===filters.benefits));
  rows.sort((a,b) => Number(a.isCompleted)-Number(b.isCompleted) ||
    (a.schedule.date ?? Infinity) - (b.schedule.date ?? Infinity));
  if (!rows.length) return empty(query.value ? '没有匹配的权益' : '这里暂时没有权益', '可以切换分类，或添加一项新权益。');
  return `<div class="list">${rows.map(b => {
    const card = cardIndex.get(b.cardID), bank = card?.bank || b.bank;
    const day = b.schedule.date != null ? isoDay(b.schedule.date) : '';
    const due = day && !b.isCompleted && day<=today();
    const badge = b.isCompleted?'已完成':day===today()?'今天':day ? (day.slice(0,4)===today().slice(0,4)?day.slice(5):day).replaceAll('-','/') : '无日期';
    return `<button type="button" data-open="${escapeHTML(b.id)}" class="row">
      ${bankMark(bank)}
      <span class="main"><strong>${escapeHTML(b.title)}</strong><span class="sub">
        ${b.linked?icon('link'):''} ${parts([b.category,card?.name || bankName(bank),b.target>0 ? number(b.progress||0)+' / '+number(b.target)+' '+b.progressUnit:''])}</span>
        ${b.target>0 ? `<progress aria-label="达标进度" max="${Number(b.target)}" value="${Number(b.progress||0)}"></progress>` : ''}
      </span><span class="chip ${due?'warm':b.isCompleted?'done':''}">${escapeHTML(badge)}</span>
    </button>`;
  }).join('')}</div>`;
}

function ledgerRows() {
  const rows = collection(archive,'ledger').filter(r => yearMonth(isoDay(r.date))===month &&
    matches(cardName(cardIndex.get(r.cardID)),r.recipient,r.memo,r.bankHint,r.channel,r.scene,r.amount/100));
  const visible = rows.filter(r => filters.ledger==='all' || (r.paymentStatus ?? 'paid')===filters.ledger);
  visible.sort((a,b) => b.date-a.date);
  const summary = [false,true].map(planned => {
    const group = rows.filter(r => isPlanned(r)===planned);
    const totals = new Map();
    for (const r of group) {
      if (!planned && r.grossOnly) continue;
      totals.set(r.currency,(totals.get(r.currency)||0)+r.amount);
    }
    const text = [...totals].map(([code,cents]) => `<strong>${money(cents,code)}</strong>`).join('');
    return `<div class="${planned?'planned':''}"><span class="small">${planned?'待刷':'已刷'} · ${group.length} 笔</span>${text || '<strong>—</strong>'}</div>`;
  }).join('');
  $('#totals').innerHTML = `<div class="split">${summary}</div>${rows.some(r=>!isPlanned(r)&&r.grossOnly)?'<p class="hint">未核对实付的记录仅计笔数。</p>':''}`;
  if (!visible.length) return empty('没有符合条件的流水',query.value?'试试其他关键词。':'切换月份或点右上角记一笔。');
  return `<div class="list">${visible.map(r => {
    const c = cardIndex.get(r.cardID), planned=isPlanned(r);
    const date = r.reportedBy!=null ? '日期待核对' : isoDay(r.date).slice(5).replace('-','/');
    return `<button type="button" data-open="${escapeHTML(r.id)}" class="row">
      ${bankMark(c?.bank || r.bankHint)}
      <span class="main"><strong>${parts([c?.name || r.bankHint || '待核对卡片',c?.lastFour])}</strong>
        <span class="sub">${parts([r.channel,date,r.recipient])}</span>
        ${r.memo ? `<span class="sub">${escapeHTML(r.memo)}</span>` : ''}
      </span>
      <span class="end"><strong>${money(r.amount,r.currency)}</strong><span class="chip ${planned?'warm':'done'}">
        ${planned?'待刷':r.grossOnly?'实付待核对':icon('check')+' 已刷'}</span></span>
    </button>`;
  }).join('')}</div>`;
}

function monthPicker() {
  const choices = new Set([month,yearMonth(today()),...collection(archive,'ledger').map(r=>yearMonth(isoDay(r.date)))]);
  return `<div class="month">
    <button aria-label="上个月" data-step="-1">${icon('before')}</button>
    <select aria-label="月份" id="month">${[...choices].sort().reverse().map(m=>`<option value="${m}" ${m===month?'selected':''}>${prettyMonth(m)}</option>`).join('')}</select>
    <button aria-label="下个月" data-step="1">${icon('after')}</button>
    </div><div class="summary" id="totals"></div>`;
}

const calcInput = {ratio:10, fee:0.38, hasFee:false, annualFee:480, trips:4, miles:12000, ticket:900, value:600};
function calcFinite(v, fallback = NaN) {
  if (v === '' || v === null || v === undefined) return fallback;
  const n = Number(v);
  return Number.isFinite(n) ? n : fallback;
}
const yuanText = n => '¥' + (Math.round(calcFinite(n, 0) * 100) / 100).toLocaleString('zh-CN', {maximumFractionDigits: 2});
const calcValText = v => String(Math.round(calcFinite(v, 0) * 10000) / 10000);

function calcRangeRow(key, label, min, max, step, presets = [], suffix = '') {
  const val = calcInput[key];
  const chips = presets.map(p => `<button type="button" data-calc-preset="${key}" data-value="${p}" aria-pressed="${Number(val) === p}">${p}</button>`).join('');
  return `<div class="calc-field">
    <div class="split calc-label"><span>${escapeHTML(label)}</span><span class="calc-input-wrap"><input type="number" inputmode="decimal" data-calc="${key}" min="${min}" max="${max * 10}" step="${step}" value="${escapeHTML(calcValText(val))}" aria-label="${escapeHTML(label)}数值"><span class="small">${escapeHTML(suffix)}</span></span></div>
    <input type="range" data-calc="${key}" min="${min}" max="${max}" step="${step}" value="${escapeHTML(calcValText(val))}" aria-label="${escapeHTML(label)}滑块">
    ${chips ? `<div class="calc-chips">${chips}</div>` : ''}
  </div>`;
}

function calcResultHTML() {
  const ratio = calcFinite(calcInput.ratio), fee = calcFinite(calcInput.fee);
  const miles = Math.round(calcFinite(calcInput.miles, 0));
  const annualFee = calcFinite(calcInput.annualFee, 0), trips = Math.floor(calcFinite(calcInput.trips, 0));
  const ticket = calcFinite(calcInput.ticket), value = calcFinite(calcInput.value);
  const invalid = !(ratio > 0) || !(fee >= 0) || !(miles > 0) || !(ticket >= 0) || !(value >= 0) || (calcInput.hasFee && (annualFee < 0 || !(trips >= 1)));
  if (invalid) {
    return `<div class="panel"><span class="chip warm">参数待完善</span><p class="hint">累积比例与所需里程需大于 0；选择刚性年费后，年费不小于 0 且每年出票张数至少为 1。</p></div>`;
  }
  const spend = miles * ratio;
  const feeCost = spend * fee / 100;
  const annualShare = calcInput.hasFee ? annualFee / trips : 0;
  const total = feeCost + annualShare;
  const per10k = total / miles * 10000;
  const estValue = miles * value / 10000;
  const estDiff = estValue - total;
  const diff = ticket - total;
  const verdict = Math.abs(diff) < 0.005 ? 'tie' : (diff < 0 ? 'cash' : 'miles');
  const verdictText = verdict === 'cash' ? `当前正价下，现金买票更划算（省 ${yuanText(Math.abs(diff))}）` :
    verdict === 'miles' ? `当前正价下，换里程票更划算（省 ${yuanText(Math.abs(diff))}）` : '当前正价与资金成本刚好打平';
  const verdictClass = verdict === 'cash' ? 'chip' : verdict === 'miles' ? 'chip done' : 'chip warm';
  const perMile = (value / 10000).toFixed(4).replace(/0+$/, '').replace(/\.$/, '') || '0';
  return `<div class="panel calc-hero" id="calc-summary">
      <div class="small">临界正价票（里程票资金总成本）</div>
      <div class="calc-big" id="calc-threshold">${yuanText(total)}</div>
      <div class="sub">手续费 ${yuanText(feeCost)} ＋ 年费摊 ${yuanText(annualShare)}</div>
      <div class="calc-rule"><span>票价 &lt; ${yuanText(total)}：现金买划算</span><span>票价 &gt; ${yuanText(total)}：换里程划算</span></div>
      <div id="calc-verdict"><span class="${verdictClass}">${escapeHTML(verdictText)}</span></div>
    </div>
    <div class="panel">
      <div class="calc-metrics">
        <div><span class="small">攒里程需消费</span><strong>${yuanText(spend)}</strong></div>
        <div><span class="small">手续费成本</span><strong>${yuanText(feeCost)}</strong></div>
        <div><span class="small">刚性年费摊</span><strong>${yuanText(annualShare)}</strong></div>
        <div><span class="small">每万里程成本</span><strong>${yuanText(per10k)}</strong></div>
      </div>
    </div>
    <div class="panel">
      <strong>里程估值参考（独立口径）</strong>
      <div class="calc-metrics">
        <div><span class="small">这批里程估值价值</span><strong>${yuanText(estValue)}</strong></div>
        <div><span class="small">估值 − 资金成本</span><strong class="${estDiff >= 0 ? 'pos' : 'neg'}">${estDiff >= 0 ? '+' : '−'}${yuanText(Math.abs(estDiff))}</strong></div>
      </div>
      <p class="hint">估值每里程约 ¥${perMile}；估值不与临界票价重复相加，不计税费、不抵扣现金票返里程。当前正价 ${yuanText(ticket)}，对比请保持单程/往返口径一致。</p>
    </div>`;
}

function mileageCompareHTML() {
  const feeDetail = `<div class="calc-fee-box">${calcRangeRow('annualFee', '刚性年费金额（元/年）', 0, 3000, 10, [360, 480, 800, 1200], '元')}${calcRangeRow('trips', '每年用它出里程票张数', 1, 20, 1, [1, 2, 4, 6], '张')}</div>`;
  return `<div class="panel">
      <strong>买票还是换里程 · 实时联动参数</strong>
      ${calcRangeRow('ratio', '累积比例（每 X 元积 1 里程）', 1, 50, 0.5, [5, 8, 10, 12, 15, 25], '元/里程')}
      ${calcRangeRow('fee', '刷卡手续费率（%）', 0, 3, 0.01, [0, 0.38, 0.4, 0.5, 0.6, 1], '%')}
      <label class="check"><input type="checkbox" data-calc-check="hasFee" ${calcInput.hasFee ? 'checked' : ''}>有刚性年费（计入每张里程票分摊）</label>
      ${feeDetail.replace('class="calc-fee-box"', `class="calc-fee-box" ${calcInput.hasFee ? '' : 'hidden'}`)}
      ${calcRangeRow('miles', '所需里程', 1000, 200000, 500, [6000, 12000, 25000, 50000], '里程')}
      ${calcRangeRow('ticket', '航司正价票价格', 0, 30000, 50, [500, 800, 1200, 2000, 3500], '元')}
      ${calcRangeRow('value', '里程估值（元 / 万里程）', 100, 2000, 10, [400, 500, 600, 800, 900], '元/万')}
    </div>
    <div id="calc-result" class="calc-result">${calcResultHTML()}</div>`;
}

function mileageRepayRows() {
  const mc = archive.mileageComparison;
  const plans = (mc?.plans ?? []).filter(p => matches(p.title, p.bank, p.notes));
  const note = `<div class="panel"><strong>回本方案（与 Mac 同步）</strong><p class="hint">按预计年消费与积分估值测算卡组合回本；精算、图表与方案编辑在 Mac 的「里程测算 → 里程回本」完成。手机端展示同步过来的方案参数，保存其他手机修改时原样保留这些方案。</p></div>`;
  if (!mc || !(mc.plans ?? []).length) {
    return note + empty('还没有同步过来的回本方案', '在 Mac「里程测算 → 里程回本」添加方案并开启 NAS 同步后，这里会显示方案摘要。也可切到上方「里程对比」直接算临界正价票。');
  }
  const header = `<div class="summary"><div class="split"><span>预计年消费<br><strong>${yuanText(mc.annualSpend ?? 0)}</strong></span><span>测算上限<br><strong>${yuanText(mc.maximumSpend ?? 0)}</strong></span><span>方案数<br><strong>${(mc.plans ?? []).length} 套</strong></span></div></div>`;
  if (!plans.length) return note + header + empty('没有匹配的方案', '换个关键词试试。');
  return note + header + `<div class="calc-list">${plans.map(p => {
    const fee = p.annualFee || {}, red = p.redemption || {};
    const feeParts = [fee.method, Number(fee.cash) > 0 ? yuanText(fee.cash) : '', Number(fee.spend) > 0 ? '消费满 ' + yuanText(fee.spend) : ''].filter(Boolean);
    const bits = [p.bank, ...feeParts,
      Number(red.pointsPerMile) > 0 ? number(Number(red.pointsPerMile)) + ' : 1 兑里程' : '',
      Number(p.paymentFeePercent) > 0 ? '手续费 ' + p.paymentFeePercent + '%' : ''].filter(Boolean);
    return `<div class="panel">
      <div class="split"><strong>${escapeHTML(p.title || '未命名方案')}</strong><span class="chip">${number(Number(p.valuePerTenThousand) || 0)} 元/万</span></div>
      <div class="sub">${escapeHTML(bits.join(' · '))}</div>
      ${p.notes ? `<p class="hint note">${escapeHTML(p.notes)}</p>` : ''}
    </div>`;
  }).join('')}</div>`;
}

function mileageRows() {
  return filters.mileage === 'compare' ? mileageCompareHTML() : mileageRepayRows();
}

function renderRows() {
  $('#rows').innerHTML = {cards:cardRows,ledger:ledgerRows,benefits:benefitRows,mileage:mileageRows}[tab]();
  if (tab==='cards') showArtwork();
}
function render() {
  cardIndex = new Map(archive.cards.map(c=>[c.id,c]));
  $('#page').hidden = $('nav').hidden = false;
  $('#loading').hidden = true;
  $('#heading').textContent = tabs[tab].title;
  $('#add').innerHTML = icon('plus')+tabs[tab].add;
  $('#add').hidden = tab==='mileage';
  $('#searchbox').hidden = tab==='mileage' && filters.mileage==='compare';
  $('#tools').innerHTML = (tab==='ledger'?monthPicker():'') +
    '<div class="segments">'+Object.entries(tabs[tab].filters).map(([key,title]) =>
      `<button data-filter="${key}" aria-pressed="${filters[tab]===key}">${title}</button>`).join('')+'</div>';
  query.placeholder = tabs[tab].hint;
  $('nav').innerHTML = Object.entries(tabs).map(([key,item]) =>
    `<button data-tab="${key}" ${tab===key?'aria-current="page"':''}>${icon(key)}${item.name}</button>`).join('');
  renderRows();
}

const textField = (key,label,value,props='') => `<label>${label}<input name="${key}" value="${escapeHTML(value)}" ${props}></label>`;
const area = (key,label,value,lines=3) => `<label>${label}<textarea rows="${lines}" name="${key}">${escapeHTML(value)}</textarea></label>`;
const check = (key,label,state,disabled=false) => `<label class="check"><input name="${key}" type="checkbox" ${state?'checked':''} ${disabled?'disabled':''}>${label}</label>`;
const picker = (key,label,choices,value) => `<label>${label}<select name="${key}">${choices.map(item => {
  const [id,name] = Array.isArray(item)?item:[item,item];
  return `<option value="${escapeHTML(id)}" ${id===value?'selected':''}>${escapeHTML(name)}</option>`;
}).join('')}</select></label>`;
const field = name => editor.elements.namedItem(name);
const value = name => field(name).value.trim();
const cardOptions = () => archive.cards.map(c=>[c.id,cardName(c)]);
const bankField = current => {
  const banksList = [...new Set([...archive.cards.map(c=>bankName(c.bank)),...(archive.bankProfiles||[]).map(b=>b.name),
    ...Object.values(banks).map(s=>s.split(' ')[0]),'汇丰银行'])].filter(Boolean);
  return textField('bank','银行',current,'list="banks" placeholder="选择或输入银行" maxlength="150"') +
    `<datalist id="banks">${banksList.map(bank=>`<option value="${escapeHTML(bank)}"></option>`).join('')}</datalist>`;
};
function editCard(c) {
  const locked = c.lastFour && !c.tailOnly, debit = c.type==='debit';
  return `${draft.original?cardArt(c,true):''}<div class="panel">
    ${textField('name','卡片名称',c.name,'required maxlength="200" placeholder="输入名称"')}
    ${bankField(bankName(c.bank))}
    <div class="split">
      ${picker('type','类型',[['credit','信用卡'],['debit','储蓄卡']],c.type)}
      ${textField('network','卡组织',networkName(c.network),'list="networks" maxlength="60"')}
    </div>
    <datalist id="networks">${['银联','VISA','Mastercard','American Express','JCB'].map(n=>`<option value="${n}"></option>`).join('')}</datalist>
    <div class="split">
      ${textField('lastFour','尾号',c.lastFour,'inputmode="numeric" placeholder="4 位数字" maxlength="4" '+(locked?'disabled':''))}
      ${textField('expiry','有效期',c.expiry,'placeholder="MM/YY" maxlength="20"')}
    </div>
    <p class="hint">${locked?'这张卡的尾号由 Mac 钥匙串管理。':'仅填写卡号末四位。'} 请勿填写完整卡号、验证码或密码。</p>
  </div>
  <div class="panel">
    <div data-kind="credit" ${debit?'hidden':''}>${textField('creditLimit','信用额度',c.creditLimit,'maxlength="80" placeholder="金额与币种"')}</div>
    <div data-kind="debit" ${debit?'':'hidden'}>${textField('nonCounterLimit','非柜面限额',c.nonCounterLimit,'maxlength="80" placeholder="金额与币种"')}</div>
    ${area('annualFee','年费及减免条件',c.annualFee)}
  </div>`;
}
function applyCard(c) {
  if (!value('name')) throw Error('请填写卡片名称。');
  // Preserve native identifiers and imported aliases when only the presentation changed.
  if (value('bank')!==bankName(c.bank)) c.bank=value('bank');
  if (value('network')!==networkName(c.network)) c.network=value('network');
  for (const key of ['name','expiry','annualFee','type']) c[key] = value(key);
  if (!c.lastFour || c.tailOnly) {
    c.lastFour=value('lastFour').normalize('NFKC');
    if (c.lastFour && !/^[0-9]{4}$/.test(c.lastFour)) throw Error('尾号请填写 4 位数字。');
    c.tailOnly=c.lastFour ? true : undefined;
  }
  const limit = c.type==='debit'?'nonCounterLimit':'creditLimit';
  c[limit]=value(limit)||undefined;
  return c;
}

function currencyFor(cardID) {
  const bank = bankName(cardIndex.get(cardID)?.bank);
  return bank!=='汇丰银行' && ['hsbc','za'].includes(logo(bank)) ? 'hkd':'cny';
}
function editEntry(r) {
  const choices=cardOptions();
  if (!r.cardID && r.bankHint) choices.unshift(['',r.bankHint+' · 卡片待核对']);
  const start = month===yearMonth(today()) ? today() : month+'-01';
  return `<div class="panel">
    ${picker('cardID','卡片',choices,r.cardID)}
    ${textField('amount',r.grossOnly?'券前金额':'金额',r.amount==null?'':r.amount/100,'required maxlength="160" inputmode="decimal" placeholder="0.00"')}
    <div class="split">
      ${picker('currency','币种',[['cny','人民币'],['hkd','港元']],r.currency||currencyFor(choices[0]?.[0]))}
      ${picker('paymentStatus','状态',[['paid','已刷'],['planned','待刷']],r.paymentStatus)}
    </div>
    ${textField('recipient','收款对象',r.recipient,'placeholder="姓名、商户或 ☀️ / ☁️" maxlength="256" list="recipients"')}
    <datalist id="recipients">${[...new Set(['☀️','☁️',...collection(archive,'ledger').map(e=>e.recipient)])].filter(Boolean).slice(0,60).map(n=>`<option value="${escapeHTML(n)}"></option>`).join('')}</datalist>
    ${picker('channel','支付渠道',channels,r.channel || '渠道待核对')}
    ${textField('date','日期（北京时间）',r.date==null?start:isoDay(r.date),'required type="date" min="1900-01-02" max="2199-12-31"')}
    ${r.reportedBy!=null ? check('unknownDate','只知道消费月份',true) : ''}
    ${r.grossOnly ? check('grossOnly','实付仍待核对',true) : ''}
  </div>
  <div class="panel">
    ${picker('scene','消费场景',scenes,r.scene)}
    <div id="gross" ${r.channel==='微信'?'':'hidden'}>${textField('orderAmount','券前金额（选填）',r.orderAmount==null?'':r.orderAmount/100,'inputmode="decimal" maxlength="160"')}</div>
    ${area('memo','备注',r.memo,2)}
    ${check('counts','计入合格消费',r.counts!==false)}
    <p class="hint">支持金额相加减。待刷记录在改为已刷后才计入活动进度。</p>
  </div>`;
}
// Work in integer cents, including when adding/subtracting amounts. Never evaluate user input.
function parseMoney(input) {
  const text = input.normalize('NFKC').replace(/−/g,'-').replace(/¥/g,'').replace(/\s*([+-])\s*/g,'$1');
  let cents=0n, sign=1n;
  for (const part of text.split(/([+-])/)) {
    if (part==='+' || part==='-') { sign = part==='+'?1n:-1n; continue; }
    if (!/^(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?$/.test(part)) throw Error('请检查金额，最多填写两位小数。');
    const [whole,fraction=''] = part.replaceAll(',','').split('.');
    cents += sign*(BigInt(whole)*100n+BigInt(fraction.padEnd(2,'0')));
  }
  if (cents<=0n || cents>99999999999900n) throw Error('金额须大于零且不超过 999,999,999,999 元。');
  return Number(cents);
}
function applyEntry(r) {
  if (!value('cardID') && !r.bankHint) throw Error('请先选择卡片。');
  if (r.date==null || value('date')!==isoDay(r.date)) r.date=toSeconds(value('date'));
  if (!field('unknownDate')?.checked) delete r.reportedBy;
  if (!field('grossOnly')?.checked) delete r.grossOnly;
  r.amount=parseMoney(value('amount'));
  for (const key of ['currency','paymentStatus','channel','scene','memo']) r[key]=value(key);
  r.cardID=value('cardID') || undefined;
  r.recipient=value('recipient') || undefined;
  r.counts=field('counts').checked;
  if (r.channel==='微信') {
    r.orderAmount=value('orderAmount') ? parseMoney(value('orderAmount')) : undefined;
    if (r.orderAmount<r.amount) throw Error('券前金额不能小于实付金额。');
  } else if (draft.original?.channel==='微信') delete r.orderAmount;
  return r;
}

function review(b) {
  if (!b.renewal) return '';
  const links = b.renewal.sources.map(s => {
    try {
      const url=new URL(s);
      if (['http:','https:'].includes(url.protocol) && !url.username && !url.password) {
        return `<a href="${escapeHTML(url.href)}" rel="noopener noreferrer" target="_blank">${escapeHTML(url.hostname)}</a>`;
      }
    } catch {}
    return '';
  }).join(' ');
  return `<div class="panel"><strong>${escapeHTML(b.renewal.year)} 年续期核对</strong>
    <p class="note">${escapeHTML(b.renewal.summary)}</p><p class="small">${links}</p></div>`;
}
function editBenefit(b) {
  const s = b.schedule, day=s.date==null?'':isoDay(s.date);
  const time = s.hasTime && day ? chinaDate(s.date).slice(11,16) : '';
  const repeat = s.repeatRules.map(r=>`每${r.interval===1?'':r.interval}${{daily:'天',weekly:'周',monthly:'月',yearly:'年'}[r.frequency]}`).join('、');
  const locked = b.linked || repeat;
  return `<div class="panel">
    ${textField('title','权益名称',b.title,'required maxlength="500"')}
    ${picker('category','类别',categories,b.category)}
    ${picker('cardID','关联卡片',[['','不关联特定卡片'],...cardOptions()],b.cardID)}
    ${bankField(b.bank)}
    ${area('details','权益细则',b.details,b.details?.length>100?8:4)}
  </div>
  <div class="panel">
    ${check('isCompleted','已完成',b.isCompleted,b.linked)}
    <div class="split">
      ${textField('day','提醒日期',day,'type="date" min="1900-01-02" max="2199-12-31" '+(locked?'disabled':''))}
      ${textField('time','时间（北京）',time,'type="time" '+(locked?'disabled':''))}
    </div>
    <p class="hint">${repeat?escapeHTML(repeat)+' · ':''}${b.linked?'已关联 Apple 提醒事项。请在 Mac 或提醒事项中更改日期和完成状态。':repeat?'请在 Mac 编辑重复规则。':'如需系统通知，请在 Mac 发布到提醒事项。'}</p>
  </div>
  <details class="panel" ${b.target!=null||b.progress!=null?'open':''}>
    <summary>手动达标进度</summary>
    <div class="contents">
      <div class="split">${textField('progress','当前进度',b.progress,'inputmode="decimal" maxlength="16"')}${textField('target','目标',b.target,'inputmode="decimal" maxlength="16"')}</div>
      ${textField('progressUnit','单位',b.progressUnit,'placeholder="元、笔、积分" maxlength="24"')}
      <p class="hint">清空目标和当前进度即可移除。自动消费统计规则由 Mac 管理。</p>
    </div>
  </details>${review(b)}`;
}
function applyBenefit(b) {
  if (!value('title')) throw Error('请填写权益名称。');
  if (value('title')!==b.title) {
    delete b.reminderTitle;
    if (b.linked) b.localTitleOverride=true;
  }
  if (value('details')!==b.details) b.detailsEdited=true;
  for (const key of ['title','details','bank','category','progressUnit']) b[key]=value(key);
  b.cardID=value('cardID')||undefined;
  if (!b.linked) b.isCompleted=field('isCompleted').checked;
  const s=b.schedule;
  if (!b.linked && !s.repeatRules.length) {
    const day=value('day'), time=value('time');
    if (time && !day) throw Error('指定时间时，请同时填写日期。');
    if (!day) delete s.date;
    else if (s.date==null || isoDay(s.date)!==day || (s.hasTime?chinaDate(s.date).slice(11,16):'')!==time) {
      s.date=toSeconds(day,time || '00:00');
      s.hasTime=Boolean(time);
    }
  }
  if (value('target') || value('progress')) {
    const current = value('progress') || '0', target = value('target');
    if (![current,target].every(v=>/^\d+(\.\d+)?$/.test(v) && Number(v)<=Number.MAX_SAFE_INTEGER) || Number(target)<=0) {
      throw Error('请检查进度数字，目标须大于 0。');
    }
    b.progress=Number(current);
    b.target=Number(target);
  } else {delete b.progress; delete b.target}
  return b;
}

function openEditor(id) {
  if (tab==='mileage') return;
  if (tab==='ledger' && !archive.cards.length && !id) {
    tab='cards'; query.value=''; render(); notice('先添加卡片，再记一笔'); return;
  }
  const original=id ? collection(archive,tab).find(x=>x.id===id) : undefined;
  if (id && !original) return;
  const initial=original ?? {id:crypto.randomUUID().toUpperCase(),...(tab==='benefits' ? {
    schedule:{hasTime:true,repeatRules:[]}, category:'其他', progressUnit:'元',detailsEdited:false,
    localScheduleOverride:false,localTitleOverride:false,isCondensed:false
  }:{})};
  draft={original,initial};
  $("#save").disabled=false;
  $('#editor-title').textContent = id?'编辑'+tabs[tab].name:tabs[tab].add;
  $('#error').hidden=true;
  $('#content').innerHTML={cards:editCard,ledger:editEntry,benefits:editBenefit}[tab](initial);
  if (field('unknownDate')?.checked) field('date').disabled=true;
  dialog.showModal();
  if (tab==='cards') showArtwork();
  dialog.scrollTop=0;
}
editor.addEventListener('change',({target})=>{
  if (target.name==='type') {
    for (const node of editor.querySelectorAll('[data-kind]')) node.hidden=node.dataset.kind!==target.value;
  } else if (target.name==='cardID') {
    if (tab==='ledger' && !draft.original) field('currency').value=currencyFor(target.value);
    if (tab==='benefits' && target.value) field('bank').value=cardIndex.get(target.value)?.bank || '';
  } else if (target.name==='channel') $('#gross').hidden=target.value!=='微信';
  else if (target.name==='unknownDate') field('date').disabled=target.checked;
  else if (target.name==='paymentStatus' && target.value==='paid' && draft.original?.paymentStatus==='planned') {
    if (field('unknownDate')) field('unknownDate').checked=false;
    field('date').disabled=false;
    field('date').value=today();
  }
});

// Compare-and-swap: never submit a stale whole archive against a newer revision.
class SyncError extends Error {
  constructor(status) {
    super(({401:'飞牛登录已过期。',403:'仅档案所有者可以访问。',409:'另一台设备更新了档案。',
      413:'档案太大，无法同步。',422:'数据校验失败。请检查输入或在 Mac 上处理关联提醒。',
      400:'数据格式不完整。',404:'请检查 NAS 上的 LookUp Cards 版本。'})[status] || '暂时无法连接 NAS。');
    this.status=status;
  }
}
async function request(payload,after) {
  const controller = new AbortController();
  const timer = setTimeout(()=>controller.abort(),18000);
  try {
    const headers = {'Accept':'application/json','X-LookUpCards-Client':'web'};
    const options = {headers,credentials:'same-origin',mode:'same-origin',cache:'no-store',redirect:'manual',signal:controller.signal};
    if (payload) {
      headers['Content-Type']='application/json';
      options.method='POST';
      options.body=JSON.stringify(payload);
    }
    const response=await fetch('/app/lookupcards/api/sync'+(after?'?revision='+after:''),options);
    if (after && response.status===204) return null;
    if (response.type==='opaqueredirect') throw new SyncError(401);
    if (response.status!==200) throw new SyncError(response.status);
    if (!response.headers.get('Content-Type')?.includes('application/json')) throw new SyncError(401);
    const snapshot=await response.json();
    if (!Number.isSafeInteger(snapshot.revision) || snapshot.revision<0 ||
        !(snapshot.revision===0 && snapshot.document===null ||
          snapshot.document?.schema===1 && Array.isArray(snapshot.document.cards) && Array.isArray(snapshot.document.benefits))) {
      throw new SyncError(404);
    }
    // Only an authenticated, valid profile clears the navigation loop guard.
    try { sessionStorage.removeItem('lookupcards.lastReconnect') } catch {}
    return snapshot;
  } catch(err) {
    throw err instanceof SyncError ? err : new SyncError(0);
  } finally { clearTimeout(timer) }
}
function install(snapshot) {
  if (!snapshot) return;
  revision=snapshot.revision;
  archive=snapshot.document ?? {schema:1,cards:[],benefits:[]};
}
function status(title,offline=false) {
  $('#sync').toggleAttribute('data-offline',offline);
  $('#sync').innerHTML=icon('refresh')+title;
}
function notice(message) {
  clearTimeout(noticeTimer);
  $('#toast').hidden=false;
  $('#toast').textContent=message;
  noticeTimer=setTimeout(()=>$('#toast').hidden=true,2300);
}
function message(box,text,action='') {
  box.innerHTML=escapeHTML(text)+action;
  box.hidden=false;
}
function protection(open) {
  $('#protection').hidden=!open;
  $('#sync').setAttribute('aria-expanded',String(open));
}
function workerStatus() {
  const label=$('#worker-state');
  const active=navigator.serviceWorker?.controller;
  const ready=active?.scriptURL===location.origin+'/app/lookupcards/sw.js';
  label.textContent=ready?'已启用':'未就绪，请联网刷新';
  label.toggleAttribute('data-ready',ready);
}
if (isSecureContext && 'serviceWorker' in navigator) {
  navigator.serviceWorker.addEventListener('controllerchange',workerStatus);
  navigator.serviceWorker.register('/app/lookupcards/sw.js',{scope:'/app/lookupcards/',updateViaCache:'none'})
    .then(workerStatus,workerStatus);
  workerStatus();
} else {
  $('#worker-state').textContent='此浏览器不支持';
}
let sessionSheet;
function recover(reason) {
  if (recovering) return;
  recovering=true;
  protection(false);
  const root=$('#session-recovery');
  $('#sync').hidden=$('#page').hidden=$('nav').hidden=true;
  $('#loading').hidden=$('#alert').hidden=$('#toast').hidden=true;
  artworkRequest?.abort();
  clearTimeout(retryArt);
  faces.clear();
  showArtwork();
  $('#rows').replaceChildren();
  $('#tools').replaceChildren();
  if (draft) {
    // Hide the form without destroying the user's unsaved input. Retain its
    // original revision for compare-and-swap when the user chooses to save.
    dialog.close();
  } else {
    archive=revision=undefined;
    cardIndex.clear();
    query.value='';
  }
  $('#scroll').scrollTop=0;
  root.hidden=false;
  if (typeof recoverSession!=='function') {
    // The session may expire between receiving the HTML and loading recovery.js.
    message(root,'请先登录飞牛，再重新检查。',' <a href="/" target="_blank" rel="noopener noreferrer">登录飞牛</a> <button type="button">重新检查</button>');
    const retry=root.querySelector('button');
    retry.onclick=async ()=>{
      retry.disabled=true;
      try {
        const r=await fetch('/app/lookupcards/api/session',{credentials:'same-origin',mode:'same-origin',
          redirect:'manual',cache:'no-store',headers:{'X-LookUpCards-Client':'web'},signal:AbortSignal.timeout(8000)});
        if (r.status===204 && r.headers.get('X-LookUpCards-Session')==='active') resume();
        else retry.textContent='尚未登录，点此重试';
      } catch { retry.textContent='连接失败，点此重试' }
      finally { retry.disabled=false }
    };
    return;
  }
  if (!sessionSheet && 'adoptedStyleSheets' in document) {
    sessionSheet=new CSSStyleSheet();
    sessionSheet.replaceSync(recoveryStyles);
    document.adoptedStyleSheets=[...document.adoptedStyleSheets,sessionSheet];
  }
  recoverSession(root,reason,resume,Boolean(draft));
  function resume() {
    recovering=false;
    root.replaceChildren();
    root.hidden=true;
    $('#sync').hidden=false;
    if (draft) {
      render();
      dialog.showModal();
      message($('#error'),'登录已恢复，输入已保留。请核对后再保存。');
      status('编辑中');
      refreshArtwork();
    } else {
      $('#loading').hidden=false;
      refresh();
    }
  }
}
function report(err,box) {
  status('重新连接',true);
  if (err.status===401 || err.status===403) {
    recover(err.status===403?'denied':'login');
    return;
  }
  message(box,err.message+(draft?' 输入已保留。':''));
}
async function refresh() {
  if (recovering || fetching || draft || saving || document.hidden) return;
  fetching=true;
  status('同步中');
  try {
    const snapshot=await request(null,revision);
    if (draft || recovering) return;
    install(snapshot);
    if (firstLoad && archive.cards.length && collection(archive,'ledger').length) tab='ledger';
    firstLoad=false;
    $('#alert').hidden=true;
    if (snapshot || $('#page').hidden) render();
    if (snapshot) refreshArtwork();
    else fetchArtwork();
    status('NAS 已连接');
  } catch (err) {
    if (!saving && (!draft || err.status===401 || err.status===403)) report(err,$('#alert'));
  } finally {
    fetching=false;
    if (draft && !recovering) status('编辑中');
  }
}
function closeEditor() {
  if (dialog.contains(document.activeElement)) document.activeElement.blur();
  dialog.close();
  $('#content').replaceChildren();
  $('#error').hidden=true;
  draft=undefined;
}
function same(a,b) {
  if (a===b) return true;
  if (!a || !b || typeof a!=='object' || typeof b!=='object') return false;
  return [...new Set([...Object.keys(a),...Object.keys(b)])].every(k=>same(a[k],b[k]));
}
async function recoverConflict(item) {
  const latest=await request();
  const current=latest.document && collection(latest.document,tab).find(r=>r.id===item.id);
  // A timed-out reply may have committed. Retrying must never create a duplicate.
  if (same(current,item)) return latest;
  const missingCard=item.cardID && !latest.document?.cards.some(c=>c.id===item.cardID);
  if (!latest.document || missingCard || !same(current,draft.original)) {
    install(latest);
    draft.conflict=true;
    message($('#error'),'这条记录或关联卡片已在别处更改。为避免覆盖，请先复制要保留的输入，再取消并刷新。');
  } else {
    // Only unrelated records changed. Keep the draft, rebase and require a fresh save.
    install(latest);
    message($('#error'),'其他记录已更新。当前输入已保留，请再点一次保存。');
  }
  return null;
}
editor.addEventListener('submit',async event=>{
  event.preventDefault();
  if (!draft || recovering || saving || draft.conflict) return;
  const box=$('#error');
  box.hidden=true;
  let item;
  try {
    for (const input of editor.querySelectorAll('input:not([disabled]):not([type=checkbox]),textarea')) {
      if (draft.original && input.defaultValue===input.value) continue;
      const plain=input.value.normalize('NFKC').replace(/https?:\/\/[a-z0-9.-]+(?:[/?#][a-z0-9_~:/?#@!$&'()*+,;=%.\-]*)?/gi,' ');
      if (/(?:[0-9][\s-]*){12,}/.test(plain)) {
        throw Error('检测到长号码。为保护隐私，请勿填写完整卡号。');
      }
    }
    item={cards:applyCard,ledger:applyEntry,benefits:applyBenefit}[tab](structuredClone(draft.initial));
  } catch(err) { message(box,err.message); return }
  const document=structuredClone(archive);
  if (tab==='ledger') document.spending ??= {entries:[],enrolled:[],remindersEnabled:false};
  const items=collection(document,tab), index=items.findIndex(r=>r.id===item.id);
  if (index<0) items.unshift(item);
  else items[index]=item;
  saving=true;
  $('#content').inert=true;
  $('#save').disabled=$('#cancel').disabled=true;
  $('#save').textContent='保存中';
  try {
    const reply=await request({revision,document}).catch(err=>{
      if (err.status===409) return recoverConflict(item);
      throw err;
    });
    if (!reply) return;
    install(reply);
    if (tab==='ledger') month=yearMonth(isoDay(item.date));
    if (tab==='benefits') filters[tab]=item.isCompleted?'done':'pending';
    else filters[tab]='all';
    query.value='';
    closeEditor();
    $('#alert').hidden=true;
    render();
    refreshArtwork();
    status('NAS 已连接');
    notice('已保存到 NAS');
  } catch (err) {
    report(err,box);
  } finally {
    saving=false;
    $('#content').inert=false;
    $('#cancel').disabled=false;
    $('#save').disabled=Boolean(draft?.conflict);
    $('#save').textContent='保存';
  }
});

// Never persist keyboard height as a bottom offset. The browser owns the
// viewport size. Hide tabs only while a software keyboard obscures search.
function syncKeyboard() {
  const view=window.visualViewport;
  const typing=document.activeElement===query && view && view.scale===1 &&
    window.innerHeight-view.height>115;
  document.body.toggleAttribute('data-keyboard',Boolean(typing));
}
window.visualViewport?.addEventListener('resize',syncKeyboard);
window.addEventListener('resize',syncKeyboard);
window.addEventListener('pageshow',syncKeyboard);
query.addEventListener('focus',syncKeyboard);
query.addEventListener('blur',()=>document.body.removeAttribute('data-keyboard'));
$('#lens').innerHTML=icon('search');
$('#sync').onclick=()=>{ protection($('#protection').hidden); refresh() };
$('#add').onclick=()=>{ if (tab!=='mileage') openEditor(); };
$('#cancel').onclick=()=>{ if (!saving) { closeEditor(); if (!$("#page").hidden) render(); refresh() } };
dialog.oncancel=e=>{ e.preventDefault(); $('#cancel').click() };
function syncCalcInputs(key, source) {
  for (const el of document.querySelectorAll('input[data-calc]')) {
    if (el.dataset.calc === key && el !== source) el.value = calcValText(calcInput[key]);
  }
  for (const btn of document.querySelectorAll('[data-calc-preset]')) {
    if (btn.dataset.calcPreset === key) btn.setAttribute('aria-pressed', String(Number(btn.dataset.value) === Number(calcInput[key])));
  }
}
function refreshCalcResult() {
  const box = $('#calc-result');
  if (box && tab === 'mileage' && filters.mileage === 'compare') box.innerHTML = calcResultHTML();
}
$('#rows').onclick=e=>{
  const preset = e.target.closest('[data-calc-preset]');
  if (preset) {
    calcInput[preset.dataset.calcPreset] = Number(preset.dataset.value);
    syncCalcInputs(preset.dataset.calcPreset, null);
    refreshCalcResult();
    return;
  }
  const node=e.target.closest('[data-open]');
  if (node) openEditor(node.dataset.open);
};
$('#rows').oninput=e=>{
  const key = e.target.dataset?.calc;
  if (!key || !(key in calcInput)) return;
  const n = calcFinite(e.target.value, NaN);
  calcInput[key] = Number.isFinite(n) ? n : e.target.value;
  syncCalcInputs(key, e.target);
  refreshCalcResult();
};
$('#rows').onchange=e=>{
  const key = e.target.dataset?.calcCheck;
  if (!key || !(key in calcInput)) return;
  calcInput[key] = Boolean(e.target.checked);
  renderRows();
};
$('nav').onclick=e=>{
  const node=e.target.closest('[data-tab]');
  if (!node) return;
  protection(false);
  tab=node.dataset.tab;
  query.value='';
  render();
  $('#scroll').scrollTop=0;
  refreshArtwork();
};
$('#tools').onclick=e=>{
  const node=e.target.closest('button');
  if (!node) return;
  if (node.dataset.filter) filters[tab]=node.dataset.filter;
  if (node.dataset.step) {
    const date=new Date(month+'-01T00:00:00Z');
    date.setUTCMonth(date.getUTCMonth()+Number(node.dataset.step));
    if (date.getUTCFullYear()>=1900 && date.getUTCFullYear()<=2199) month=yearMonth(date.toISOString());
  }
  render();
};
$('#tools').onchange=e=>{ if (e.target.id==='month') { month=e.target.value; render() } };
query.oninput=renderRows;
document.addEventListener('visibilitychange',refresh);
window.addEventListener('online',refresh);
window.addEventListener('pageshow',e=>{ if (e.persisted) refresh() });
setInterval(refresh,30000);
refresh();
