/* Every screen, grouped by flow. Numbers and routes follow the implementation plan, section 5. */
const st = {
  sun: new Set(['run', 'cook']), musts: { age: 'm', look: 'm', travel: 'n', smoke: 'm', diet: 'n', kids: 'n' }, slot: 0, upi: 0, reason: 1, report: 1, block: true,
  picks: new Set([1, 5]), tg: { share: true, pause: true, priv: false, ana: false, notif: true }, fb: { again: 2, match: 0, safe: 0 },
  target: 'My ideal Sunday', evf: 0, payer: false,
  chat: [['t', 'Your note made me laugh. I do a big Sunday dal for whoever is around.'], ['m', 'Then I’m bringing the rice. See you Saturday!'], ['t', 'Green jacket, by the window. 11 sharp?']],
  sheet: null, toast: null
};

/* ---------- shared pieces ---------- */
const hdr = (back, right = '', title = '') => `<div class="row between" style="min-height:46px">${back ? `<button class="icon" data-go="${back}" aria-label="Back">${I('back')}</button>` : '<span></span>'}<h3>${title}</h3>${right || '<span style="width:46px"></span>'}</div>`;
const steps = (n, of) => `<div class="steps" role="img" aria-label="Step ${n} of ${of}">${Array.from({ length: of }, (_, i) => `<i class="${i < n ? 'on' : ''}"></i>`).join('')}</div>`;
const tabs = on => `<nav class="tabs" aria-label="Main">${[['intros', 'Intros', 'match'], ['dates', 'Dates', 'cup'], ['events', 'Events', 'people'], ['you', 'You', 'user']].map(([id, l, ic]) => `<button class="${on === id ? 'on' : ''}" data-go="${id}">${I(ic, 24)}<span>${l}</span></button>`).join('')}</nav>`;
const sw = (k, label) => `<button class="sw ${st.tg[k] ? 'on' : ''}" data-tg="${k}" role="switch" aria-checked="${st.tg[k]}" aria-label="${label}"></button>`;
const why = (t, extra = '') => `<div class="why" style="${extra}"><b>${I('match', 17, 2.4)}Why you two</b>${t}</div>`;
const chev = I('chev', 20);
const logo = (s = 34) => `<div class="row" style="gap:8px;align-items:baseline"><span class="disp" style="font-size:${s}px">mila</span><span lang="hi" style="font-family:'Anek Devanagari',sans-serif;font-weight:700;font-size:${s * .6}px;color:var(--sulphur)">मिला</span></div>`;

