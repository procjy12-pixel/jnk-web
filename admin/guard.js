/* 클릭재킹 막기 (2026-11-28)
   GitHub Pages 는 응답 헤더(X-Frame-Options · CSP frame-ancestors)를 못 붙이고,
   meta 태그의 frame-ancestors 는 브라우저가 무시합니다. 그래서 스크립트로 막습니다.
   index.html 머리의 <style id="antiClickjack"> 가 화면 전체를 숨겨 두고,
   이 창이 맨 위 창일 때만 그 숨김을 걷습니다. 남의 페이지 안(iframe)에 들어가 있으면
   계속 숨긴 채로 맨 위 창을 이 주소로 옮기려 합니다. 스크립트가 막힌 iframe 이면 화면은 끝까지 비어 있습니다. */
(function () {
  if (window.self === window.top) {
    var s = document.getElementById('antiClickjack');
    if (s && s.parentNode) s.parentNode.removeChild(s);
  } else {
    try { window.top.location = window.self.location.href; } catch (e) { /* 다른 출처면 막힙니다. 숨긴 채로 둡니다 */ }
  }
})();
