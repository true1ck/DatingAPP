/* Icons and placeholder artwork. All drawn in code; no real people. */
const P = {
  back: 'M15 5l-7 7 7 7', chev: 'M9 5l7 7-7 7', x: 'M6 6l12 12M18 6L6 18', check: 'M5 12.5l4.5 4.5L19 7',
  shield: 'M12 3l7 3v6c0 4.5-3 7.5-7 9-4-1.5-7-4.5-7-9V6z', cal: 'M4.5 6h15v14h-15zM4.5 10.5h15M8.5 3.5v4M15.5 3.5v4',
  clock: 'M12 21a8.5 8.5 0 1 0 0-17 8.5 8.5 0 0 0 0 17zM12 8v4.5l3 2',
  pin: 'M12 21s-6.5-6-6.5-11a6.5 6.5 0 0 1 13 0c0 5-6.5 11-6.5 11zM12 12.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z',
  send: 'M4 12h15M13 6l6 6-6 6', lock: 'M6.5 10.5h11v10h-11zM8.5 10.5V7.5a3.5 3.5 0 0 1 7 0v3', plus: 'M12 5v14M5 12h14',
  cup: 'M5 8h11v6a5 5 0 0 1-5 5h-1a5 5 0 0 1-5-5zM16 10h1.5a2.5 2.5 0 0 1 0 5H16M8 3.5c0 1.5 1 1.5 1 3M11.5 3.5c0 1.5 1 1.5 1 3',
  pen: 'M4 20l4-1 10.5-10.5-3-3L5 16z', user: 'M12 12.5a4.25 4.25 0 1 0 0-8.5 4.25 4.25 0 0 0 0 8.5zM4 21c1-4.2 4.4-6.2 8-6.2s7 2 8 6.2',
  people: 'M9 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7zM2.5 20c.7-3.6 3.4-5.5 6.5-5.5s5.8 1.9 6.5 5.5M16 4.5a3.3 3.3 0 0 1 0 6.4M18 14.6c2 .7 3.2 2.5 3.6 5.4',
  match: 'M4 21l8.500-8.500M12 12.500c-2.500-2.500-1-6.500 3-10 0 3 5 4.500 5 8.500a4.200 4.200 0 0 1-8 1.500zM15.500 11.500c-1-1.200-.3-2.600.8-3.600.2 1.200 1.400 1.800 1.200 2.800-.2 1-1.200 1.400-2 .8z',
  run: 'M13.5 5.500a1.5 1.500 0 1 0 0-3 1.500 1.500 0 0 0 0 3zM8 21l3-6 3 2v4M7 12l3-4 4 1 2 4 3 1'
};
const I = (k, s = 22, w = 2) => `<svg width="${s}" height="${s}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${P[k]}"/></svg>`;
const DOTS = `<svg width="22" height="22" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><circle cx="5" cy="12" r="2"/><circle cx="12" cy="12" r="2"/><circle cx="19" cy="12" r="2"/></svg>`;
const VERI = `<svg width="24" height="24" viewBox="0 0 24 24" role="img" aria-label="Verified"><path d="${P.shield}" fill="#0C7248" stroke="#fff" stroke-width="1.4"/><path d="M8.5 12l2.5 2.5 4.5-5" stroke="#fff" stroke-width="2.4" fill="none"/></svg>`;

/* a match stick with flame, drawn pointing up from (0,0) */
const stick = (x, y, rot, len = 90) => `<g transform="translate(${x} ${y}) rotate(${rot})"><rect x="-4" y="${-len}" width="8" height="${len}" rx="3" fill="#E9B872"/><ellipse cx="0" cy="${-len}" rx="9" ry="12" fill="#7A1E12"/></g>`;
const flame = (x, y, s = 1) => `<g transform="translate(${x} ${y}) scale(${s})"><g class="flame"><path d="M0 -70 C10 -44 36 -34 32 -4 C30 18 16 28 0 28 C-18 28 -32 16 -32 -4 C-32 -22 -20 -30 -14 -44 C-10 -30 -4 -28 0 -26 C4 -40 -6 -52 0 -70Z" fill="#E4361F"/><path d="M0 -30 C6 -16 18 -10 16 6 C14 18 8 22 0 22 C-10 22 -17 15 -16 4 C-15 -10 -4 -14 0 -30Z" fill="#FFC421"/><ellipse cx="0" cy="13" rx="6" ry="8" fill="#FFF6D8"/></g></g>`;
const matchArt = (w = 120) => `<svg width="${w}" viewBox="0 0 160 170" aria-hidden="true">${stick(40, 165, 26)}${stick(120, 165, -26)}${flame(80, 78, 1.05)}</svg>`;