const S = [
/* ================= Onboarding ================= */
{ id: 'welcome', g: 'Joining', n: '01', t: 'Welcome', route: '/welcome', to: ['phone', 'waitlist'],
  note: 'The promise as a matchbox label: two matches, one flame. No photo wall and no fake member counts.', parts: ['Match label', 'Invite and waitlist buttons'],
  r: () => `<div class="pad night">
<div class="row between">${logo()}<span style="font-size:14.5px;font-weight:600">Bengaluru and Pune</span></div>
<div class="label" style="margin-top:22px;background:#FCFBF6;border-color:#FFC421"><div class="in" style="border-color:#17227C;background:#FFC421;position:relative;height:296px;display:grid;place-items:center">
<svg viewBox="0 0 330 330" preserveAspectRatio="xMidYMax slice" width="100%" height="100%" style="position:absolute;inset:0" aria-hidden="true">${rays(165, 140, '#F2A516', 22)}<circle cx="165" cy="140" r="112" fill="#D9331C"/><circle cx="165" cy="140" r="122" fill="none" stroke="#FCFBF6" stroke-width="5"/>${stick(105, 270, 25, 130)}${stick(225, 270, -25, 130)}${flame(165, 138, 1.25).replace('#E4361F', '#FFF6D8')}
<path d="M0 270H330V330H0Z" fill="#17227C"/><text x="165" y="310" text-anchor="middle" fill="#FCFBF6" font-size="28" font-weight="800" style="font-stretch:78%">One good match a week</text></svg></div></div>
<div class="grow"></div>
<h1 style="font-size:50px;line-height:.96;margin-top:14px">We introduce.<br>You decide.</h1>
<p class="sub" style="margin-top:10px">Everyone is verified. We pick, you say yes or pass, and the first date is at a café we trust.</p>
<div class="col" style="gap:8px;margin-top:18px">
<button class="btn" data-go="phone" style="background:#FFC421;border-color:#FFC421">I have an invite code</button>
<button class="btn line" data-go="waitlist">Join the waitlist</button>
<button class="btn text" data-go="phone">I already have an account</button></div></div>` },

{ id: 'waitlist', g: 'Joining', n: '01b', t: 'Waitlist', route: '/join?code=', to: ['phone', 'welcome'],
  note: 'Your place in line is a numbered token, like at a busy counter. It is a real position, with the way to skip it.', parts: ['Queue token', 'Event updates toggle'],
  r: () => `<div class="pad">${hdr('welcome')}
<h1 style="margin-top:18px">You’re on the list</h1><p class="sub" style="margin-top:8px">We open spots as each city stays balanced. Women join first, and a member’s invite skips the line.</p>
<div class="label" style="margin-top:20px;background:#D9331C;border-color:#D9331C"><div class="in" style="border:2px dashed #FCFBF6;color:#FCFBF6;text-align:center;padding:18px"><p style="font-weight:700">Your place in Bengaluru</p><div class="disp" style="font-size:132px;line-height:.95">412</div><p style="font-size:15px">About 60 people join from the list each week.</p></div></div>
<div class="list" style="margin-top:14px"><div class="li"><div class="grow"><b>Tell me about partner events</b><small>Verified events can let you in early</small></div>${sw('notif', 'Event updates')}</div>
<button class="li" data-go="phone"><div class="grow"><b>I got an invite code</b><small>Enter it to skip the list</small></div>${chev}</button></div>
<div class="grow"></div><button class="btn line" data-go="welcome">Done</button></div>` },

{ id: 'phone', g: 'Joining', n: '02', t: 'Phone and code', route: '/auth/phone, /auth/otp', to: ['verify', 'welcome'],
  note: 'Phone and code on one screen. The privacy notice sits above the button.', parts: ['Number field', 'Six code boxes'],
  r: () => `<div class="pad">${hdr('welcome')}
<h1 style="margin-top:18px">What’s your number?</h1><p class="sub" style="margin-top:8px">We’ll text you a 6-digit code. Matches never see your number.</p>
<div class="row" style="margin-top:22px;gap:8px"><span class="list" style="height:60px;padding:0 14px;display:flex;align-items:center;font-size:19px;font-weight:700">+91</span><input type="text" value="98450 12345" aria-label="Mobile number" style="height:60px;font-size:24px;font-weight:700"></div>
<h3 style="margin-top:24px">Enter the code</h3>
<div style="display:grid;grid-template-columns:repeat(6,1fr);gap:7px;margin-top:10px">${['4', '8', '2', '', '', ''].map((d, i) => `<span class="disp" style="height:62px;border:${i === 3 ? '3px solid var(--flame)' : '2px solid var(--frame)'};border-radius:8px;display:grid;place-items:center;font-size:34px">${d}</span>`).join('')}</div>
<p class="sub" style="font-size:15px;margin-top:12px">Resend in 0:24, or <u>get it on WhatsApp</u></p>
<div class="grow"></div>
<p class="sub" style="font-size:14px;margin-bottom:12px">By continuing you agree to the <u>Terms</u> and have read the <u>Privacy notice</u>, which says what we collect and why. You can withdraw consent in Settings.</p>
<button class="btn" data-go="verify">Continue</button></div>` },

{ id: 'verify', g: 'Joining', n: '03', t: 'Verify', route: '/onboarding/verify', to: ['interview'],
  note: 'Three checks before anyone can see you, stamped as they pass.', parts: ['Three stamped checks', 'What we keep'],
  r: () => `<div class="pad">${hdr('phone')}
<h1 style="margin-top:16px">Show us it’s really you</h1><p class="sub" style="margin-top:8px">Nobody sees your profile until all three are done.</p>
<div class="list" style="margin-top:20px">${[['Phone number', 'Confirmed', 1], ['Live selfie', 'Matched to your photos', 1], ['ID through DigiLocker', 'Aadhaar or driving licence, about 2 minutes', 0]].map(([a, b, d]) => `<div class="li" style="min-height:82px"><span style="width:50px;height:50px;border-radius:50%;flex:none;display:grid;place-items:center;${d ? 'border:3px double var(--leaf);color:var(--leaf);transform:rotate(-9deg)' : 'border:2px dashed var(--ink2);color:var(--ink2)'}">${I(d ? 'check' : 'lock', 24, d ? 3 : 2)}</span><div class="grow"><b>${a}</b><small>${b}</small></div></div>`).join('')}</div>
<div class="note" style="margin-top:14px">${I('lock')}<p>We keep the result, your name and date of birth. We never store your Aadhaar number. You must be 21 or older.</p></div>
<div class="grow"></div><button class="btn" data-go="interview">Continue with DigiLocker</button><button class="btn text">Why we verify everyone</button></div>` },

{ id: 'interview', g: 'Joining', n: '04', t: 'Interview question', route: '/onboarding/interview/:step', to: ['answer', 'verify'],
  note: 'About ten quick-tap questions. Choose up to three; progress saves after each.', parts: ['Progress', 'Choice chips'],
  r: () => `<div class="pad">${hdr('verify', '<button class="btn text" style="width:auto;padding:0" data-go="answer">Skip</button>')}${steps(6, 12)}
<h1 style="font-size:46px">What does a good Sunday look like?</h1><p class="sub" style="margin-top:10px">Pick up to three.</p>
<div class="chips" style="margin-top:22px">${[['brunch', 'Slow brunch'], ['run', 'Morning run'], ['family', 'Family lunch'], ['cook', 'Cooking at home'], ['friends', 'Out with friends'], ['temple', 'Temple or church'], ['trip', 'A day trip'], ['sleep', 'Catching up on sleep'], ['gig', 'Gigs and plays'], ['help', 'Volunteering']].map(([k, l]) => `<button class="chip ${st.sun.has(k) ? 'on' : ''}" aria-pressed="${st.sun.has(k)}" data-sun="${k}">${st.sun.has(k) ? I('check', 16, 3) : ''}${l}</button>`).join('')}</div>
<div class="grow"></div><p class="sub" style="font-size:14px;margin-bottom:12px">Only used to pick introductions and write your “why you two” notes.</p><button class="btn" data-go="answer">Next</button></div>` },

{ id: 'answer', g: 'Joining', n: '05', t: 'Written answer', route: '/onboarding/written/:n', to: ['musts', 'interview'],
  note: 'Three short written answers feed the matching and the “why you two” notes.', parts: ['Ruled writing field', 'Writing tip'],
  r: () => `<div class="pad">${hdr('interview')}${steps(10, 12)}
<h1>What are you looking for?</h1><p class="sub" style="margin-top:8px">First of three answers in your own words.</p>
<textarea rows="7" aria-label="Your answer" style="margin-top:16px;font-size:18px;line-height:32px;padding-top:6px;background-image:repeating-linear-gradient(transparent 0 31px,var(--line) 31px 32px);background-position:0 6px;background-attachment:local">Someone steady who likes early mornings and long conversations. I want to build a home in the next couple of years, close to both our families, with a dog and too many plants.</textarea>
<div class="row between" style="margin-top:6px"><small>Shown only in your matches’ notes</small><small>172 of 400</small></div>
<div class="why" style="margin-top:14px"><b>A tip</b>Specific beats general. “Sunday runs and my nani’s rajma” tells us more than “I love travel and food”.</div>
<div class="grow"></div><button class="btn" data-go="musts">Next</button></div>` },

{ id: 'musts', g: 'Joining', n: '06', t: 'Musts and nice-to-haves', route: '/onboarding/preferences', to: ['builder', 'answer'],
  note: 'A must rules people out, a nice-to-have nudges. The count of people who fit changes as you toggle (sample numbers).', parts: ['Must / Nice switches', 'Live count'],
  r: () => { const m = Object.values(st.musts).filter(v => v === 'm').length; return `<div class="pad">${hdr('answer')}
<h1 style="margin-top:12px">What matters to you</h1><p class="sub" style="margin-top:6px">A must rules people out. A nice-to-have only nudges.</p>
<div class="list" style="margin-top:14px">${[['age', 'Age', '26 to 33'], ['look', 'Looking for', 'Marriage in 1 to 2 years'], ['travel', 'Travel time', 'Up to 45 minutes'], ['smoke', 'Smoking', 'Never'], ['diet', 'Diet', 'Vegetarian'], ['kids', 'Children', 'Wants them someday']].map(([k, a, b]) => `<div class="li"><div class="grow"><small>${a}</small><b>${b}</b></div><span class="seg"><button class="${st.musts[k] === 'm' ? 'on' : ''}" data-must="${k}:m">Must</button><button class="${st.musts[k] === 'n' ? 'on' : ''}" data-must="${k}:n">Nice</button></span></div>`).join('')}</div>
<div class="why row" style="margin-top:12px;gap:14px"><span class="disp" style="font-size:52px">${[620, 480, 340, 210, 130, 80, 50][m]}</span><span>people in Bengaluru fit your ${m} musts</span></div>
<div class="grow"></div><button class="btn" data-go="builder">Save and continue</button></div>`; } },

{ id: 'builder', g: 'Joining', n: '07', t: 'Photos and prompts', route: '/onboarding/profile', to: ['review', 'musts'],
  note: '3 to 6 photos (one must match the selfie) and 3 prompts.', parts: ['Framed main photo', 'Add tiles', 'Prompt rows'],
  r: () => { const add = `<button aria-label="Add photo" style="border:2px dashed var(--ink2);border-radius:6px;background:transparent;display:grid;place-items:center">${I('plus', 28)}</button>`; return `<div class="pad">${hdr('musts')}
<h1 style="margin-top:10px">Your profile</h1><p class="sub" style="margin-top:4px">3 to 6 photos and 3 prompts. Hold a photo to move it.</p>
<div style="display:grid;grid-template-columns:repeat(3,1fr);grid-template-rows:repeat(3,92px);gap:8px;margin-top:14px">
<div style="grid-column:span 2;grid-row:span 2">${ph('priya', 192, '<span class="tag" style="position:absolute;left:8px;bottom:8px;background:#FCFBF6;color:#17227C">Main photo</span>')}</div>
${ph('priya2', 92)}${ph('priya3', 92)}${ph('priya4', 92)}${add}${add}</div>
<div class="list" style="margin-top:12px">${[['My ideal Sunday', 'A long run, then cooking for friends'], ['I’ll fall for you if', 'You call your parents back the same day'], ['A non-negotiable', 'Dogs. Or at least one dog.']].map(([q, a]) => `<button class="li"><div class="grow"><small>${q}</small><b>${a}</b></div>${I('pen', 18)}</button>`).join('')}</div>
<div class="grow"></div><button class="btn" data-go="review">Preview and submit</button></div>`; } },

{ id: 'review', g: 'Joining', n: '08', t: 'In review', route: '/onboarding/review', to: ['reveal'],
  note: 'A person checks every new profile. Sets up the first Thursday.', parts: ['Your label', 'Status rows'],
  r: () => `<div class="pad">
<div class="label" style="width:208px;align-self:center;transform:rotate(-3deg);margin-top:8px"><div class="in">${ph('priya', 224)}<div class="plate" style="justify-content:center"><span class="name" style="font-size:28px">Priya, 28</span></div></div></div>
<h1 style="text-align:center;margin-top:20px">You’re in review</h1><p class="sub" style="text-align:center;margin-top:8px">A real person checks every profile, usually within a day. Your first introductions could come on Thursday at 8 PM.</p>
<div class="list" style="margin-top:18px">${[['Verified', 'Done'], ['Interview', 'Done'], ['Profile check', 'In review']].map(([a, b], i) => `<div class="li" style="min-height:50px"><b class="grow">${a}</b><span style="font-weight:800;color:${i < 2 ? 'var(--leaf)' : 'var(--flame-ink)'}">${b}</span></div>`).join('')}</div>
<div class="grow"></div><button class="btn" data-go="reveal">Got it</button></div>` },

/* ================= Introductions ================= */
{ id: 'reveal', g: 'The weekly introduction', n: '09a', t: 'Thursday reveal', route: '/intros (first open after a drop)', to: ['intros'],
  note: 'The weekly ritual: a new matchbox opens with this week’s two labels.', parts: ['Two labels', 'One button'],
  r: () => `<div class="pad night" style="text-align:center">
<p style="font-weight:700;margin-top:18px">Thursday, 8:00 PM</p><h1 style="font-size:56px;margin-top:6px">Two people for you this week</h1>
<div style="position:relative;height:360px;margin-top:24px">
<div class="label" style="position:absolute;left:4px;top:40px;width:196px;transform:rotate(-8deg);border-color:#FFC421;background:#FCFBF6"><div class="in">${ph('kabir', 250)}</div></div>
<div class="label" style="position:absolute;right:4px;top:8px;width:208px;transform:rotate(6deg);border-color:#FFC421;background:#FCFBF6"><div class="in">${ph('aarav', 268)}<p class="disp" style="color:#17227C;font-size:28px;padding:8px">Aarav, 29</p></div></div></div>
<p class="sub">Picked from 412 verified people for what you said matters. You have until Saturday 8 PM to answer.</p>
<div class="grow"></div><button class="btn" data-go="intros" style="background:#FFC421;border-color:#FFC421">Open them</button></div>` },

{ id: 'intros', g: 'The weekly introduction', n: '09', t: 'This week’s intros', route: '/intros', to: ['profile', 'between', 'dates', 'events', 'you'],
  note: 'Each introduction is a numbered label: there are only two, and you can see that. The deadline is a date, never a ticking timer.', parts: ['Introduction label', 'Why you two', 'Tab bar'],
  r: () => `<div class="scroll"><div class="body">
<div class="row between" style="align-items:flex-end"><h1>This week</h1><span class="tag">Answer by Sat 8 PM</span></div>
<button class="bare" data-go="profile" aria-label="Open Aarav’s profile" style="margin-top:14px;width:100%"><div class="label"><div class="in">
${ph('aarav', 318, '<span class="tag" style="position:absolute;left:10px;top:10px;background:#FCFBF6;color:#17227C">1 of 2</span>')}
<div class="plate"><div><div class="row" style="gap:8px"><span class="name">Aarav, 29</span>${VERI}</div><small>Product designer in Indiranagar, 25 min away</small></div>${chev}</div>
${why('Both serious within two years, Sunday runners, and you both cook for family.', 'border-radius:0')}</div></div></button>
<button class="bare" data-go="profile" style="margin-top:12px;width:100%"><div class="label row"><div style="width:76px;flex:none">${ph('kabir', 84)}</div><div class="grow"><small>2 of 2</small><p class="name" style="font-size:28px">Kabir, 31</p><small>Doctor in HSR Layout, close to family</small></div>${chev}</div></button>
</div></div>${tabs('intros')}` },

{ id: 'profile', g: 'The weekly introduction', n: '10', t: 'Profile view', route: '/intros/:introId', to: ['yes', 'pass', 'report', 'intros'],
  note: 'Photos and prompts interleaved. Tap a match button to say yes to that exact thing, or strike the strip at the bottom to say yes to Aarav. Scroll inside the phone.', parts: ['Framed photos', 'Prompt cards', 'Match buttons', 'Striker strip and Pass'],
  r: () => {
    const m = (t, abs) => `<button class="icon" data-sheet="yes" data-target="${t}" aria-label="Say yes to ${t}" style="background:var(--flame);border-color:#FCFBF6;color:#fff;width:52px;height:52px;${abs ? 'position:absolute;right:10px;bottom:10px;z-index:2' : ''}">${I('match', 28, 2.2)}</button>`;
    const pr = (q, a) => `<div class="label"><div class="in" style="padding:14px 16px 12px"><small style="font-weight:700">${q}</small><p class="disp" style="font-size:32px;margin-top:4px">${a}</p><div class="row between" style="justify-content:flex-end;margin-top:6px">${m(q)}</div></div></div>`;
    const photo = (k, t) => `<div class="label"><div class="in">${ph(k, 400, m(t, 1))}</div></div>`;
    return `<div class="scroll"><div class="body col" style="gap:12px;padding-bottom:128px">
<div class="row between">${`<button class="icon" data-go="intros" aria-label="Back">${I('back')}</button>`}<span class="tag">1 of 2 this week</span><button class="icon" data-sheet="report" aria-label="Report or block">${DOTS}</button></div>
<div class="label"><div class="in">${ph('aarav', 420, m('Main photo', 1))}<div class="plate"><div><div class="row" style="gap:8px"><span class="name">Aarav, 29</span>${VERI}</div><small>Product designer in Indiranagar</small></div></div></div></div>
${why('You both want something serious within two years, you both run on Sunday mornings, and you both wrote about cooking for family.')}
<div class="chips">${['5 ft 10', 'Vegetarian', 'Never smokes', 'Drinks sometimes', 'Hindi, English, Kannada', 'Wants children', '25 min from you'].map(f => `<span class="chip fact">${f}</span>`).join('')}</div>
${pr('My ideal Sunday', 'A long run by Ulsoor Lake, then cooking for whoever turns up.')}
${photo('aarav2', 'Park photo')}
${pr('I’ll fall for you if', 'You call your parents back the same day.')}
${photo('aarav3', 'Café photo')}
${pr('Together we could', 'Learn my nani’s rajma without calling her every five minutes.')}
<button class="btn text" style="color:var(--flame-ink)" data-sheet="report">Report or block Aarav</button></div></div>
<div class="dock row"><button class="btn line" style="width:104px;min-height:60px" data-sheet="pass">${I('x', 20, 2.6)}Pass</button>
<button class="striker" data-sheet="yes" data-target="Whole profile"><span>${I('match', 24, 2.4)}Strike to say yes</span></button></div>`; } },

{ id: 'yes', g: 'The weekly introduction', n: '11', t: 'Yes with a note', sheetOf: 'profile', route: '/intros/:introId/yes', to: ['mutual', 'profile'],
  note: 'Your yes points at one photo or prompt, with an optional note of up to 140 characters.', parts: ['Quoted target', 'Note field'], r: () => '' },
{ id: 'pass', g: 'The weekly introduction', n: '12', t: 'Pass with a reason', sheetOf: 'profile', route: '/intros/:introId/pass', to: ['between', 'report', 'profile'],
  note: 'One tap reason, private to the team. “I’d rather not say” is allowed, as the plan asks.', parts: ['Reason chips', 'Confirm button'], r: () => '' },

{ id: 'between', g: 'The weekly introduction', n: '13', t: 'Between drops', route: '/intros (waiting)', to: ['dates', 'event', 'you'],
  note: 'The rest of the week: when the next introductions come, what happened last week, and two useful things to do.', parts: ['Next date block', 'Last week', 'Two suggestions'],
  r: () => `<div class="scroll"><div class="body">
<h1>Intros</h1>
<div class="label" style="margin-top:14px;background:var(--night);border-color:var(--night);color:#FCFBF6"><div class="in" style="border-color:#FCFBF6;padding:16px 18px;display:flex;justify-content:space-between;align-items:center"><div><p style="font-weight:700">Next introductions</p><p class="disp" style="font-size:44px">Thursday 8 PM</p><p style="font-size:15px">We’ll send you a notification.</p></div>${matchArt(78)}</div></div>
<h2 style="margin:22px 0 10px">Last week</h2>
<div class="list"><button class="li" data-go="dates"><div style="width:56px;flex:none">${ph('aarav', 64)}</div><div class="grow"><b>Aarav, it’s mutual</b><small>Coffee on Saturday at 11 AM</small></div>${chev}</button>
<div class="li"><div style="width:56px;flex:none;filter:grayscale(1)">${ph('kabir', 64)}</div><div class="grow"><b>Kabir, you passed</b><small>Too far. We’ll keep picks closer.</small></div></div></div>
<h2 style="margin:22px 0 10px">While you wait</h2>
<div class="list"><button class="li" data-go="event">${I('run', 30)}<div class="grow"><b>Run and brunch</b><small>Sunday in Cubbon Park, 8 spots left</small></div>${chev}</button>
<button class="li" data-go="you">${I('plus', 30)}<div class="grow"><b>Add a 5th photo</b><small>Show another side of your week</small></div>${chev}</button></div>
</div></div>${tabs('intros')}` },

/* ================= Dates ================= */
{ id: 'mutual', g: 'The date', n: '14', t: 'It’s mutual: pick a time', route: '/dates/book/:introId', to: ['pay', 'dates'],
  note: 'The payoff: two matches, one flame. Then two café times that are fair on travel for both.', parts: ['Flame moment', 'Two time slots'],
  r: () => `<div class="pad night" style="padding:0">
<div style="padding:48px 22px 0;text-align:center">
<div class="row" style="justify-content:center;gap:0;align-items:flex-end;height:180px">
<div class="label" style="width:104px;transform:rotate(-7deg);background:#FCFBF6;border-color:#FFC421">${ph('priya', 126)}</div>
<div style="margin:0 -14px;z-index:2">${matchArt(150)}</div>
<div class="label" style="width:104px;transform:rotate(7deg);background:#FCFBF6;border-color:#FFC421">${ph('aarav', 126)}</div></div>
<h1 style="font-size:64px;margin-top:10px">It’s a match</h1><p class="sub">You and Aarav both said yes. Pick a time.</p></div>
<div class="col" style="padding:16px 20px 28px;gap:10px;flex:1">
${[['Sat 26 Dec, 11:00 AM', 'Bloom Café, Koramangala', '12 min for you, 18 for Aarav'], ['Sun 27 Dec, 5:30 PM', 'Lantern Coffee, Koramangala', '15 min for you, 20 for Aarav']].map(([a, b, c], i) => `<button class="label" data-slot="${i}" aria-pressed="${st.slot === i}" style="text-align:left;padding:0;${st.slot === i ? 'background:#FFC421;border-color:#FFC421;color:#17227C' : 'color:#FCFBF6'}"><div class="row" style="padding:10px 14px">${I('cup', 30)}<span class="grow"><b class="disp" style="display:block;font-size:25px">${a}</b><span style="display:block;font-size:15px;font-weight:600">${b}</span><span style="display:block;font-size:13.5px">${c}</span></span>${st.slot === i ? I('check', 24, 3) : ''}</div></button>`).join('')}
<p class="sub" style="font-size:14px">Partner cafés with a fixed first-date menu, so there’s no surprise bill.</p>
<div class="grow"></div><button class="btn" data-sheet="pay" style="background:#FCFBF6;border-color:#FCFBF6">Book ${st.slot ? 'Sunday' : 'Saturday'}</button><button class="btn text">Neither works, suggest another day</button></div></div>` },

{ id: 'pay', g: 'The date', n: '15', t: 'Date pass', sheetOf: 'mutual', route: '/dates/:dateId/pay', to: ['dates', 'mutual'],
  note: 'The plan says men pay ₹399 and women are free at launch. The sheet shows Priya’s free booking; use the switch below to see what Aarav sees.', parts: ['Ticket', 'Refund rule', 'UPI choice'], r: () => '' },

{ id: 'dates', g: 'The date', n: '16', t: 'Dates tab', route: '/dates', to: ['chat', 'dateday', 'feedback', 'intros', 'events', 'you'],
  note: 'The next date is a café ticket with its actions on the stub.', parts: ['Date ticket', 'Safety row', 'Earlier dates'],
  r: () => `<div class="scroll"><div class="body">
<h1>Dates</h1>
<div class="label" style="margin-top:14px"><div class="in">
<div style="background:var(--sulphur);color:#17227C;padding:14px 16px;display:flex;justify-content:space-between;align-items:center"><div><p class="disp" style="font-size:44px">Sat 26 Dec</p><p style="font-weight:800;font-size:18px">11:00 AM</p></div>${I('cup', 64, 1.6)}</div>
<div class="row" style="padding:12px 14px;border-top:1px solid var(--frame)"><div style="width:56px;flex:none">${ph('aarav', 64)}</div><div><h3>Coffee with Aarav</h3><small>Bloom Café, 80 Feet Road, Koramangala</small></div></div>
<div style="display:grid;grid-template-columns:repeat(3,1fr);border-top:2px dashed var(--frame)">${[['Message', 'chat'], ['Directions', ''], ['Reschedule', '']].map(([l, g], i) => `<button ${g ? `data-go="${g}"` : ''} style="height:52px;border:0;${i ? 'border-left:1px solid var(--line);' : ''}background:transparent;font-weight:800">${l}</button>`).join('')}</div></div></div>
<button class="note" data-go="dateday" style="border:0;text-align:left;margin-top:12px;align-items:center;width:100%">${I('shield', 28)}<span class="grow"><b style="display:block">Set up date-day safety</b><small>Share the date with a friend</small></span>${chev}</button>
<h2 style="margin:22px 0 10px">Earlier</h2>
<div class="list"><button class="li" data-go="feedback"><div style="width:48px;flex:none">${ph(man(1), 56)}</div><div class="grow"><b>Rohan, 12 Dec</b><small>You both want to meet again</small></div><span style="font-weight:800;text-decoration:underline">Book again</span></button>
<div class="li"><div style="width:48px;flex:none;filter:grayscale(1)">${ph(man(3), 56)}</div><div class="grow"><b>Sameer, 5 Dec</b><small>Chat closed</small></div></div></div>
</div></div>${tabs('dates')}` },

{ id: 'chat', g: 'The date', n: '17', t: 'Chat', route: '/dates/:dateId/chat', to: ['dates', 'dateday'],
  note: 'Opens once the date is booked and closes a week after it. No read receipts. Type to try it.', parts: ['Date header', 'Messages', 'Safety reminder', 'Composer'],
  r: () => `<div class="col" style="position:absolute;inset:0">
<div class="row" style="padding:52px 16px 10px;border-bottom:2px solid var(--frame)"><button class="icon" data-go="dates" aria-label="Back">${I('back')}</button><div style="width:42px;flex:none">${ph('aarav', 46)}</div><div class="grow"><h3>Aarav</h3><small>Sat 11 AM at Bloom Café</small></div><button class="icon" data-go="dateday" aria-label="Date-day safety">${I('shield')}</button></div>
<div class="col" id="chatlog" style="flex:1;overflow:auto;padding:14px 16px;gap:8px">
<small style="text-align:center">Date booked. Chat stays open until a week after.</small>
${st.chat.map(([w, t]) => `<div style="align-self:${w === 'm' ? 'flex-end' : 'flex-start'};max-width:80%;flex:none;font-size:17px;line-height:1.35;padding:10px 14px;border:2px solid var(--frame);border-radius:10px;${w === 'm' ? 'background:var(--ink);color:var(--on-ink);border-bottom-right-radius:0' : 'background:var(--sheet);border-bottom-left-radius:0'}">${t.replace(/[&<>]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c]))}</div>`).join('')}
<div class="note" style="margin-top:6px;flex:none">${I('shield')}<p>Keep chatting here until you meet. Nobody from Mila will ever ask you for money or codes.</p></div></div>
<form class="row" id="chatform" style="padding:10px 14px 28px;border-top:2px solid var(--frame);gap:8px"><input type="text" id="msg" placeholder="Message Aarav" aria-label="Message" style="height:50px"><button class="icon" type="submit" aria-label="Send" style="width:50px;height:50px;background:var(--ink);color:var(--on-ink)">${I('send')}</button></form></div>` },

