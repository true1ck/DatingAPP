/* routing, interactions, page map */
const $ = id => document.getElementById(id);
const nav = $('nav'), dev = $('device'), fit = $('fit'), notes = $('notes'), map = $('map');
const order = S.map(s => s.id), groups = [...new Set(S.map(s => s.g))];
let cur = 'welcome', toastTimer;

nav.innerHTML = groups.map(g => `<h2>${g}</h2>` + S.filter(s => s.g === g).map(s => `<button data-nav="${s.id}"><span>${s.n}</span>${s.t}</button>`).join('')).join('');

function screenHTML(s, live) {
  const base = s.sheetOf ? byId[s.sheetOf] : s;
  let inner = base.r();
  const sheet = live ? st.sheet : (s.sheetOf ? s.id : null);
  if (sheet) inner += `<div class="sheetwrap" data-close="1">${SH[sheet]()}</div>`;
  if (live && st.toast) inner += `<div class="toast" role="status">${I('match', 22, 2.4)}<span>${st.toast}</span></div>`;
  return s.web ? inner : `<div class="scr">${inner}</div>`;
}
function draw(keepScroll) {
  const s = byId[st.sheet || cur];
  const old = keepScroll && dev.querySelector('.scroll'), top = old ? old.scrollTop : 0;
  dev.className = s.web ? 'browser' : 'phone';
  dev.innerHTML = screenHTML(byId[cur], true);
  const sc = dev.querySelector('.scroll'); if (sc) sc.scrollTop = top;
  const log = dev.querySelector('#chatlog'); if (log) log.scrollTop = log.scrollHeight;
  nav.querySelectorAll('button').forEach(b => b.setAttribute('aria-current', b.dataset.nav === s.id));
  $('crumb').textContent = `${s.n}  ${s.t}`;
  notes.innerHTML = `<h2>${s.t}</h2><p>${s.note}</p>
${s.id === 'pay' ? `<p><button class="next" id="payer" style="min-height:36px;cursor:pointer">${st.payer ? 'Show Priya’s view (free)' : 'Show Aarav’s view (pays ₹399)'}</button></p>` : ''}
<h3>On this screen</h3><ul>${s.parts.map(p => `<li>${p}</li>`).join('')}</ul>
${s.to.length ? `<h3>Leads to</h3><div class="next">${s.to.map(o => `<button data-nav="${o}">${byId[o].t}</button>`).join('')}</div>` : ''}
<h3>Route</h3><p><code>${s.route}</code></p>`;
  scale();
}
function scale() {
  const s = byId[cur], w = s.web ? 1280 : 414, h = s.web ? 820 : 868;
  const k = Math.min(1, (fit.parentElement.clientWidth - 24) / w, s.web ? 1 : Math.max(560, innerHeight - 150) / h);
  dev.style.transform = `scale(${k})`; fit.style.width = w * k + 'px'; fit.style.height = h * k + 'px';
}
function toast(t) {
  st.toast = t; clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { st.toast = null; dev.querySelector('.toast')?.remove(); }, 2600);
}
function go(id, t) {
  const s = byId[id]; if (!s) return;
  if (s.sheetOf) { cur = s.sheetOf; st.sheet = id; } else { cur = id; st.sheet = null; }
  st.toast = null; if (t) toast(t);
  history.replaceState(null, '', '#' + id);
  draw();
}
function setView(isMap) {
  document.body.classList.toggle('mapview', isMap);
  $('vMap').setAttribute('aria-pressed', isMap); $('vProto').setAttribute('aria-pressed', !isMap);
  if (isMap) buildMap(); else scale();
}
function buildMap() {
  const sheet = st.sheet;
  map.innerHTML = '<p>Every screen, in flow order. Click a screen to try it. The links under each one show where it can take you.</p>' + groups.map(g => `<h2>${g}</h2><div class="flow">` + S.filter(s => s.g === g).map(s => `<figure class="${s.web ? 'wide' : ''}"><div class="thumb" data-nav="${s.id}" tabindex="0" role="button" aria-label="Open ${s.t}"><div class="mini" inert>${screenHTML(s, false)}</div></div><figcaption>${s.n}  ${s.t}<span class="route">${s.route}</span></figcaption>${s.to.length ? `<div class="leads">To: ${s.to.map(o => `<button data-nav="${o}">${byId[o].n}</button>`).join('')}</div>` : ''}</figure>`).join('') + '</div>').join('');
  st.sheet = sheet;
}

