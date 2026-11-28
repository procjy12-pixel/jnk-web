/* ==========================================================================
   J&K — 스크롤 구동 엔진
   의존성 없음.

   역할을 둘로 나눕니다. 하나가 죽어도 페이지가 망가지지 않게 하기 위해서입니다.

   ① 내용이 보이느냐 (리빌 · 카운트업)  → IntersectionObserver
      rAF 가 멈추는 곳(백그라운드 탭 · 헤드리스 렌더 · 숨겨진 임베드)에서도 돕니다.
      여기가 실패하면 본문이 통째로 안 보이므로, 가장 튼튼한 수단을 씁니다.

   ② 스크롤 연출 (히어로 페이드 · 패럴랙스 · 스티키 씬) → rAF + scroll 이벤트
      순수 장식입니다. 안 돌아도 ①이 끝낸 페이지는 멀쩡히 읽힙니다.
      위치는 getBoundingClientRect() 로 잽니다. window.scrollY 는 바깥 컨테이너가
      스크롤되는 환경에서 0 으로 고정되기 때문에 쓰지 않습니다.
   ========================================================================== */
(() => {
  'use strict';

  /* ══════════════════════════════════════════════════════════
     견적 문의 수신 설정

     FormSubmit — 가입도 서버도 필요 없습니다. 이 주소로 POST 하면
     RECEIVER 메일함으로 문의가 들어옵니다.

     ★ 첫 사용 전 딱 한 번:
       사이트에서 견적 문의를 아무 내용으로 한 번 보내면
       RECEIVER 메일함으로 활성화 확인 메일이 옵니다.
       그 링크를 눌러야 이후 문의가 들어오기 시작합니다.

     받는 주소를 바꾸려면 RECEIVER 만 고치면 됩니다.
     끄고 싶으면 ENDPOINT 를 빈 문자열로 두세요 — 메일 앱 열기로 되돌아갑니다.
     ══════════════════════════════════════════════════════════ */
  // ⚠️ 주소를 바꾸면 FormSubmit 활성화 메일이 새 주소로 다시 옵니다. 눌러야 들어옵니다.
  // 2026-09-24 대표님: "J&K 문의는 모두 info 이 메일로만." 한 곳으로만 보냅니다.
  // 2026-10-04: 사이트에서 메일 주소를 전부 뺐습니다. 고객이 메일로 바로 쓰지 못하게 하고
  // 문의는 폼 한 길로만 받습니다. 이 주소는 받는 쪽일 뿐 화면에 나오지 않습니다.
  const RECEIVER = 'info@frameofframe.com';      // 폼 문의가 도착하는 곳
  /* 2026-11-21 대표님: "문의 메일은 안뜨게 · 견적 문의 보내기 누르면 솔라피 통해서 나한테 문자오게"
     메일 발송을 껐습니다. 접수는 원장(워커)이 받고, 워커가 대표님 폰으로 문자를 보냅니다.
     다시 켜려면 아래를 'https://formsubmit.co/ajax/' + RECEIVER 로 되돌리면 됩니다. */
  const ENDPOINT = '';
  // 메일을 한 곳에만 걸어 두면 그 한 곳이 막히는 날 문의가 통째로 사라집니다.
  // 그 위험은 아래 원장이 받습니다 — 메일과 별개로 한 건씩 남으니 메일이 새도 기록은 남습니다.

  /* ── 문의 원장 (클라우드플레어 워커 + KV) ──────────────────
     메일은 놓치면 끝입니다. 스팸함에 들어가거나 담당자가 못 보면
     그 문의는 사라지고, 사라진 줄도 모릅니다.

     2026-09-23: "문의가 안 온다"를 확인하는 데 한 시간이 걸렸습니다.
     남는 기록이 없으면 문의가 없었던 건지 사라진 건지 가릴 수가 없습니다.
     그래서 메일과 별개로 한 건씩 원장에 남깁니다. 어드민에서 봅니다.
     토큰은 이 파일에 그대로 들어가므로 진짜 비밀이 아닙니다 — 스캐너를 거르는 용도입니다. */
  const LEDGER = 'https://jnk-inquiry.chlwodud2770.workers.dev/submit';
  const LEDGER_TOKEN = 'jnk-quote-2026';
  /* 2026-11-28 보안 보강: 페이지를 연 뒤 몇 ms 만에 보냈는지(elapsed)와 숨은 칸(hp)을 같이 보냅니다.
     워커는 3초 안에 보낸 것 · 숨은 칸이 채워진 것을 봇으로 보고 조용히 버립니다. */
  const 열린시각 = Date.now();

  const html   = document.documentElement;
  const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const $  = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
  const nf = new Intl.NumberFormat('ko-KR');

  /* ── 정적 폴백 ───────────────────────────────────────────── */
  function bailOut() {
    html.classList.remove('js-anim');
    html.classList.add('fx-off');
    // 영상은 첫 프레임에서 멈춥니다. 포스터가 그대로 보입니다.
    const v = document.getElementById('heroVid');
    if (v) { try { v.pause(); v.removeAttribute('autoplay'); } catch (e) {} }
    $$('[data-rv], .drawline, .tl__i').forEach((el) => el.classList.add('is-in'));
    $$('.scene__step').forEach((s) => s.classList.add('is-on'));
    $$('[data-count]').forEach((el) => { el.textContent = nf.format(Number(el.dataset.count)); });
    pending = [];
    counters.forEach((c) => { c.run = true; });
  }

  /* ── 대상 수집 ───────────────────────────────────────────── */
  const nav     = $('#nav');
  const heroArt = $('#heroArt');
  const hero    = $('.hero');
  const scene   = $('#scene');
  const sceneBg = $('#sceneBg');
  const steps   = $$('.scene__step');
  const progs   = $$('.scene__prog span');
  const plx     = $$('[data-plx]');

  // 처리하면서 목록에서 빼기 때문에, 다 끝나면 프레임당 할 일이 0이 됩니다
  let pending  = $$('[data-rv], .drawline, .tl__i');
  let counters = $$('[data-count]').map((el) => ({ el, to: Number(el.dataset.count), run: false }));
  counters.forEach((c) => { if (Number.isFinite(c.to)) c.el.textContent = '0'; });

  // bailOut 이 pending/counters 를 건드리므로 선언이 끝난 뒤에 호출합니다
  if (reduce) bailOut();

  /* ── ① 리빌 · 카운트업 — IntersectionObserver ────────────── */
  if (!reduce && 'IntersectionObserver' in window) {
    const ioRv = new IntersectionObserver((es) => {
      es.forEach((e) => {
        if (!e.isIntersecting) return;
        e.target.classList.add('is-in');
        ioRv.unobserve(e.target);
        pending = pending.filter((el) => el !== e.target);
      });
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.06 });
    pending.forEach((el) => ioRv.observe(el));

    const ioCnt = new IntersectionObserver((es) => {
      es.forEach((e) => {
        if (!e.isIntersecting) return;
        ioCnt.unobserve(e.target);
        const c = counters.find((x) => x.el === e.target);
        if (c && !c.run) count(c);
      });
    }, { threshold: 0.4 });
    counters.forEach((c) => { if (Number.isFinite(c.to)) ioCnt.observe(c.el); });

    // 씬 단계 — 화면 한가운데를 지나는 표식으로 넘깁니다.
    // rAF 가 멈춘 환경에서도 2·3단계가 안 보이는 사태를 막습니다.
    const cues = $$('.scene__cues i');
    if (cues.length) {
      const ioCue = new IntersectionObserver((es) => {
        es.forEach((e) => {
          if (!e.isIntersecting) return;
          setStep(cues.indexOf(e.target));
        });
      }, { rootMargin: '-50% 0px -50% 0px', threshold: 0 });
      cues.forEach((c) => ioCue.observe(c));
    }
  }

  /* ── 고정 CTA 바 ──────────────────────────────────────────────
     기본값은 CSS 에서 '보임'입니다. 여기서는 숨기기만 합니다.
     그래야 이 스크립트가 죽어도 바는 남아 문의 경로가 사라지지 않습니다.

     숨기는 경우는 두 가지뿐입니다 — 히어로나 견적폼이 화면에 있을 때.
     같은 버튼이 화면에 이미 있는데 바까지 뜨면 가리기만 합니다.

     IntersectionObserver 를 쓰는 이유는 리빌과 같습니다: 백그라운드 탭이나
     헤드리스에서 rAF 가 멈춰도 이건 계속 돕니다. */
  const cbar = document.getElementById('cbar');
  if (cbar && 'IntersectionObserver' in window) {
    const near = new Set();
    const zones = [document.querySelector('.hero'), document.getElementById('quote')].filter(Boolean);
    if (zones.length) {
      const ioBar = new IntersectionObserver((es) => {
        es.forEach((e) => (e.isIntersecting ? near.add(e.target) : near.delete(e.target)));
        cbar.classList.toggle('is-off', near.size > 0);
      }, { threshold: 0 });
      zones.forEach((z) => ioBar.observe(z));
    }
  }

  let lastStep = -1;
  function setStep(i) {
    if (i < 0 || i === lastStep) return;
    lastStep = i;
    steps.forEach((s, n) => s.classList.toggle('is-on', n === i));
    progs.forEach((s, n) => s.classList.toggle('on', n <= i));
  }
  let lastTop  = NaN;   // 변화 감지용 — 프레임당 rect 1회만 읽고 안 움직였으면 통째로 건너뜁니다
  let frames   = 0;     // 루프가 실제로 도는지. "안 움직임"은 고장이 아닙니다 — 안 도는 게 고장입니다

  function count(c) {
    c.run = true;
    const dur = 1300, t0 = performance.now();
    const tick = (now) => {
      const p = clamp((now - t0) / dur, 0, 1);
      const k = p === 1 ? 1 : 1 - Math.pow(2, -10 * p);   // easeOutExpo
      c.el.textContent = nf.format(Math.round(c.to * k));
      if (p < 1) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  }

  function frame() {
    requestAnimationFrame(frame);
    frames++;
    if (html.classList.contains('fx-off') && pending.length === 0) {
      // 정적 모드에서도 헤더 배경만은 갱신합니다
      const t = document.body.getBoundingClientRect().top;
      if (t !== lastTop) { lastTop = t; nav.classList.toggle('is-stuck', t < -24); }
      return;
    }

    const bodyTop = document.body.getBoundingClientRect().top;
    if (bodyTop === lastTop) return;          // 아무것도 안 움직였으면 끝
    lastTop = bodyTop;

    const vh = window.innerHeight || html.clientHeight;
    if (!vh) return;

    // 헤더
    nav.classList.toggle('is-stuck', bodyTop < -24);

    // 진입 리빌 — 요소 윗변이 화면 아래에서 8% 이상 올라오면 등장.
    // bottom 은 보지 않습니다. #앵커로 중간에 진입했을 때 위쪽 요소가
    // 영원히 안 보이는 상태로 남기 때문입니다.
    if (pending.length) {
      const line = vh * 0.92;
      pending = pending.filter((el) => {
        if (el.getBoundingClientRect().top < line) { el.classList.add('is-in'); return false; }
        return true;
      });
    }

    // 숫자 카운트업
    for (const c of counters) {
      if (c.run || !Number.isFinite(c.to)) continue;
      const r = c.el.getBoundingClientRect();
      if (r.top < vh * 0.86 && r.bottom > 0) count(c);
    }

    if (reduce || html.classList.contains('fx-off')) return;

    // 히어로 — 스크롤에 따라 아트가 밀려 올라가며 사라집니다
    if (hero && heroArt) {
      const p = clamp(-hero.getBoundingClientRect().top / vh, 0, 1);
      heroArt.style.transform = `translate3d(0, ${p * 16}%, 0) scale(${1 + p * 0.1})`;
      heroArt.style.opacity = String(1 - p * 0.75);
    }

    // 패럴랙스
    for (const el of plx) {
      const r = el.getBoundingClientRect();
      if (r.bottom < -240 || r.top > vh + 240) continue;
      const off = (r.top + r.height / 2 - vh / 2) / vh;      // -1 ~ 1
      el.style.transform = `translate3d(0, ${off * (Number(el.dataset.plx) || 0.08) * 100}px, 0) scale(1.12)`;
    }

    // 스티키 씬 — 진행도로 배경을 줌하고 문구를 3단계로 넘깁니다
    if (scene && steps.length) {
      const r = scene.getBoundingClientRect();
      const total = scene.offsetHeight - vh;
      if (total > 0) {
        const p = clamp(-r.top / total, 0, 1);
        if (sceneBg) sceneBg.style.transform = `translate3d(0, ${(p - 0.5) * 8}%, 0) scale(${1.08 + p * 0.14})`;
        setStep(clamp(Math.floor(p * steps.length * 0.98), 0, steps.length - 1));
      }
    }
  }

  /* 히어로 영상 — 보이지 않을 때는 돌리지 않습니다 (배터리·발열) */
  const heroVid = document.getElementById('heroVid');
  if (heroVid && !reduce) {
    const play = () => { const r = heroVid.play(); if (r && r.catch) r.catch(() => {}); };
    play();
    document.addEventListener('visibilitychange', () => (document.hidden ? heroVid.pause() : play()));
    if ('IntersectionObserver' in window) {
      new IntersectionObserver((es) => es.forEach((e) => (e.isIntersecting ? play() : heroVid.pause())),
        { threshold: 0.01 }).observe(heroVid);
    }
  }

  if (steps.length) steps[0].classList.add('is-on');
  requestAnimationFrame(frame);

  /* scroll 이벤트로도 한 번 더 두드립니다. rAF 가 멈춘 환경에서는 이쪽이,
     scroll 이 안 오는 환경에서는 rAF 가 받쳐 줍니다. */
  addEventListener('scroll', () => { lastTop = NaN; frame(); }, { passive: true });
  addEventListener('resize', () => { lastTop = NaN; frame(); }, { passive: true });

  /* 감시견 — "화면 안에 들어와 있는데도 등장하지 못한 요소"가 있을 때만 포기합니다.
     아직 스크롤을 안 한 것(첫 화면에 대상이 없음)은 고장이 아니고,
     백그라운드 탭이라 rAF 가 멈춘 것도 고장이 아닙니다. */
  function watchdog() {
    if (document.hidden || html.classList.contains('fx-off')) return;
    const vh = window.innerHeight || html.clientHeight;
    if (!vh) { bailOut(); return; }
    const onScreen = $$('[data-rv]').filter((el) => {
      const r = el.getBoundingClientRect();
      return r.top < vh * 0.92 && r.bottom > 0;
    });
    if (!onScreen.length) return;                                  // 판단할 근거가 없음
    if (onScreen.some((el) => el.classList.contains('is-in'))) return;  // 정상 동작 중
    bailOut();
  }
  setTimeout(watchdog, 2500);
  setTimeout(watchdog, 6000);
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden) setTimeout(watchdog, 1200);
  });

  /* ── 견적 폼 ─────────────────────────────────────────────── */
  const form    = $('#quoteForm');
  const done    = $('#done');
  const doneBox = $('#doneBox');
  const errEl   = $('#formErr');

  /* 밀린 문의 재전송은 폼이 없는 페이지에서도 돌립니다.
     전송에 실패한 손님이 다음에 어느 페이지로 들어올지 모릅니다. */
  setTimeout(밀린것보내기, 3000);

  if (!form) return;

  const val = (id) => ($(id)?.value || '').trim();
  const checked = (name) => $$(`input[name="${name}"]:checked`).map((i) => i.value);

  /* ── 수량: 바(슬라이더) + 숫자 칸 ────────────────────────────
     2026-10-13 대표님: "진짜 본인들이 만들어야하는 사이즈 입력하게 해. 바 만들어서 스크롤하게."
     전에는 구간(200~499장)을 고르게 했습니다. 문의 메일에 구간만 찍혀서 실제로 몇 장인지 알 수 없었습니다.
     이제 실제 수량을 받습니다. 한 스타일 500장부터입니다.
     2026-11-21 대표님: 단체티·단체복은 하지 않는다. 한 스타일 500장 이상 브랜드만 받는다(11-21 정정: 합계가 아니라 스타일별 500장).
     바닥이 500장이 되면서 '국내와 비용이 비슷한 구간'(300~499)은 없어졌습니다.

     눈금은 구간마다 걸음이 다릅니다. 문의 대부분이 1,000장 아래라 그쪽을 촘촘하게 뒀습니다.
     바 한 칸으로 못 맞추는 수량(320장, 12,000장)은 숫자 칸에 직접 적습니다.

     수량을 정하면 그 구간의 사실을 그 자리에서 말해 줍니다.
     눈금 수가 바뀌면 index.html 의 range max(= 눈금 수 - 1)와 .amt__ticks 의 --x 도 같이 고쳐야 합니다. */
  const 최소 = 500;
  const 눈금 = [];
  for (let v = 500; v < 1000; v += 25) 눈금.push(v);      //  500~ 975  25장씩
  for (let v = 1000; v < 3000; v += 100) 눈금.push(v);    // 1000~2900 100장씩
  for (let v = 3000; v <= 10000; v += 500) 눈금.push(v);  // 3000~10000 500장씩

  const 수량칸 = $('#fQty');
  const 수량바 = $('#fQtyBar');
  const 수량띠 = $('#qtyBand');
  const 수량메모 = $('#qtyNote');
  const 기본메모 = 수량메모 ? 수량메모.innerHTML : '';
  const 기본띠 = 수량띠 ? 수량띠.textContent : '';
  const 눈금글 = $$('.amt__ticks span');
  const 눈금시작 = [500, 1000, 3000, 10000];

  const 수량 = () => {
    const n = parseInt((수량칸 ? 수량칸.value : '').replace(/[^\d]/g, ''), 10);
    return Number.isFinite(n) ? n : 0;
  };
  const 수량글 = () => (수량() ? nf.format(수량()) + '장' : '');

  // [띠 모양, 띠 글자, 메모 모양, 메모]
  function 구간(n) {
    if (!n) return ['', 기본띠, '', 기본메모];
    if (n < 최소) return ['is-on', '500장부터 받습니다', 'is-on',
      '<b>한 스타일 500장</b>부터 받습니다.'];
    if (n < 1000) return ['is-up', '운임 포함 20~30% 낮아집니다', 'is-up',
      '운임까지 포함해 <b>국내 생산보다 20~30% 낮아집니다.</b> 사양에 따라 폭은 달라집니다.'];
    if (n < 3000) return ['is-up', '국내 납품 업체 중 최저가 수준', 'is-up',
      '<b>국내 납품 업체 중 최저가 수준</b>입니다.'];
    return ['is-up', '대량 · 최저가 수준', 'is-up',
      '4개국 라인으로 나눠 태웁니다. <b>국내 납품 업체 중 최저가 수준</b>입니다.'];
  }

  function 수량그리기() {
    if (!수량칸 || !수량바) return;
    const n = 수량();
    // 숫자 칸 너비 — 글자 수만큼. 고정 폭이면 '500' 옆이 휑하고 '12,000' 은 잘립니다
    const 글 = 수량칸.value || 수량칸.placeholder || '0';
    const 쉼표 = (글.match(/,/g) || []).length;
    수량칸.style.width = Math.max(2.2, (글.length - 쉼표) * 0.95 + 쉼표 * 0.4 + 0.3) + 'ch';

    // 바 위치 — 그 수량을 넘지 않는 가장 가까운 눈금
    let i = 0;
    if (n >= 최소) { while (i < 눈금.length - 1 && 눈금[i + 1] <= n) i++; }
    수량바.value = String(i);
    수량바.style.setProperty('--r', n >= 최소 ? (i / (눈금.length - 1)).toFixed(4) : '0');
    수량바.setAttribute('aria-valuetext', n ? nf.format(n) + '장' : '아직 안 정함');

    const [띠꼴, 띠글, 메모꼴, 메모] = 구간(n);
    if (수량띠) { 수량띠.className = 'amt__band' + (띠꼴 ? ' ' + 띠꼴 : ''); 수량띠.textContent = 띠글; }
    if (수량메모) { 수량메모.className = 'qty__note' + (메모꼴 ? ' ' + 메모꼴 : ''); 수량메모.innerHTML = 메모; }

    let 켤 = -1;
    if (n >= 최소) 눈금시작.forEach((v, k) => { if (n >= v) 켤 = k; });
    눈금글.forEach((el, k) => el.classList.toggle('is-on', k === 켤));
  }

  if (수량칸 && 수량바) {
    const 바에서 = () => { 수량칸.value = nf.format(눈금[Number(수량바.value)] || 최소); 수량그리기(); };
    수량바.addEventListener('input', 바에서);
    // 맨 왼쪽(500장)에 둔 채로 누르기만 하면 값이 안 바뀌어 input 이 안 옵니다. 그 경우에도 500장으로 받습니다
    수량바.addEventListener('click', () => { if (!수량()) 바에서(); });
    수량바.addEventListener('keyup', (e) => { if (!수량() && /^(Arrow|Home|End|Page)/.test(e.key)) 바에서(); });

    수량칸.addEventListener('input', () => {
      const 숫자 = 수량칸.value.replace(/[^\d]/g, '').replace(/^0+/, '').slice(0, 7);
      수량칸.value = 숫자 ? nf.format(Number(숫자)) : '';
      수량그리기();
    });
    수량그리기();
  }

  function shake(el) {
    if (!el || reduce) return;
    el.animate(
      [{ transform: 'translateX(0)' }, { transform: 'translateX(-7px)' },
       { transform: 'translateX(6px)' }, { transform: 'translateX(0)' }],
      { duration: 320, easing: 'ease-in-out' }
    );
  }

  function compose() {
    const L = [];
    L.push('[ J&K 견적 요청 ]');
    L.push('');
    L.push(`품목      ${checked('type').join(', ')}`);
    L.push(`수량      ${수량글()}`);
    L.push(`희망 출고  ${checked('when')[0] || '미기재'}`);
    L.push('');
    L.push(`브랜드    ${val('#fBrand')}`);
    if (val('#fSite')) L.push(`판매 채널  ${val('#fSite')}`);
    L.push(`담당자    ${val('#fName')}`);
    L.push(`연락처    ${전화꼴(val('#fTel'))}`);
    L.push(`이메일    ${val('#fMail') || '-'}`);
    const memo = 내용글();
    if (memo) { L.push(''); L.push('내용'); L.push(memo); }
    L.push('');
    L.push('— jnkcorp.co.kr 견적 문의 폼');
    return L.join('\n');
  }

  const smooth = () => (reduce ? 'auto' : 'smooth');

  /* 서버로 보냅니다. 실패하면 메일 앱 열기로 되돌아가므로 문의가 사라지지 않습니다. */
  /* 메일과 시트가 같은 내용을 써야 하므로 한 곳에서 만듭니다.
     따로 만들면 한쪽만 고쳐 놓고 왜 값이 다른지 찾게 됩니다. */
  /* 2026-10-13 대표님: "메일이 이따구라서 보기 힘들어."
     전에는 칸마다 한 줄씩 적고 맨 밑에 같은 내용을 '요약' 으로 한 번 더 붙였습니다. 메일이 두 배로 길었습니다.
     - 같은 내용을 두 번 보내지 않습니다 ('요약' 은 손님 화면의 완료 상자에만 씁니다)
     - 안 적은 칸(이메일·내용)은 줄을 만들지 않습니다
     - 무엇을 몇 장 만드는지부터 보이게 순서를 바꿨고, 제목에도 품목과 수량을 넣습니다
     - 전화번호는 010-0000-0000 꼴로 맞춥니다. 메일 앱에서 눌러 걸기 쉽습니다 */
  function 전화꼴(t) {
    const d = t.replace(/[^\d]/g, '');
    if (/^01\d{8,9}$/.test(d)) return d.replace(/^(\d{3})(\d{3,4})(\d{4})$/, '$1-$2-$3');
    if (/^02\d{7,8}$/.test(d)) return d.replace(/^(02)(\d{3,4})(\d{4})$/, '$1-$2-$3');
    if (/^0\d{9,10}$/.test(d)) return d.replace(/^(\d{3})(\d{3,4})(\d{4})$/, '$1-$2-$3');
    return t;
  }

  /* 진행 방식 · 판매 채널은 워커 원장에 따로 칸이 없습니다(받는 칸이 정해져 있음).
     그래서 '내용' 맨 앞에 붙여 보냅니다. 메일과 원장 어느 쪽에서 봐도 같이 보입니다. */
  function 내용글() {
    const 줄 = [];
    const how = checked('how')[0];
    if (how) 줄.push(`[진행] ${how}`);
    if (val('#fSite')) 줄.push(`[판매 채널] ${val('#fSite')}`);
    if (val('#fMemo')) { if (줄.length) 줄.push(''); 줄.push(val('#fMemo')); }
    return 줄.join('\n');
  }

  function buildPayload() {
    const 품목 = checked('type');
    const 제목품목 = 품목.length > 2 ? `${품목.slice(0, 2).join(', ')} 외 ${품목.length - 2}` : 품목.join(', ');
    const p = {
      _subject: `[견적문의] ${val('#fBrand') || val('#fName')} · ${제목품목} · ${수량글()}`,
      _template: 'table',
      _captcha: 'false',
      '브랜드': val('#fBrand'),
      '품목': 품목.join(', '),
      '수량': 수량글(),
      '희망 출고': checked('when')[0] || '미기재',
      '담당자': val('#fName'),
      '연락처': 전화꼴(val('#fTel')),
    };
    if (val('#fMail')) { p['이메일'] = val('#fMail'); p._replyto = val('#fMail'); }
    if (내용글()) p['내용'] = 내용글();
    return p;
  }

  async function sendTo(to, payload) {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), 12000);
    try {
      const res = await fetch('https://formsubmit.co/ajax/' + to, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
        body: JSON.stringify(payload),
        signal: ctl.signal
      });
      if (!res.ok) return false;
      // 주의: FormSubmit 은 실패해도 HTTP 200 을 돌려주고 본문에 success:"false" 를 담습니다.
      // 상태 코드로 판단하면 실패를 접수 완료로 표시하게 됩니다.
      const j = await res.json().catch(() => null);
      return !!j && String(j.success) === 'true';
    } catch {
      return false;                     // 오프라인·차단·타임아웃
    } finally {
      clearTimeout(timer);
    }
  }

  /* 두 주소로 동시에 보내고, 하나라도 성공하면 접수로 봅니다.
     순서대로 보내면 앞의 것이 12초 버티는 동안 손님이 기다립니다. */
  async function send(payload) {
    if (!ENDPOINT) return false;
    return sendTo(RECEIVER, payload);
  }

  /* 원장에 한 건 남깁니다. 실패해도 접수 결과를 바꾸지 않습니다 —
     기록이 안 됐다고 손님에게 "실패했다" 고 할 일은 아니니까요. */
  const 밀린칸 = 'jnk_ledger_queue';

  /* 'mailed' 는 더 보내지 않습니다 — 워커가 폼이 정한 값을 믿지 않습니다 (2026-11-28) */
  function 봉투(payload) {
    const hp = document.getElementById('fHp');
    return Object.assign({}, payload, {
      token: LEDGER_TOKEN,
      elapsed: Date.now() - 열린시각,
      hp: hp ? hp.value : '',
      ref: document.referrer || '(직접)',
      page: location.pathname
    });
  }

  /* 워커에 한 건 밀어 넣습니다.
     keepalive 를 켜 둡니다 — 손님이 '보내기' 누르자마자 창을 닫아도 요청은 끝까지 갑니다.
     (그게 없으면 브라우저가 페이지와 함께 요청을 죽입니다. 문의가 사라지는 흔한 경로입니다) */
  async function 밀기(봉, ms = 8000) {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), ms);
    try {
      const res = await fetch(LEDGER, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(봉),
        signal: ctl.signal,
        keepalive: true
      });
      const j = await res.json().catch(() => null);
      if (j && j.ok === true) return true;
      // 형식이 틀려 거절된 것(400 · 403 · 413)은 다시 보내도 똑같이 거절됩니다. 쟁이지 않고 버립니다.
      // 429(한 시간 5건 초과)와 서버 오류(5xx)는 나중에 다시 보냅니다.
      if (res.status >= 400 && res.status < 500 && res.status !== 429) return 'drop';
      return false;
    } catch {
      return false;
    } finally {
      clearTimeout(timer);
    }
  }

  function 쟁이기(봉) {
    try {
      const q = JSON.parse(localStorage.getItem(밀린칸) || '[]');
      q.push(봉);
      localStorage.setItem(밀린칸, JSON.stringify(q.slice(-20)));
    } catch (e) {}
  }

  /* 워커가 잠깐 죽어 있었으면 브라우저에 쟁여 뒀다가 다음에 들어올 때 올려 보냅니다.
     이 손님이 다시 안 들어오면 못 살립니다 — 그래서 메일과 원장을 둘 다 겁니다. */
  async function 밀린것보내기() {
    let q;
    try { q = JSON.parse(localStorage.getItem(밀린칸) || '[]'); } catch (e) { return; }
    if (!q.length) return;
    const 남은 = [];
    for (const 봉 of q) {
      const 됨 = await 밀기(봉, 6000);
      if (됨 === false) 남은.push(봉);
    }
    try { localStorage.setItem(밀린칸, JSON.stringify(남은)); } catch (e) {}
  }

  async function logLedger(payload) {
    if (!LEDGER) return false;
    const 봉 = 봉투(payload);
    const 됨 = await 밀기(봉);
    if (됨 === false) 쟁이기(봉);        // 지금 못 넣었으면 버리지 않고 쟁여 둡니다
    return 됨 === true;
  }


  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    errEl.textContent = '';

    if (!checked('type').length) {
      errEl.textContent = '품목 유형을 하나 이상 골라주세요.';
      shake($('#pickType')); $('#pickType').scrollIntoView({ block: 'center', behavior: smooth() });
      return;
    }
    if (!수량()) {
      errEl.textContent = '수량을 정해 주세요. 바를 움직이거나 숫자를 적으시면 됩니다.';
      shake($('#pickQty')); $('#pickQty').scrollIntoView({ block: 'center', behavior: smooth() });
      return;
    }
    if (수량() < 최소) {
      errEl.textContent = '한 스타일 500장부터 받습니다.';
      shake($('#pickQty')); $('#pickQty').scrollIntoView({ block: 'center', behavior: smooth() });
      return;
    }
    // 브랜드 전용이라 브랜드명(회사명)은 비워 둘 수 없습니다 (2026-11-21)
    if (!val('#fBrand')) {
      errEl.textContent = '브랜드명 또는 회사명을 적어주세요. 브랜드가 판매할 옷만 받습니다.';
      shake($('#fBrand').closest('.two'));
      $('#fBrand').focus();
      return;
    }
    if (!val('#fName') || !val('#fTel')) {
      errEl.textContent = '담당자 성함과 연락처를 적어주세요.';
      shake($('#fName').closest('.two'));
      (!val('#fName') ? $('#fName') : $('#fTel')).focus();
      return;
    }
    // 워커와 같은 기준으로 미리 봅니다. 여기서 안 걸러지면 워커가 거절해 "전송 실패" 로 빠집니다 (2026-11-28)
    const 전화숫자 = val('#fTel').replace(/\D/g, '');
    if (!/^[\d\s+\-().]{8,20}$/.test(val('#fTel')) || !(/^0\d{8,10}$/.test(전화숫자) || /^82\d{8,11}$/.test(전화숫자))) {
      errEl.textContent = '연락처를 숫자로 적어주세요. 예) 010-1234-5678';
      shake($('#fTel').closest('.two')); $('#fTel').focus();
      return;
    }
    if (val('#fMail') && !/^[^\s@<>"']{1,64}@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/.test(val('#fMail'))) {
      errEl.textContent = '이메일 주소를 다시 확인해 주세요. 비워 두셔도 됩니다.';
      shake($('#fMail').closest('.two')); $('#fMail').focus();
      return;
    }
    if (수량() > 9999999) {
      errEl.textContent = '수량을 다시 확인해 주세요.';
      shake($('#pickQty'));
      return;
    }

    const body = compose();
    doneBox.textContent = body;

    const btn = form.querySelector('button[type="submit"]');
    const label = btn.textContent;
    btn.disabled = true;
    btn.textContent = '보내는 중…';

    const payload = buildPayload();
    const ok = await send(payload);

    // 기록은 메일 결과와 함께 남깁니다. 메일이 실패해도 원장에 남았으면
    // 문의는 우리 손에 있습니다. 둘 다 실패했을 때만 손님에게 되돌아갑니다.
    const logged = await logLedger(payload);

    btn.disabled = false;
    btn.textContent = label;

    /* 접수됐다고 말할 수 있는 조건 — 둘 중 하나만 성공해도 됩니다.
       메일이 실패해도 시트에 들어갔으면 앱스스크립트가 대신 알림을 보냅니다.
       그러니 그 경우도 '전달됨' 이 맞습니다.
       둘 다 실패했을 때만 손님에게 전화를 부탁합니다. */
    const 접수 = ok || logged;

    $('#doneTitle').textContent = 접수 ? '문의가 접수됐습니다' : '견적 요청서가 준비됐습니다';
    $('#doneLede').textContent  = 접수
      ? '담당자가 확인하는 대로 회신드립니다. 아래는 보내신 내용입니다.'
      : '지금 전송이 되지 않았습니다. 아래 내용을 복사해 전화로 알려 주시면 바로 받겠습니다.';
    $('#doneBadge').textContent = 접수 ? 'SENT' : 'READY';
    // 전송이 실패해도 메일 주소를 띄우지 않습니다. 전화 한 길로만 안내합니다. (2026-10-04)
    const 전화 = $('#doneCall');
    if (전화) 전화.classList.toggle('btn--red', !접수);

    form.style.display = 'none';
    done.classList.add('is-on');
    done.scrollIntoView({ block: 'start', behavior: smooth() });

    // 실제로 접수된 건만 목표 달성으로 셉니다. count.js 가 받습니다.
    // 전송이 실패해 메일 안내로 넘어간 경우는 세지 않습니다 — 문의가 온 게 아니니까요.
    if (접수) document.dispatchEvent(new CustomEvent('jnk:quote'));
  });

  $('#doneCopy')?.addEventListener('click', async (e) => {
    const btn = e.currentTarget;
    const text = doneBox.textContent;
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      // 클립보드 권한이 없는 환경(비-HTTPS 등) 대비
      const ta = document.createElement('textarea');
      ta.value = text; ta.style.position = 'fixed'; ta.style.opacity = '0';
      document.body.appendChild(ta); ta.select();
      try { document.execCommand('copy'); } catch { /* 여기까지 실패하면 사용자가 직접 선택합니다 */ }
      ta.remove();
    }
    const old = btn.textContent;
    btn.textContent = '복사했습니다';
    setTimeout(() => { btn.textContent = old; }, 1800);
  });

  $('#doneBack')?.addEventListener('click', () => {
    done.classList.remove('is-on');
    form.style.display = '';
    form.scrollIntoView({ block: 'start', behavior: smooth() });
  });
})();