{ id: 'dateday', g: 'The date', n: '18', t: 'Date day safety', route: '/dates/:dateId/today', to: ['feedback', 'dates'],
  note: 'Calm on the day, with one large “All good” and help one tap away.', parts: ['Share toggle', 'Check-in', 'All good', 'Get help'],
  r: () => `<div class="pad night">${hdr('dates')}
<p style="font-weight:700;margin-top:14px">Today</p><h1 style="font-size:52px;margin-top:2px">Coffee with Aarav at 11:00</h1><p class="sub" style="margin-top:8px">Bloom Café, 80 Feet Road, Koramangala</p>
<div class="list" style="margin-top:20px"><div class="li"><div class="grow"><b>Sharing with Ananya</b><small>Ananya sees the café, the time and your check-ins</small></div>${sw('share', 'Share with Ananya')}</div>
<div class="li">${I('clock', 30)}<div class="grow"><b>Check-in at 11:45</b><small>No answer in 10 minutes and we call you, then Ananya</small></div></div></div>
<div class="grow"></div>
<button class="btn" data-go="feedback" style="min-height:88px;font-size:30px;background:#0C7248;border-color:#FCFBF6;color:#fff">${I('check', 32, 3)}All good</button>
<div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-top:10px"><button class="btn line">I’m leaving</button><button class="btn yes">Get help now</button></div>
<p class="sub" style="font-size:14px;text-align:center;margin-top:10px">Get help now calls 112 and alerts our safety team.</p></div>` },