/* ---------- portraits: flat screen-print figures ---------- */
const rays = (cx, cy, c, n = 18) => Array.from({ length: n }, (_, i) => {
  const a = (i / n) * Math.PI * 2, b = a + Math.PI / n, R = 700;
  return `<path d="M${cx} ${cy}L${cx + Math.cos(a) * R} ${cy + Math.sin(a) * R}L${cx + Math.cos(b) * R} ${cy + Math.sin(b) * R}Z" fill="${c}"/>`;
}).join('');
const SCENE = {
  sun: (a, b) => `${rays(200, 215, b)}<circle cx="200" cy="215" r="150" fill="${a}"/><circle cx="200" cy="215" r="162" fill="none" stroke="#FFF6D8" stroke-width="5"/>`,
  lake: (a, b) => `<circle cx="292" cy="128" r="76" fill="${b}"/>${[322, 352, 382, 412, 442].map((y, i) => `<path d="M-10 ${y}q35 -14 70 0t70 0t70 0t70 0t70 0t70 0" stroke="${b}" stroke-width="${7 + i}" fill="none"/>`).join('')}`,
  leaves: (a, b) => [[20, 70, 40], [372, 110, -35], [8, 250, 75], [392, 280, -70], [80, 8, 15], [330, 2, -12]].map(([x, y, r]) => `<g transform="translate(${x} ${y}) rotate(${r})"><path d="M0 -92C52 -44 52 40 0 92C-52 40 -52 -44 0 -92Z" fill="${b}"/><path d="M0 -76V92" stroke="${a}" stroke-width="5"/></g>`).join(''),
  arch: (a, b) => `<path d="M52 500V190a148 148 0 0 1 296 0V500Z" fill="${b}"/><path d="M70 500V192a130 130 0 0 1 260 0V500" fill="none" stroke="#FFF6D8" stroke-width="6"/><circle cx="34" cy="60" r="12" fill="#FFF6D8"/><circle cx="366" cy="60" r="12" fill="#FFF6D8"/>`,
  city: (a, b) => `${[[-10, 210, 80], [62, 150, 62], [118, 260, 56], [262, 190, 62], [318, 120, 58], [370, 240, 50]].map(([x, y, w]) => `<rect x="${x}" y="${y}" width="${w}" height="${500 - y}" fill="${b}"/>${[0, 1, 2, 3].map(i => `<rect x="${x + 12}" y="${y + 18 + i * 36}" width="${w - 24}" height="10" fill="${a}"/>`).join('')}`).join('')}<circle cx="96" cy="78" r="34" fill="#FFF6D8"/>`
};
const HAIR = {
  crop: h => ['', `<path d="M122 214C106 128 160 86 216 94C272 100 300 140 280 222C274 184 262 166 246 156C214 172 170 168 148 152C136 166 128 186 122 214Z" fill="${h}"/>`],
  sweep: h => ['', `<path d="M122 236C92 140 148 76 224 88C282 96 310 150 280 240C278 196 268 170 250 156C224 190 170 196 138 178C130 194 126 212 122 236Z" fill="${h}"/>`],
  long: h => [`<path d="M108 230C92 130 146 82 200 82C262 82 312 132 292 236C286 318 312 380 336 430C270 462 130 462 64 430C92 376 116 312 108 230Z" fill="${h}"/>`, `<path d="M122 232C110 140 160 108 204 108C254 108 290 146 280 234C262 186 236 152 210 140C196 176 164 200 122 232Z" fill="${h}"/>`],
  bun: h => [`<circle cx="236" cy="92" r="46" fill="${h}"/>`, `<path d="M122 222C112 134 158 106 204 106C254 106 292 138 278 222C268 174 244 146 202 144C160 146 134 172 122 222Z" fill="${h}"/>`],
  curls: h => [`<g fill="${h}">${[[130, 170, 46], [156, 122, 46], [204, 104, 48], [252, 122, 46], [278, 170, 46], [110, 228, 40], [292, 230, 40], [104, 284, 34], [298, 282, 34]].map(([x, y, r]) => `<circle cx="${x}" cy="${y}" r="${r}"/>`).join('')}</g>`, `<g fill="${h}">${[[152, 148, 28], [190, 134, 30], [232, 140, 28], [260, 164, 22]].map(([x, y, r]) => `<circle cx="${x}" cy="${y}" r="${r}"/>`).join('')}</g>`]
};
let uid = 0;
function pic(o) {
  const id = 'a' + (++uid), [hb, hf] = HAIR[o.hair](o.hc), sk = o.skin, sh = o.shade;
  return `<svg viewBox="0 0 400 500" preserveAspectRatio="xMidYMid slice" role="img" aria-label="${o.label || 'Sample artwork'}">
<defs><pattern id="${id}d" width="9" height="9" patternUnits="userSpaceOnUse" patternTransform="rotate(24)"><circle cx="2.5" cy="2.5" r="1.6" fill="#000" opacity=".13"/></pattern><clipPath id="${id}f"><path d="M128 190C128 134 160 116 202 116S276 134 276 190V238C276 296 236 334 202 334S128 296 128 238Z"/></clipPath></defs>
<rect width="400" height="500" fill="${o.bg}"/>${SCENE[o.scene](o.bg, o.bg2)}<rect width="400" height="500" fill="url(#${id}d)"/>${hb}
<path d="M24 500C40 402 108 362 164 352H240C300 362 364 404 378 500Z" fill="${o.top}"/>
<path d="M170 290H234V366C222 392 182 392 170 366Z" fill="${sh}"/>
<path d="M150 356L202 404L164 420L134 364ZM254 356L202 404L240 420L270 364Z" fill="${o.collar || '#FFF6D8'}"/>
<ellipse cx="128" cy="236" rx="13" ry="22" fill="${sk}"/><ellipse cx="276" cy="236" rx="13" ry="22" fill="${sh}"/>
<path d="M128 190C128 134 160 116 202 116S276 134 276 190V238C276 296 236 334 202 334S128 296 128 238Z" fill="${sk}"/>
<g clip-path="url(#${id}f)"><path d="M228 100C216 160 262 190 248 240C238 278 230 310 190 350H300V100Z" fill="${sh}"/>${o.beard ? `<path d="M124 236C140 276 168 270 202 268C236 270 264 276 282 236V350H124Z" fill="${o.hc}"/>` : ''}</g>
<path d="M150 204q18-12 38-3M216 201q20-9 38 3" stroke="${o.hc}" stroke-width="8" fill="none" stroke-linecap="round"/>
<g fill="#1C0F0A"><ellipse cx="170" cy="224" rx="7" ry="8.500"/><ellipse cx="234" cy="224" rx="7" ry="8.500"/></g>
<path d="M204 220C202 244 190 256 196 262C202 267 211 265 215 262" stroke="${o.beard ? '#8C5638' : sh}" stroke-width="5" fill="none" stroke-linecap="round"/>
<path d="M177 ${o.beard ? 290 : 287}Q202 ${o.beard ? 309 : 308} 228 ${o.beard ? 287 : 283}Q203 ${o.beard ? 297 : 295} 177 ${o.beard ? 290 : 287}Z" fill="${o.beard ? '#F3D6C4' : '#A5261A'}" stroke="${o.beard ? '#F3D6C4' : '#A5261A'}" stroke-width="3" stroke-linejoin="round"/>
${o.bindi ? '<circle cx="202" cy="188" r="6" fill="#D9331C"/>' : ''}
${o.ear ? '<g fill="#FFC421" stroke="#7A1E12" stroke-width="3"><circle cx="129" cy="266" r="9"/><circle cx="275" cy="266" r="9"/></g>' : ''}
${o.glasses ? '<g fill="none" stroke="#17227C" stroke-width="6"><circle cx="170" cy="225" r="27"/><circle cx="234" cy="225" r="27"/><path d="M196 222h12"/></g>' : ''}
${hf}</svg>`;
}
const A = { skin: '#C4825A', shade: '#A4613F', hair: 'crop', hc: '#22130F', beard: 1 };
const Pr = { skin: '#B57450', shade: '#93553A', hair: 'long', hc: '#1B0F12', ear: 1, bindi: 1 };
const PEOPLE = {
  aarav: { ...A, top: '#17227C', bg: '#FFC421', bg2: '#F2A516', scene: 'sun', label: 'Aarav, sample artwork' },
  aarav2: { ...A, top: '#FFF6D8', collar: '#D9331C', bg: '#0C7248', bg2: '#08593A', scene: 'leaves', label: 'Aarav in a park, sample artwork' },
  aarav3: { ...A, top: '#D9331C', bg: '#8FC7E8', bg2: '#17227C', scene: 'arch', label: 'Aarav at a café, sample artwork' },
  kabir: { skin: '#D09A70', shade: '#AE7750', hair: 'sweep', hc: '#2A1A12', glasses: 1, top: '#FFF6D8', collar: '#17227C', bg: '#8FC7E8', bg2: '#5AA3D6', scene: 'city', label: 'Kabir, sample artwork' },
  priya: { ...Pr, top: '#D9331C', bg: '#F59AB5', bg2: '#E9799B', scene: 'sun', label: 'Priya, sample artwork' },
  priya2: { ...Pr, top: '#FFC421', bg: '#0C7248', bg2: '#08593A', scene: 'leaves' },
  priya3: { ...Pr, top: '#0C7248', bg: '#FFC421', bg2: '#D9331C', scene: 'lake' },
  priya4: { ...Pr, top: '#FFF6D8', collar: '#D9331C', bg: '#8FC7E8', bg2: '#17227C', scene: 'arch' }
};
const MEN = ['Kabir', 'Rohan', 'Aditya', 'Sameer', 'Vikram', 'Arjun', 'Neel', 'Ishaan', 'Dev'];
function man(i) {
  const sk = [['#D09A70', '#AE7750'], ['#A8694A', '#884E34'], ['#DCA87E', '#BA855C'], ['#B87A55', '#96593B'], ['#9C6244', '#7C4830']][i % 5];
  const bg = [['#FFC421', '#F2A516', 'sun'], ['#8FC7E8', '#17227C', 'arch'], ['#0C7248', '#08593A', 'leaves'], ['#F59AB5', '#D9331C', 'lake'], ['#8FC7E8', '#5AA3D6', 'city']][(i * 2) % 5];
  return { skin: sk[0], shade: sk[1], hair: ['crop', 'sweep', 'curls', 'crop', 'sweep'][i % 5], hc: '#1E110D', beard: i % 3 === 0, glasses: i % 4 === 1, top: ['#17227C', '#FFF6D8', '#D9331C', '#0C7248', '#FFC421'][(i + 2) % 5], bg: bg[0], bg2: bg[1], scene: bg[2], label: MEN[i] + ', sample artwork' };
}
/* framed picture */
const ph = (k, h, extra = '', cls = '') => `<div class="ph ${cls}" style="height:${h}px">${pic(typeof k === 'string' ? PEOPLE[k] : k)}${extra}</div>`;

/* event label art */
const emblem = (kind, bg, ring) => `<svg viewBox="0 0 320 130" preserveAspectRatio="xMidYMid slice" style="width:100%;height:100%" aria-hidden="true"><rect width="320" height="130" fill="${bg}"/>${rays(160, 65, ring, 20)}<circle cx="160" cy="65" r="43" fill="#FFF6D8" stroke="#17227C" stroke-width="4"/><g transform="translate(131 36) scale(2.4)" fill="none" stroke="#17227C" stroke-width="1.800" stroke-linecap="round" stroke-linejoin="round"><path d="${P[kind]}"/></g></svg>`;