document.addEventListener('click', e => {
  if (e.target.closest('#payer')) { st.payer = !st.payer; return draw(); }
  const n = e.target.closest('[data-nav]');
  if (n) { setView(false); return go(n.dataset.nav); }
  if (!dev.contains(e.target)) return;
  const el = e.target.closest('[data-go],[data-sheet],[data-close],[data-sun],[data-must],[data-tg],[data-slot],[data-upi],[data-reason],[data-rep],[data-pick],[data-fb],[data-evf],[data-toast]');
  if (!el || (el.matches('.sheetwrap') && e.target !== el)) return;
  const d = el.dataset, redraw = () => draw(true);
  if (d.sun) { st.sun.has(d.sun) ? st.sun.delete(d.sun) : st.sun.size < 3 && st.sun.add(d.sun); return redraw(); }
  if (d.must) { const [k, v] = d.must.split(':'); st.musts[k] = v; return redraw(); }
  if (d.fb) { const [k, v] = d.fb.split(':'); st.fb[k] = +v; return redraw(); }
  if (d.tg) { st.tg[d.tg] = !st.tg[d.tg]; return redraw(); }
  if (d.pick) { const i = +d.pick; st.picks.has(i) ? st.picks.delete(i) : st.picks.add(i); return redraw(); }
  for (const [key, prop] of [['slot', 'slot'], ['upi', 'upi'], ['reason', 'reason'], ['rep', 'report'], ['evf', 'evf']])
    if (d[key] !== undefined) { st[prop] = +d[key]; return redraw(); }
  if (d.sheet) {
    e.preventDefault(); if (d.target) st.target = d.target;
    const open = () => { st.sheet = d.sheet; history.replaceState(null, '', '#' + d.sheet); draw(true); };
    if (el.classList.contains('striker') && !matchMedia('(prefers-reduced-motion: reduce)').matches) { el.classList.add('lit'); return setTimeout(open, 450); }
    return open();
  }
  if (d.close) { st.sheet = null; history.replaceState(null, '', '#' + cur); return redraw(); }
  if (d.go) { e.preventDefault(); return go(d.go, d.toast); }
  if (d.toast) { toast(d.toast); redraw(); }
});
document.addEventListener('change', e => { if (e.target.dataset.block) st.block = e.target.checked; });
document.addEventListener('submit', e => {
  if (e.target.id !== 'chatform') return;
  e.preventDefault();
  const v = $('msg').value.trim(); if (!v) return;
  st.chat.push(['m', v]); draw();
  setTimeout(() => { st.chat.push(['t', 'Ha, perfect. See you then!']); if (cur === 'chat') draw(); }, 1200);
});
const step = d => go(order[(order.indexOf(st.sheet || cur) + d + order.length) % order.length]);
$('prev').onclick = () => step(-1);
$('nextb').onclick = () => step(1);
$('vProto').onclick = () => setView(false);
$('vMap').onclick = () => setView(true);
$('hints').onchange = e => document.body.classList.toggle('hints', e.target.checked);
$('dark').onchange = e => document.body.classList.toggle('dark', e.target.checked);
document.addEventListener('keydown', e => {
  if (e.key === 'Escape' && st.sheet) { st.sheet = null; return draw(true); }
  if (e.key === 'Enter' && e.target.matches('.thumb')) return e.target.click();
  if (document.body.classList.contains('mapview') || /INPUT|TEXTAREA/.test(e.target.tagName)) return;
  if (e.key === 'ArrowRight') step(1);
  if (e.key === 'ArrowLeft') step(-1);
});
addEventListener('resize', scale);
addEventListener('hashchange', () => go(location.hash.slice(1)));
go(byId[location.hash.slice(1)] ? location.hash.slice(1) : 'welcome');
document.fonts.ready.then(scale);