{ id: 'feedback', g: 'The date', n: '19', t: 'Next-morning feedback', route: '/dates/:dateId/feedback', to: ['between', 'dates'],
  note: 'Three quick taps the morning after. A “No” to feeling safe goes to the safety team.', parts: ['Big answer', 'Two chip questions', 'Private comment'],
  r: () => { const q = (k, o) => `<div class="chips">${o.map((t, i) => `<button class="chip ${st.fb[k] === i ? 'on' : ''}" aria-pressed="${st.fb[k] === i}" data-fb="${k}:${i}" style="min-width:86px;justify-content:center">${t}</button>`).join('')}</div>`; return `<div class="pad">${hdr('dates')}
<h1 style="margin-top:12px">Would you meet Aarav again?</h1>
<div style="display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin-top:16px">${['No', 'Not sure', 'Yes'].map((o, i) => `<button class="btn ${st.fb.again === i ? (i === 2 ? 'yes' : '') : 'line'}" aria-pressed="${st.fb.again === i}" data-fb="again:${i}" style="min-height:64px">${o}</button>`).join('')}</div>
<h3 style="margin:20px 0 8px">Did Aarav match the profile?</h3>${q('match', ['Yes', 'Mostly', 'No'])}
<h3 style="margin:18px 0 8px">Did you feel safe?</h3>${q('safe', ['Yes', 'No'])}
<textarea rows="3" aria-label="Anything else" placeholder="Anything else? Only our team reads this." style="margin-top:18px"></textarea>
${st.fb.again === 2 ? `<div class="note" style="margin-top:12px">${I('match')}<p>If Aarav says yes too, we’ll offer a second date in one tap.</p></div>` : ''}
<div class="grow"></div><button class="btn" data-go="between" data-toast="Sent. That helps next week’s picks.">Send</button></div>`; } },

