import 'security_check.dart';

/// 페이지 아래쪽에 붙은 고정(position: fixed) 버튼 지키기.
///
/// 웹뷰는 하단 바 바로 위에서 끝나지만, 일부 PC판 페이지는 크롬의 '레이아웃 뷰포트'가
/// 실제로 보이는 웹뷰보다 길게 잡혀(넓은 페이지를 한눈에 맞춘 축소 보기 등)
/// 오른쪽 아래 위/아래(^/v) 화살표 같은 고정 버튼이 보이는 영역 밖으로 밀려나요.
/// 앱이 아는 웹뷰 크기([setViewJs])와 페이지의 뷰포트를 비교해 밀려난 만큼만
/// 그 버튼들을 위로 올려 보이고 누를 수 있게 해요. 어긋남이 없으면 아무것도 안 바꿔요.
const String fixedBottomGuardCore = r'''
(function(){
  if (window.__glFixedGuard) return;
  window.__glFixedGuard = true;
  var W = 0, H = 0, lastE = 0;
  var tagged = [];
  function excess(){
    var ih = window.innerHeight, iw = window.innerWidth;
    if (!ih || !iw) return 0;
    var vv = window.visualViewport;
    // 손가락으로 확대 중이면 고정 버튼이 화면 밖에 있는 게 정상
    if (vv && vv.scale > 1.01) return 0;
    var e = 0;
    if (vv) e = Math.max(e, ih - (vv.offsetTop + vv.height));
    if (W > 0 && H > 0) e = Math.max(e, ih - iw * H / W);
    if (e <= 4) return 0;
    return Math.min(e, ih * 0.4);
  }
  function fixedOf(el){
    for (var n = el; n && n !== document.documentElement && n !== document.body; n = n.parentElement){
      var cs = getComputedStyle(n);
      if (cs.position === 'fixed' || cs.position === 'sticky') return cs.position === 'fixed' ? n : null;
    }
    return null;
  }
  function setLift(el, e){
    if (!('glTr' in el.dataset)) el.dataset.glTr = el.style.translate || '';
    el.style.translate = e > 0 ? ('0 ' + (-e) + 'px') : el.dataset.glTr;
  }
  function run(){
    var e = excess();
    if (Math.abs(e - lastE) > 0.5){
      tagged.forEach(function(el){ setLift(el, e); });
      lastE = e;
    }
    if (e <= 0) return;
    var ih = window.innerHeight, iw = window.innerWidth;
    var top = Math.max(0, ih - e - 72);
    for (var y = ih - 2; y >= top; y -= 12){
      for (var x = iw - 8; x >= 0; x -= 40){
        var list = document.elementsFromPoint(x, y);
        for (var i = 0; i < list.length; i++){
          var f = fixedOf(list[i]);
          if (!f || tagged.indexOf(f) >= 0) continue;
          var r = f.getBoundingClientRect();
          // 아래쪽에 붙은 작은 고정 요소만 (전체 화면 막 · 팝업은 제외)
          if (r.bottom > ih - e - 1 && r.top > ih * 0.3 && r.height < ih * 0.5){
            tagged.push(f);
            setLift(f, e);
          }
        }
      }
    }
  }
  var t = 0;
  function soon(){ if (t) return; t = setTimeout(function(){ t = 0; try { run(); } catch (_) {} }, 250); }
  window.__glSetView = function(w, h){ W = w; H = h; soon(); };
  window.addEventListener('resize', soon);
  window.addEventListener('scroll', soon, {passive: true});
  window.addEventListener('load', soon);
  if (window.visualViewport){
    visualViewport.addEventListener('resize', soon);
    visualViewport.addEventListener('scroll', soon);
  }
  // 늦게 나타나는 버튼(스크롤하면 뜨는 화살표 등)도 잡게 처음 잠깐은 주기적으로
  var n = 0, iv = setInterval(function(){ soon(); if (++n >= 15) clearInterval(iv); }, 1500);
  soon();
})();
''';

/// 웹뷰에 넣을 스크립트 (보안 확인 화면에서는 건드리지 않음)
String fixedBottomGuardJs() => skipOnSecurityCheck(fixedBottomGuardCore);

/// 앱이 보는 웹뷰 크기(논리 픽셀)를 페이지에 알려 주는 호출
String setViewJs(double width, double height) =>
    'window.__glSetView&&window.__glSetView(${width.toStringAsFixed(1)},${height.toStringAsFixed(1)});';
