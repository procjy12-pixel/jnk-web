/* J&K 어드민 화면 스크립트 — 2026-11-28 index.html 안에서 꺼내 왔습니다.
   CSP 에서 인라인 스크립트를 막기(script-src 'self') 위해서입니다. 내용은 그대로입니다. */
/* 정적 페이지라 서버에 물어볼 수 없습니다.
   대신 같은 도메인 파일을 직접 받아 보고 상태를 판정합니다.
   숫자를 지어내지 않고 '재서 나온 값'만 씁니다. */
(function () {
  var $ = function (id) { return document.getElementById(id); };
  var ready = function (fn) {
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', fn);
    else fn();
  };

  function probe(path, el, label) {
    fetch(path, { cache: 'no-store' })
      .then(function (r) { $(el).textContent = r.ok ? '정상' : r.status; })
      .catch(function () { $(el).textContent = '실패'; });
  }
  probe('/sitemap.xml', 'hSitemap');
  probe('/robots.txt', 'hRobots');
  probe('/', 'hHome');
  $('hHttps').textContent = location.protocol === 'https:' ? '정상' : '아님';

  /* sitemap 의 URL 수를 실제로 세어 표시 */
  fetch('/sitemap.xml', { cache: 'no-store' }).then(function (r) { return r.text(); })
    .then(function (x) {
      var n = (x.match(/<loc>/g) || []).length;
      if (n) $('kpiPages').innerHTML = n + '<small>페이지</small>';
    }).catch(function () {});

  /* 사이트 전체를 한 번 훑으면서 이미지 수와 계측 삽입 여부를 같이 셉니다.
     따로 두 번 돌면 느리기만 하고 얻는 게 같습니다. (몇 초 걸립니다) */
  fetch('/sitemap.xml', { cache: 'no-store' }).then(function (r) { return r.text(); })
    .then(function (x) {
      var urls = (x.match(/<loc>([^<]*)<\/loc>/g) || [])
        .map(function (s) { return s.replace(/<\/?loc>/g, ''); });
      var total = 0, wired = 0, done = 0, miss = [];
      urls.forEach(function (u) {
        fetch(u, { cache: 'no-store' }).then(function (r) { return r.text(); })
          .then(function (h) {
            total += (h.match(/<img\b/g) || []).length;
            if (h.indexOf('/assets/js/track.js') > -1) wired++;
            else miss.push(u.replace(location.origin, '') || '/');
          })
          .catch(function () {})
          .then(function () {
            if (++done !== urls.length) return;
            $('kpiImages').innerHTML = total + '<small>장</small>';
            $('kpiWired').innerHTML = wired + '<small>/ ' + urls.length + '</small>';
            if (wired < urls.length) {
              $('kpiWired').parentNode.classList.add('kpi__i--off');
              $('kpiWired').title = '빠진 페이지: ' + miss.join(', ');
            }
          });
      });
    }).catch(function () {});

  /* 마지막 배포 — 홈의 Last-Modified 헤더를 봅니다 */
  fetch('/', { method: 'HEAD', cache: 'no-store' }).then(function (r) {
    var lm = r.headers.get('last-modified');
    if (!lm) { $('kpiBuild').textContent = '알 수 없음'; return; }
    var d = new Date(lm);
    $('kpiBuild').innerHTML = (d.getMonth() + 1) + '/' + d.getDate() +
      '<small>' + String(d.getHours()).padStart(2, '0') + ':' +
      String(d.getMinutes()).padStart(2, '0') + '</small>';
  }).catch(function () { $('kpiBuild').textContent = '알 수 없음'; });

  /* 집계 도구 판정 — 번호는 count.js 안에 있으므로 그 파일을 직접 읽습니다.
     페이지 HTML 만 보고 '설치됨' 이라고 하면 번호가 비어 있어도 설치됐다고
     나옵니다. 그건 거짓말이라 실제 값을 봅니다. */
  Promise.all([
    fetch('/assets/js/count.js', { cache: 'no-store' }).then(function (r) { return r.text(); }),
    fetch('/assets/js/site.js',  { cache: 'no-store' }).then(function (r) { return r.text(); })
  ]).then(function (both) {
      var js = both[0] + '\n' + both[1];
      var na = (js.match(/const NAVER\s*=\s*'([^']*)'/) || [])[1] || '';
      var ga = (js.match(/const GA4\s*=\s*'([^']*)'/) || [])[1] || '';

      if (na) { $('sNa').textContent = na; $('sNa').className = 'lnk__s s-on'; }
      if (ga) { $('sGa').textContent = ga; $('sGa').className = 'lnk__s s-on'; }

      var sheet = (js.match(/const SHEET\s*=\s*'([^']*)'/) || [])[1];
      if (sheet) { $('sSheet').textContent = '연결됨'; $('sSheet').className = 'lnk__s s-on'; }

      /* 2026-10-04: 방문 수는 이제 우리 워커가 직접 센다.
         네이버·GA 는 켜져 있으면 보조로 쓰는 것이라 여기서는 상태만 보여 준다. */
    }).catch(function () {});

  /* ── 문의 원장 ────────────────────────────────────────────────
     폼 → 클라우드플레어 워커 → KV. 넥소와 같은 구조다.
     비밀번호 없이는 워커가 아무것도 돌려주지 않는다 — 고객 연락처가 들어 있기 때문이다. */
  (function () {
    var API  = 'https://jnk-inquiry.chlwodud2770.workers.dev';
    var LIST = API + '/list?limit=100';
    var SEEN = API + '/seen';
    /* 토큰은 sessionStorage 에만 둡니다 — 창을 닫으면 사라집니다.
       localStorage 에 두면 공용 컴퓨터에서 다음 사람이 그대로 들어옵니다. */
    var SAVED = 'jnk_admin_tok';
    function 토큰() { try { return sessionStorage.getItem(SAVED) || ''; } catch (e) { return ''; } }
    function 토큰저장(v) { try { v ? sessionStorage.setItem(SAVED, v) : sessionStorage.removeItem(SAVED); } catch (e) {} }

    function 잠그기(말) {
      토큰저장('');
      // 화면만 덮으면 개발자도구로 걷어내는 순간 표가 그대로 보입니다. 내용을 지웁니다.
      var box = document.getElementById('inqBox'); if (box) box.innerHTML = '';
      var kpi = document.getElementById('kpiInq'); if (kpi) { kpi.textContent = '—'; kpi.style.color = ''; }
      var im = document.getElementById('inqMsg'); if (im) im.textContent = '';
      document.title = '운영 대시보드 | 제이앤케이';
      var g = document.getElementById('gate');
      if (g) { g.style.display = 'grid'; }
      var m = document.getElementById('gMsg');
      if (m) m.textContent = 말 || '';
      var pw = document.getElementById('gPw'); if (pw) pw.value = '';
    }

    function 로그인() {
      var id = document.getElementById('gId').value.trim();
      var pw = document.getElementById('gPw').value;
      var msg = document.getElementById('gMsg');
      var btn = document.getElementById('gGo');
      if (!id || !pw) { msg.textContent = '아이디와 비밀번호를 넣어 주세요'; return; }
      btn.disabled = true; msg.textContent = '확인 중…';
      fetch(API + '/login', {
        method: 'POST', headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ id: id, pw: pw }),
      }).then(function (r) { return r.json().catch(function () { return null; }); })
        .then(function (j) {
          btn.disabled = false;
          document.getElementById('gPw').value = '';
          if (j && j.ok && j.token) {
            토큰저장(j.token);
            document.getElementById('gate').style.display = 'none';
            msg.textContent = '';
            불러오기(); 통계불러오기();
            return;
          }
          if (j && j.why === 'locked') {
            msg.textContent = '시도가 많아 ' + (j.분 || 15) + '분 동안 잠겼습니다';
          } else if (j && j.why === 'not-configured') {
            msg.textContent = '서버에 로그인 설정이 없습니다';
          } else {
            // 아이디가 틀렸는지 비번이 틀렸는지 구분해 주지 않습니다
            msg.textContent = '맞지 않습니다'
              + (j && typeof j.남은시도 === 'number' ? ' · ' + j.남은시도 + '번 남았습니다' : '');
          }
        })
        .catch(function () { btn.disabled = false; msg.textContent = '서버에 연결하지 못했습니다'; });
    }
    // 홑따옴표도 바꿉니다 — 속성을 '…' 로 감싸는 곳이 생겨도 깨지지 않게 (2026-11-28)
    var esc = function (s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); };
    /* 알림 결과 — 11-21 부터 메일은 끄고 문자로 알립니다. 새 문의는 '문자' 칸, 옛 문의는 '메일' 칸을 봅니다.
       '메일' 칸은 폼이 정하던 값이라 11-28 부터 워커가 받지 않습니다. */
    var 알림 = function (x) { return x.문자 || (x.메일 ? '메일 ' + x.메일 : '-'); };
    var 알림됨 = function (x) { return x.문자 === '성공' || (!x.문자 && x.메일 === '성공'); };


    function 그리기(j) {
      var items = j.items || [];
      var 미확인 = j.미확인 || 0;
      $('kpiInq').innerHTML = 미확인 + '<small>건</small>';
      $('kpiInq').style.color = 미확인 ? 'var(--red)' : '';
      document.title = (미확인 ? '(' + 미확인 + ') ' : '') + '운영 대시보드 | 제이앤케이';
      var 최근 = items.filter(function (x) { return (Date.now() - Date.parse(x.at)) < 7 * 864e5; }).length;
      var 실패 = items.filter(function (x) { return !알림됨(x); }).length;
      $('inqMsg').innerHTML = (미확인 ? '<b style="color:var(--red)">처리 안 한 문의 ' + 미확인 + '건</b> · ' : '전부 처리했습니다 · ') +
        '최근 7일 ' + 최근 + '건' + (실패 ? ' · <b style="color:var(--red)">알림 안 간 것 ' + 실패 + '건</b>' : '');
      if (!items.length) { $('inqBox').innerHTML = '<p class="sm" style="color:var(--tx-3)">아직 들어온 문의가 없습니다.</p>'; return; }
      var h = '<div style="overflow-x:auto"><table class="inqT" style="width:100%;border-collapse:collapse;font-size:13.5px">' +
        '<tr style="text-align:left;color:var(--tx-3)">' +
        ['', '접수', '브랜드', '담당자', '연락처', '품목 · 수량', '내용', '알림', '유입'].map(function (x) {
          return '<th style="padding:8px 10px;border-bottom:1px solid var(--line);white-space:nowrap">' + x + '</th>'; }).join('') + '</tr>';
      items.forEach(function (x) {
        var d = new Date(x.at);
        var 때 = (d.getMonth() + 1) + '/' + d.getDate() + ' ' + String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0');
        h += '<tr style="border-bottom:1px solid var(--line)' + (x.확인 ? ';opacity:.45' : '') + '">' +
          '<td style="padding:9px 10px;white-space:nowrap">' +
            '<button class="btn btn--sm" data-id="' + esc(x.id) + '" data-on="' + (x.확인 ? '1' : '0') + '" ' +
            'style="padding:4px 10px;font-size:12px' + (x.확인 ? '' : ';border-color:var(--red);color:var(--red)') + '">' +
            (x.확인 ? '되돌리기' : '확인') + '</button></td>' +
          '<td data-l="접수" style="padding:9px 10px;white-space:nowrap;color:var(--tx-3)">' + 때 + '</td>' +
          '<td data-l="브랜드" style="padding:9px 10px">' + esc(x.브랜드) + '</td>' +
          '<td data-l="담당자" style="padding:9px 10px;white-space:nowrap">' + esc(x.담당자) + '</td>' +
          '<td data-l="연락처" style="padding:9px 10px;white-space:nowrap"><a href="tel:' + esc(x.연락처).replace(/[^0-9+]/g, '') + '">' + esc(x.연락처) + '</a>' +
            (x.이메일 ? '<br><a href="mailto:' + esc(x.이메일) + '" style="color:var(--tx-3)">' + esc(x.이메일) + '</a>' : '') + '</td>' +
          '<td data-l="품목 · 수량" style="padding:9px 10px">' + esc(x.품목) + (x.수량 ? '<br><span style="color:var(--tx-3)">' + esc(x.수량) + '</span>' : '') + '</td>' +
          '<td data-l="내용" style="padding:9px 10px;min-width:260px;max-width:420px;white-space:pre-wrap;word-break:keep-all;line-height:1.55">' +
            esc(x.내용).slice(0, 1200) + (x.내용 && x.내용.length > 1200 ? ' …' : '') + '</td>' +
          '<td data-l="알림" style="padding:9px 10px;white-space:nowrap;color:' + (알림됨(x) ? 'var(--tx-3)' : 'var(--red)') + '">' + esc(알림(x)) + '</td>' +
          '<td data-l="유입" style="padding:9px 10px;color:var(--tx-3);max-width:150px;word-break:break-all">' + esc(x.유입).slice(0, 60) + '</td>' +
          '</tr>';
      });
      $('inqBox').innerHTML = h + '</table></div>';
      // 확인 단추 — 문의를 지우지 않고 표시만 바꿉니다
      [].forEach.call($('inqBox').querySelectorAll('button[data-id]'), function (b) {
        b.addEventListener('click', function () {
          b.disabled = true; b.textContent = '…';
          fetch(SEEN, {
            method: 'POST',
            headers: { 'content-type': 'application/json', 'authorization': 'Bearer ' + 토큰() },
            body: JSON.stringify({ id: b.getAttribute('data-id'), 확인: b.getAttribute('data-on') !== '1' }),
          }).then(function (r) { return r.json(); })
            .then(function (k) { if (k && k.ok) 불러오기(); else { b.disabled = false; b.textContent = '실패'; } })
            .catch(function () { b.disabled = false; b.textContent = '실패'; });
        });
      });
    }

    function 불러오기() {
      var tk = 토큰();
      if (!tk) { 잠그기(''); return; }
      $('inqMsg').textContent = '불러오는 중…';
      fetch(LIST, { headers: { 'authorization': 'Bearer ' + tk } })
        .then(function (r) { return r.json().catch(function () { return null; })
          .then(function (j) { return { s: r.status, j: j }; }); })
        .then(function (o) {
          if (o.s === 401) { 잠그기('로그인이 만료됐습니다. 다시 들어와 주세요.'); return; }
          if (!o.j || o.j.ok !== true) { $('inqMsg').textContent = '불러오지 못했습니다'; return; }
          그리기(o.j);
        })
        .catch(function () { $('inqMsg').textContent = '원장에 연결하지 못했습니다'; });
    }

    /* ── 방문 통계 ─────────────────────────────────────────────
       넥소 어드민의 통계 화면을 옮겼다. 숫자의 뜻이 같아야 두 사이트를 같은 눈으로 본다. */
    var STATS = API + '/stats';
    var 기간 = 7;

    var 이름표 = {
      '/': '홈', '/items/': '제작 품목', '/guide/': '가이드', '/about/': '회사소개',
      '/small-batch/': '다품종 소량생산', '/group/': '단체복', '/musinsa/': '무신사 입점',
      '/blog/': '블로그', '/group/tshirt/': '단체티', '/group/uniform/': '단체 유니폼',
      '/group/print/': '프린팅·자수', '/group/goods/': '단체 굿즈', '/group/family/': '가족티',
      '/items/tshirt/': '티셔츠', '/items/hoodie/': '후드', '/items/sweatshirt/': '맨투맨',
      '/items/shirt/': '셔츠', '/items/knit/': '니트', '/items/outer/': '아우터', '/items/varsity/': '과잠',
      '/guide/fabric/': '원단 고르는 법', '/guide/tech-pack/': '작업지시서', '/guide/brand-launch/': '브랜드 런칭',
      '/blog/church-tshirt/': '글 · 교회 티셔츠', '/blog/varsity-jacket/': '글 · 야구점퍼',
      '/blog/long-sleeve/': '글 · 면과 폴리', '/blog/print-tee/': '글 · 프린팅 비교', '/blog/jeans/': '글 · 청바지',
    };
    function 쪽이름(p) { return 이름표[p] || 이름표[p.replace(/index\.html$/, '')] || p; }
    function 시간(s) { return !s ? '0초' : (s < 60 ? s + '초' : Math.floor(s / 60) + '분 ' + (s % 60) + '초'); }
    var 요일 = ['일', '월', '화', '수', '목', '금', '토'];

    function 막대표(쌍, 단위, 흐리게) {
      // 2026-11-28: 문자열 안에 줄바꿈이 들어가 있어 이 스크립트 전체가 문법 오류로 안 돌았습니다(로그인 불가). 한 줄로 고쳤습니다
      if (!쌍.length) return '<p class="sempty">아직 쌓인 게 없습니다.<br class="sb">' +
        '방문이 들어오면 여기 나옵니다.</p>';
      var max = 쌍[0][1];
      var 합 = 쌍.reduce(function (s, e) { return s + e[1]; }, 0);
      return '<table class="btbl"><tbody>' + 쌍.map(function (e) {
        var pct = 합 ? Math.round(e[1] / 합 * 100) : 0;
        return '<tr><td class="nm">' + esc(e[0]) + '</td><td><div class="pbar' + (흐리게 ? ' pbar--alt' : '') +
          '"><i style="width:' + (max ? Math.round(e[1] / max * 100) : 0) + '%"></i></div></td>' +
          '<td class="num">' + e[1].toLocaleString() + 단위 + ' · ' + pct + '%</td></tr>';
      }).join('') + '</tbody></table>';
    }

    function 날짜별경로(byDate, 경로순, 오늘) {
      var list = byDate || [];
      if (!list.some(function (d) { return d.src && Object.keys(d.src).length; }))
        return '<p class="sempty">아직 쌓인 게 없습니다.</p>';
      var TOP = 6;
      var cols = 경로순.slice(0, TOP).map(function (e) { return e[0]; });
      var 기타있음 = 경로순.length > TOP;
      var rows = list.slice().reverse().map(function (d) {
        var src = d.src || {};
        var cells = cols.map(function (c) { return src[c] || 0; });
        var etc = 0;
        Object.keys(src).forEach(function (k) { if (cols.indexOf(k) < 0) etc += src[k]; });
        return { d: d, cells: cells, etc: etc, sum: cells.reduce(function (a, b) { return a + b; }, 0) + etc };
      });
      var max = 1;
      rows.forEach(function (r) { r.cells.concat(기타있음 ? [r.etc] : []).forEach(function (v) { if (v > max) max = v; }); });
      function 칸(v, r, 이름, 날) {
        if (!v) return '<td class="zero">–</td>';
        var a = (0.08 + 0.40 * v / max).toFixed(3);
        return '<td style="background:rgba(255,20,20,' + a + ')" title="' + esc(날 + ' · ' + 이름 + ' ' + v + '명 · 그날의 ' + Math.round(v / (r.sum || 1) * 100) + '%') + '">' + v.toLocaleString() + '</td>';
      }
      var head = '<thead><tr><th>날짜</th>' + cols.map(function (c) { return '<th>' + esc(c) + '</th>'; }).join('') +
        (기타있음 ? '<th>기타</th>' : '') + '<th>합계</th></tr></thead>';
      var body = rows.map(function (r) {
        var 날 = r.d.date.slice(5).replace('-', '/') + '(' + 요일[new Date(r.d.date + 'T00:00:00Z').getUTCDay()] + ')';
        var 오늘인가 = r.d.date === 오늘;
        return '<tr' + (오늘인가 ? ' class="today"' : '') + '><td>' + 날 + (오늘인가 ? '<em>오늘</em>' : '') + '</td>' +
          r.cells.map(function (v, i) { return 칸(v, r, cols[i], 날); }).join('') +
          (기타있음 ? 칸(r.etc, r, '기타', 날) : '') +
          '<td>' + (r.sum ? r.sum.toLocaleString() : '–') + '</td></tr>';
      }).join('');
      var 합 = cols.map(function (c, i) { return rows.reduce(function (a, r) { return a + r.cells[i]; }, 0); });
      var 기타합 = rows.reduce(function (a, r) { return a + r.etc; }, 0);
      var 전체 = rows.reduce(function (a, r) { return a + r.sum; }, 0);
      var foot = '<tfoot><tr><td>기간 합계</td>' + 합.map(function (v) { return '<td>' + v.toLocaleString() + '</td>'; }).join('') +
        (기타있음 ? '<td>' + 기타합.toLocaleString() + '</td>' : '') + '<td>' + 전체.toLocaleString() + '</td></tr></tfoot>';
      var 범례 = '<div class="dleg">적음<i style="background:rgba(255,20,20,.10)"></i><i style="background:rgba(255,20,20,.20)"></i>' +
        '<i style="background:rgba(255,20,20,.33)"></i><i style="background:rgba(255,20,20,.46)"></i>많음' +
        '<span>칸이 진할수록 그 경로로 들어온 사람이 많았다는 뜻입니다</span></div>';
      return 범례 + '<div class="dwrap"><table class="dtbl">' + head + '<tbody>' + body + '</tbody>' + foot + '</table></div>';
    }

    function 통계불러오기() {
      var tk = 토큰(); if (!tk) return;
      var 안내 = $('statHint');
      안내.textContent = '불러오는 중…';
      fetch(STATS + '?days=' + 기간, { headers: { authorization: 'Bearer ' + tk } })
        .then(function (r) { return r.json().catch(function () { return null; })
          .then(function (j) { return { s: r.status, j: j }; }); })
        .then(function (o) {
          if (o.s === 401) { 잠그기('로그인이 만료됐습니다. 다시 들어와 주세요.'); return; }
          if (!o.j || !o.j.ok) { 안내.textContent = '통계를 불러오지 못했습니다'; return; }
          var s = o.j;
          안내.textContent = s.from + ' ~ ' + s.to + ' · ' + s.ms + 'ms' + (s.catchingUp ? ' · 집계 이어받는 중…' : '');
          if (s.catchingUp) {
            통계불러오기._n = (통계불러오기._n || 0) + 1;
            if (통계불러오기._n < 30) { setTimeout(통계불러오기, 700); } else { 통계불러오기._n = 0; }
          } else { 통계불러오기._n = 0; }

          var T = s.totals;
          var 전환 = T.uv ? ((T.callers + T.quoters) / T.uv * 100).toFixed(1) : '0.0';
          $('kToday').innerHTML = s.today.uv.toLocaleString() + '<small>명</small>';
          $('kUv').innerHTML = T.uv.toLocaleString() + '<small>명</small>';
          $('kPv').innerHTML = T.pv.toLocaleString() + '<small>회</small>';
          $('kTel').innerHTML = T.tel.toLocaleString() + '<small>회 · ' + T.callers + '명</small>';
          $('kQt').innerHTML = T.qt.toLocaleString() + '<small>건</small>';
          $('kConv').innerHTML = 전환 + '<small>%</small>';
          $('kDwell').innerHTML = 시간(T.avgDwellSec);

          var maxUv = Math.max.apply(null, s.byDate.map(function (d) { return d.uv; }).concat([1]));
          var 간격 = s.byDate.length > 40 ? 7 : (s.byDate.length > 10 ? 3 : 1);
          $('chartDaily').innerHTML = s.byDate.map(function (d, i) {
            return '<div class="col" title="' + d.date + ' · 방문자 ' + d.uv + '명 · 페이지뷰 ' + d.pv + '회">' +
              (d.uv ? '<b>' + d.uv + '</b>' : '') +
              '<div class="colbar" style="height:' + Math.max(2, Math.round(d.uv / maxUv * 110)) + 'px"></div>' +
              '<span>' + (i % 간격 === 0 ? d.date.slice(5).replace('-', '/') : '') + '</span></div>';
          }).join('');

          var 경로 = Object.entries(s.sources).sort(function (a, b) { return b[1] - a[1]; });
          $('tblSources').innerHTML = 막대표(경로, '명');
          $('tblDaily').innerHTML = 날짜별경로(s.byDate, 경로, s.to);

          var 랜딩 = Object.entries(s.landings).sort(function (a, b) { return b[1] - a[1]; }).slice(0, 10)
            .map(function (e) { return [쪽이름(e[0]), e[1]]; });
          $('tblLandings').innerHTML = 막대표(랜딩, '명');

          var 최고 = s.paths.reduce(function (a, b) { return (b.dwTotal > (a ? a.dwTotal : -1)) ? b : a; }, null);
          $('tblPaths').innerHTML = s.paths.length
            ? '<table class="stbl"><thead><tr><th>페이지</th><th style="text-align:right">조회</th>' +
              '<th style="text-align:right">평균 체류</th><th style="text-align:right">전화</th><th style="text-align:right">견적</th></tr></thead><tbody>' +
              s.paths.slice(0, 14).map(function (x) {
                var 왕 = 최고 && x.path === 최고.path && x.dwTotal > 0;
                return '<tr' + (왕 ? ' class="best"' : '') + '><td>' + (왕 ? '🏆 ' : '') + esc(쪽이름(x.path)) + '</td>' +
                  '<td class="n">' + x.pv.toLocaleString() + '</td><td class="n">' + 시간(x.avgDwellSec) + '</td>' +
                  '<td class="n">' + x.tel + '</td><td class="n">' + x.qt + '</td></tr>';
              }).join('') + '</tbody></table>'
            : '<p class="sempty">아직 쌓인 게 없습니다.</p>';

          $('tblDevices').innerHTML = 막대표(
            Object.entries(s.devices).sort(function (a, b) { return b[1] - a[1]; }), '명', true);
        })
        .catch(function () { 안내.textContent = '통계 서버에 연결하지 못했습니다'; });
    }

    ready(function () {
      var 가림막 = document.getElementById('gate');
      if (토큰()) { 가림막.style.display = 'none'; 불러오기(); 통계불러오기(); }
      document.getElementById('gGo').addEventListener('click', 로그인);
      ['gId', 'gPw'].forEach(function (id) {
        document.getElementById(id).addEventListener('keydown', function (e) { if (e.key === 'Enter') 로그인(); });
      });
      document.getElementById('gOut').addEventListener('click', function () { 잠그기('로그아웃했습니다.'); });
      $('inqLoad').addEventListener('click', function () { 불러오기(); 통계불러오기(); });
      [].forEach.call(document.querySelectorAll('#rng button'), function (b) {
        b.addEventListener('click', function () {
          [].forEach.call(document.querySelectorAll('#rng button'), function (x) { x.classList.remove('on'); });
          b.classList.add('on'); 기간 = Number(b.dataset.days); 통계불러오기();
        });
      });
      // 어드민에 들어온 브라우저는 통계에서 뺀다
      try { localStorage.setItem('jnk_notrack', '1'); } catch (e) {}
      setInterval(function () { if (토큰() && !document.hidden) 불러오기(); }, 300000);
      // 옛 방식으로 브라우저에 남아 있던 열쇠는 지웁니다
      try { localStorage.removeItem('jnk_admin_key'); } catch (e) {}
    });
  })();

  /* 내 방문 빼기 — track.js 가 보는 스위치(jnk_notrack)를 직접 켜고 끕니다.
     어드민에 들어오면 자동으로 켜지므로 평소엔 손댈 일이 없습니다. */
  ready(function () {
    var btn = $('optBtn'), now = $('optNow');
    function 빼는중() { try { return !!localStorage.getItem('jnk_notrack'); } catch (e) { return false; } }
    function paint() {
      var on = 빼는중();
      btn.textContent = on ? '내 방문 다시 세기' : '이 브라우저 방문 빼기';
      now.textContent = on ? '지금: 빼는 중' : '지금: 세는 중';
    }
    btn.addEventListener('click', function () {
      try { 빼는중() ? localStorage.removeItem('jnk_notrack') : localStorage.setItem('jnk_notrack', '1'); } catch (e) {}
      paint();
    });
    paint();
  });

})();