/* ================= Events ================= */
{ id: 'events', g: 'Events', n: '20', t: 'Events', route: '/events', to: ['event', 'intros', 'dates', 'you'],
  note: 'Each event is its own printed label with an emblem, so a run and a dinner look different at a glance.', parts: ['Filters', 'Event labels'],
  r: () => `<div class="scroll"><div class="body">
<h1>Events</h1><p class="sub" style="margin-top:2px">Verified people only, run by hosts we trust.</p>
<div class="chips" style="margin-top:12px;flex-wrap:nowrap">${['This week', 'Runs', 'Dinners', 'Mixers'].map((c, i) => `<button class="chip ${st.evf === i ? 'on' : ''}" aria-pressed="${st.evf === i}" data-evf="${i}">${c}</button>`).join('')}</div>
<div class="col" style="gap:12px;margin-top:14px">${[['Singles mixer, ages 26 to 34', 'Sat 26 Dec, 7 PM in Indiranagar', 'Saturday Social', '12 spots, women free', '#F59AB5', '#E9799B', 'people', 3], ['Sunday run and brunch', 'Sun 27 Dec, 6:30 AM at Cubbon Park', 'Lakeside Runners', '8 spots left', '#FFC421', '#F2A516', 'run', 1], ['Dinner for six strangers', 'Sat 2 Jan, 8 PM in Koramangala', 'Mila', 'Waitlist open', '#8FC7E8', '#5AA3D6', 'cup', 2]].filter(e => st.evf === 0 ? true : e[7] === st.evf).map(([a, b, h, s, c, r, ic]) => `<button class="bare" data-go="event" style="width:100%"><div class="label"><div class="in"><div style="height:104px;overflow:hidden">${emblem(ic, c, r)}</div><div style="padding:10px 14px;border-top:1px solid var(--frame)"><h2 style="font-size:25px">${a}</h2><small style="display:block">${b}</small><div class="row between" style="margin-top:4px"><small>Host: ${h}</small><b style="font-size:14px;white-space:nowrap">${s}</b></div></div></div></div></button>`).join('')}</div>
<small style="display:block;margin-top:10px">Event and host names are samples.</small></div></div>${tabs('events')}` },

{ id: 'event', g: 'Events', n: '21', t: 'Event detail', route: '/events/:eventId', to: ['picks', 'events'],
  note: 'Time, place, who is coming, balance of women and men, price and how after-event picks work.', parts: ['Cover label', 'Info rows', 'Balance bar', 'Reserve'],
  r: () => `<div class="scroll"><div class="body" style="padding-bottom:130px">
<button class="icon" data-go="events" aria-label="Back">${I('back')}</button>
<div class="label" style="margin-top:10px"><div class="in"><div style="height:150px;overflow:hidden">${emblem('run', '#FFC421', '#F2A516')}</div></div></div>
<h1 style="margin-top:14px">Sunday run and brunch for singles</h1><small>Hosted by Lakeside Runners</small>
<div class="list" style="margin-top:12px">${[['cal', 'Sun 27 Dec', '6:30 AM run, 8:00 AM brunch'], ['pin', 'Cubbon Park gate', 'Then Lantern Coffee for brunch'], ['people', 'Ages 26 to 34', '5 km at an easy pace']].map(([i, a, b]) => `<div class="li">${I(i, 26)}<div class="grow"><b>${a}</b><small>${b}</small></div></div>`).join('')}</div>
<div class="list" style="margin-top:12px;padding:14px"><div class="row between"><b>22 going, all verified</b><small>8 spots left</small></div><div style="display:flex;height:16px;border:2px solid var(--frame);border-radius:3px;margin-top:8px"><span style="width:36.6%;background:var(--flame)"></span><span style="width:36.6%;background:var(--sulphur)"></span></div><small style="display:block;margin-top:6px">11 women and 11 men so far.</small></div>
<div class="note" style="margin-top:12px">${I('match', 26)}<p>Afterwards, privately pick who you’d like to see again. Mutual picks become introductions.</p></div></div></div>
<div class="dock row" style="gap:16px"><div><p class="disp" style="font-size:32px">₹450</p><small>Brunch included</small></div><button class="btn" style="flex:1" data-go="picks" data-toast="Spot reserved. Your ticket is in Dates.">Reserve my spot</button></div>` },

{ id: 'picks', g: 'Events', n: '22', t: 'After-event picks', route: '/events/:eventId/picks', to: ['intros', 'event'],
  note: 'Tap who you’d like to see again. A pick shows only if it is mutual.', parts: ['Photo grid', 'Send with count'],
  r: () => `<div class="pad">${hdr('event')}
<h1 style="margin-top:10px">Who would you like to see again?</h1><p class="sub" style="margin-top:6px">They only find out if they picked you too. Open until 8 PM.</p>
<div style="display:grid;grid-template-columns:repeat(3,1fr);gap:9px;margin-top:14px">${MEN.map((n, i) => `<button class="bare" data-pick="${i}" aria-pressed="${st.picks.has(i)}" style="text-align:center"><div style="border:3px solid ${st.picks.has(i) ? 'var(--flame)' : 'transparent'};border-radius:8px;padding:2px">${ph(man(i), 100, st.picks.has(i) ? `<span style="position:absolute;right:4px;top:4px;width:30px;height:30px;border-radius:6px;background:#D9331C;color:#fff;display:grid;place-items:center">${I('match', 20, 2.4)}</span>` : '')}</div><b style="font-size:15px">${n}</b></button>`).join('')}</div>
<div class="grow"></div><button class="btn yes" data-go="intros" data-toast="Picks sent. We’ll tell you about mutual ones.">Send ${st.picks.size} pick${st.picks.size === 1 ? '' : 's'}</button></div>` },

/* ================= You and safety ================= */
{ id: 'you', g: 'You and safety', n: '23', t: 'You', route: '/you', to: ['builder', 'profile', 'musts', 'interview', 'privacy', 'report', 'intros', 'dates', 'events'],
  note: 'Your label as others see it, the pause switch, and settings.', parts: ['Own label', 'Pause switch', 'Settings list'],
  r: () => `<div class="scroll"><div class="body">
<div class="label row" style="gap:14px"><div style="width:96px;flex:none">${ph('priya', 112)}</div><div class="grow"><p class="name">Priya, 28</p><p style="color:var(--leaf);font-weight:800">Verified</p><small>4 of 6 photos, 3 of 3 prompts</small></div></div>
<div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-top:12px"><button class="btn line" data-go="builder">Edit profile</button><button class="btn line" data-go="profile">Preview</button></div>
<div class="list" style="margin-top:12px"><div class="li"><div class="grow"><b>${st.tg.pause ? 'Matching is on' : 'Matching is paused'}</b><small>Pause any time. Nobody is told.</small></div>${sw('pause', 'Matching')}</div></div>
<div class="list" style="margin-top:12px">${[['What matters to me', '3 musts, 3 nice-to-haves', 'musts'], ['My interview answers', 'Changes count from next week', 'interview'], ['Invites', '2 left, code MILA-K7Q2', ''], ['Notifications', 'Intros, dates and chat', ''], ['Privacy and your data', 'Download, delete, consents', 'privacy'], ['Help and safety', 'Tips, reports, contact us', 'report']].map(([a, b, g]) => `<button class="li" ${g ? `data-go="${g}"` : ''}><div class="grow"><b>${a}</b><small>${b}</small></div>${chev}</button>`).join('')}</div>
</div></div>${tabs('you')}` },

{ id: 'privacy', g: 'You and safety', n: '24', t: 'Privacy and your data', route: '/you/privacy', to: ['you'],
  note: 'Consents, export, a grievance contact and delete, in plain words.', parts: ['Switches', 'Data rows', 'Delete block'],
  r: () => `<div class="pad">${hdr('you')}<h1 style="margin-top:10px">Privacy and your data</h1>
<div class="list" style="margin-top:14px"><div class="li"><div class="grow"><b>Private photos</b><small>Blurred until you say yes</small></div>${sw('priv', 'Private photos')}</div><div class="li"><div class="grow"><b>Product analytics</b><small>Helps us fix things. Off by default.</small></div>${sw('ana', 'Product analytics')}</div><button class="li"><div class="grow"><b>Consents you’ve given</b><small>See or withdraw each one</small></div>${chev}</button></div>
<div class="list" style="margin-top:12px"><button class="li" data-toast="We’ll email your data file within 24 hours."><div class="grow"><b>Download my data</b><small>Emailed as a file within 24 hours</small></div>${chev}</button><button class="li"><div class="grow"><b>Grievance officer</b><small>Raise a complaint about your data</small></div>${chev}</button></div>
<div style="margin-top:12px;border:2px solid var(--flame);background:var(--rose-tint);border-radius:10px;padding:12px 14px"><h3>Delete my account</h3><p style="font-size:14.5px;line-height:1.35;margin:4px 0 10px">Your profile disappears at once. Everything is erased within 30 days, except payment records the law asks us to keep.</p><button class="btn yes" style="min-height:46px">Delete account</button></div>
<div class="grow"></div><small>If you don’t open Mila for 12 months, we erase your data and tell you 48 hours before.</small></div>` },

{ id: 'report', g: 'You and safety', n: '25', t: 'Report and block', sheetOf: 'profile', route: '/report?type=&id=', to: ['intros', 'profile'],
  note: 'From any profile, chat or date. The reported person never learns who reported.', parts: ['Reason list', 'Block checkbox', '112 line'], r: () => '' },

/* ================= Web ================= */
{ id: 'partner', g: 'Web: partner and staff', n: 'W1', t: 'Partner dashboard', web: 1, route: 'web /partner', to: [],
  note: 'For event hosts. Verified guest list, balance, check-in and earnings. No phone numbers or surnames.', parts: ['Side navigation', 'Figures strip', 'Guest list', 'Earnings'],
  r: () => `<div class="scr web"><aside class="side">${logo(32)}<span style="font-size:14px;margin-bottom:16px">Lakeside Runners, partner</span>${['Events', 'Members brought', 'Earnings', 'Invite links', 'Settings'].map((t, i) => `<a href="#" class="${i ? '' : 'on'}">${t}</a>`).join('')}</aside><div class="main">
<div class="row between" style="align-items:flex-end"><div><p>Sun 27 Dec at Cubbon Park, code RUN27</p><h1>Sunday run and brunch</h1></div><div class="row"><button class="b">Copy invite link</button><button class="b fill">Open check-in</button></div></div>
<div class="kpis">${[['22', 'going, all verified'], ['8', 'spots left'], ['4', 'checked in so far'], ['9', 'mutual picks last event']].map(([a, b]) => `<div><b>${a}</b>${b}</div>`).join('')}</div>
<div style="display:grid;grid-template-columns:2.1fr 1fr;gap:16px;flex:1;min-height:0">
<div class="box"><table><thead><tr><th>Member</th><th>Verification</th><th>RSVP</th><th>Check-in</th></tr></thead><tbody>${[['Priya S.', 'Verified', 'Going', 'Checked in'], ['Rohan K.', 'Verified', 'Going', 'Checked in'], ['Neha M.', 'ID pending', 'Waitlist', 'Not yet'], ['Karthik R.', 'Verified', 'Going', 'Not yet'], ['Ananya P.', 'Verified', 'Going', 'Checked in'], ['Vikram T.', 'Verified', 'Going', 'Not yet'], ['Sana I.', 'Verified', 'Going', 'Checked in'], ['Dev A.', 'Verified', 'Going', 'Not yet']].map(([a, b, c, d]) => `<tr><td><b>${a}</b></td><td style="font-weight:700;color:${b === 'Verified' ? 'var(--leaf)' : 'var(--flame-ink)'}">${b}</td><td>${c}</td><td>${d === 'Checked in' ? '<b>Checked in</b>' : d}</td></tr>`).join('')}</tbody></table></div>
<div class="col" style="gap:16px"><div class="box" style="padding:16px"><h3>Balance</h3><div style="display:flex;height:18px;border:2px solid var(--frame);border-radius:3px;margin:10px 0 6px"><span style="width:50%;background:var(--flame)"></span><span style="width:50%;background:var(--sulphur)"></span></div><div class="row between"><span>11 women</span><span>11 men</span></div><p class="note" style="margin-top:10px">Balanced events earn a ₹500 bonus.</p></div>
<div class="why" style="padding:18px"><p style="font-weight:700">Your share this month</p><p class="disp" style="font-size:54px">₹2,394</p><p>24 date passes from members you brought, at 25% for 6 months</p></div></div></div>
<small>Sample data. The host name is fictional.</small></div></div>` },

{ id: 'admin', g: 'Web: partner and staff', n: 'W2', t: 'Staff match review', web: 1, route: 'web /admin/matches', to: [],
  note: 'Staff approve, swap or hold each proposed pair before Thursday’s send.', parts: ['Queue counts', 'Figures strip', 'Pairs table', 'Alerts'],
  r: () => `<div class="scr web"><aside class="side">${logo(32)}<span style="font-size:14px;margin-bottom:16px">Staff, Bengaluru pool</span>${[['Match review', '118'], ['Safety queue', '2'], ['New profiles', '9'], ['Members', ''], ['Partners', ''], ['Numbers', '']].map(([t, c], i) => `<a href="#" class="${i ? '' : 'on'}"><span>${t}</span><span>${c}</span></a>`).join('')}</aside><div class="main">
<div class="row between" style="align-items:flex-end"><div><p>Run of Wed 23 Dec, 11 PM. Sends Thursday 8 PM.</p><h1>This week’s pairs</h1></div><div class="row"><button class="b">Run matching again</button><button class="b fill">Approve 118 and schedule</button></div></div>
<div class="kpis" style="grid-template-columns:repeat(5,1fr)">${[['412', 'in this week’s pool'], ['43%', 'women'], ['118', 'pairs proposed'], ['0.71', 'median score'], ['31', 'with no pair above 0.6']].map(([a, b]) => `<div><b>${a}</b>${b}</div>`).join('')}</div>
<div class="box"><table><thead><tr><th>Member A</th><th>Member B</th><th>Score</th><th>Why you two (draft)</th><th>Action</th></tr></thead><tbody>${[['Priya, 28', 'Designer, Indiranagar', 'Aarav, 29', 'Product designer, Indiranagar', '0.82', 'Both serious within two years, Sunday runners, both cook for family.'], ['Meera, 30', 'Lawyer, Jayanagar', 'Kabir, 31', 'Doctor, HSR Layout', '0.74', 'Both close to family, both want to stay in Bengaluru, both read before bed.'], ['Sana, 27', 'Analyst, Whitefield', 'Dev, 29', 'Engineer, Whitefield', '0.71', 'Ten minutes apart, both vegetarian, both wrote about weekend treks.'], ['Ananya, 32', 'Teacher, Malleshwaram', 'Rohan, 33', 'Founder, Hebbal', '0.63', 'Both want children soon. Outside her usual: older and in startups.'], ['Neha, 29', 'Doctor, BTM', 'Vikram, 30', 'Architect, Koramangala', '0.61', 'Both bake on Sundays. Close to the bar, worth a look.']].map(([a, aa, b, bb, s, w]) => `<tr><td><b>${a}</b><br><small>${aa}</small></td><td><b>${b}</b><br><small>${bb}</small></td><td><span class="disp" style="font-size:24px;padding:0 8px;border-radius:4px;${+s >= .7 ? '' : 'background:var(--sulphur);color:#17227C'}">${s}</span></td><td style="max-width:400px">${w}</td><td><div class="row" style="gap:6px"><button class="b fill">Approve</button><button class="b">Swap</button><button class="b">Hold</button></div></td></tr>`).join('')}</tbody></table></div>
<div style="display:grid;grid-template-columns:1fr 1fr;gap:16px"><div class="why"><strong>7 men</strong> have had no introduction for 3 weeks. 4 of them have a must that rules out 90% of the pool.</div><div style="border:2px solid var(--flame);background:var(--rose-tint);border-radius:8px;padding:14px 16px"><b>2 open reports</b> pause those members from this run. Review them in Safety.</div></div>
<small>Sample data.</small></div></div>` }
];
const byId = Object.fromEntries(S.map(s => [s.id, s]));

/* ---------- sheets ---------- */
const SH = {
  yes: () => `<div class="sheet" role="dialog" aria-label="Say yes to Aarav"><span class="grab"></span><div class="row between"><h2 style="font-size:36px">Say yes to Aarav</h2>${matchArt(58)}</div>
<div class="why"><b>You’re saying yes to: ${st.target}</b>${st.target === 'My ideal Sunday' ? 'A long run by Ulsoor Lake, then cooking for whoever turns up.' : ''}</div>
<textarea rows="3" maxlength="140" aria-label="Add a note">Ulsoor at 6 AM is my spot too. What do you cook for the crowd?</textarea><div class="row between" style="margin-top:-6px"><small>Aarav sees this with your yes</small><small>Up to 140</small></div>
<button class="btn yes" data-go="mutual" data-toast="Aarav said yes too.">${I('match', 22, 2.4)}Send yes</button><button class="btn text" data-close="1">Not yet</button></div>`,
  pass: () => `<div class="sheet" role="dialog" aria-label="Pass on Aarav"><span class="grab"></span><h2>What made it a pass?</h2><p class="sub">Only our team sees this. It shapes next week’s picks.</p>
<div class="chips">${['Not drawn to them', 'Too far', 'Different life plans', 'Values don’t match', 'Bad timing', 'Something felt off', 'I’d rather not say'].map((r, i) => `<button class="chip ${st.reason === i ? 'on' : ''}" aria-pressed="${st.reason === i}" data-reason="${i}">${r}</button>`).join('')}</div>
${st.reason === 5 ? '<button class="btn" data-sheet="report">Tell us what happened</button>' : '<button class="btn" data-go="between" data-toast="Passed. We’ll use that next week.">Pass on Aarav</button>'}<button class="btn text" data-close="1">Go back</button></div>`,
  pay: () => { const fee = st.payer ? '₹399' : 'Free'; return `<div class="sheet" role="dialog" aria-label="Date pass"><span class="grab"></span><h2>Confirm your date pass</h2>
<div class="label"><div class="in"><div class="col" style="gap:4px;padding:12px 14px"><h3>${st.payer ? 'Coffee with Priya' : 'Coffee with Aarav'}</h3><p>${st.slot ? 'Sun 27 Dec, 5:30 PM at Lantern Coffee' : 'Sat 26 Dec, 11 AM at Bloom Café'}</p></div><div class="row between" style="padding:10px 14px;border-top:2px dashed var(--frame)"><span>First-date menu for two</span><span class="disp" style="font-size:38px">${fee}</span></div></div></div>
<div class="note">${I('shield')}<p>${st.payer ? 'Full refund if Priya doesn’t show, or if either of you cancels more than 24 hours before.' : 'Women book free while we launch. Cancel more than 6 hours before if plans change.'}</p></div>
${st.payer ? `<h3>Pay with UPI</h3><div style="display:grid;grid-template-columns:repeat(3,1fr);gap:8px">${['GPay', 'PhonePe', 'Other UPI'].map((u, i) => `<button class="chip ${st.upi === i ? 'on' : ''}" style="justify-content:center" aria-pressed="${st.upi === i}" data-upi="${i}">${u}</button>`).join('')}</div>` : ''}
<button class="btn" data-go="dates" data-toast="Booked. Chat is open.">${st.payer ? 'Pay ₹399 and book' : 'Book the date'}</button>${st.payer ? '<small style="text-align:center">Payments by Razorpay. GST invoice by email.</small>' : ''}</div>`; },
  report: () => `<div class="sheet" role="dialog" aria-label="Report Aarav"><span class="grab"></span><h2>Report Aarav</h2><p class="sub" style="font-size:15px">Aarav won’t know it was you. We pause the account while our team looks, usually within 24 hours.</p>
<div class="list">${['Fake profile or not who they said', 'Asked for money or codes', 'Rude or harassing messages', 'Made me feel unsafe on the date', 'Under 21', 'Something else'].map((r, i) => `<button class="li" style="min-height:46px;padding:8px 14px" aria-pressed="${st.report === i}" data-rep="${i}"><span class="grow" style="font-weight:${st.report === i ? 800 : 500}">${r}</span><span style="width:22px;height:22px;border-radius:50%;border:${st.report === i ? '7px solid var(--flame)' : '2px solid var(--line)'};flex:none"></span></button>`).join('')}</div>
<label class="row" style="font-weight:700"><input type="checkbox" ${st.block ? 'checked' : ''} data-block="1" style="width:22px;height:22px;accent-color:#D9331C">Also block Aarav</label>
<button class="btn yes" data-go="intros" data-toast="Report sent. Thank you for telling us.">Send report</button><small style="text-align:center">In danger now? Call 112.</small></div>`
};
