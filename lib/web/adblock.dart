/// 웹 뷰어 광고 차단 · 우회 규칙 (순수 로직, 테스트 가능).
///
/// 단계
/// - 끄기: 아무것도 막지 않아요.
/// - 기본: 광고·트래커 주소 요청 차단, 광고 자리 숨기기, 사용자가 누르지 않은 새 창 ·
///   광고 도메인 새 창 차단, 저절로 앱을 여는 링크(intent:// 등) 차단.
/// - 강화: 기본 + 페이지가 열리자마자 다른 사이트로 넘기는 광고성 리다이렉트 막기,
///   광고 페이지로 넘어가 버렸으면 바로 직전 페이지로 되돌리기(반복 방지),
///   다른 사이트로 여는 새 창도 묻기, '광고 차단 해제' 안내 막 숨기고 스크롤 되살리기,
///   스크립트가 몰래 여는 window.open 막기.
///
/// 정부·통신사의 접속 차단 안내(warning.or.kr 등)를 피하는 기능은 없어요.
library;

import 'dart:convert';

import 'url_utils.dart';
import 'security_check.dart';

enum BypassLevel {
  off('끄기', '우회 안 함'),
  basic('기본', '광고 · 팝업 차단'),
  strong('강화', '리다이렉트 · 차단 안내 대응 포함');

  final String label;
  final String description;
  const BypassLevel(this.label, this.description);

  static BypassLevel? parse(Object? v) =>
      BypassLevel.values.where((l) => l.name == v).firstOrNull;
}

/// 자주 쓰이는 광고 · 트래커 도메인 (하위 도메인 포함)
const builtInAdDomains = <String>[
  // 광고 네트워크
  'doubleclick.net', 'googlesyndication.com', 'googleadservices.com',
  'adservice.google.com', 'pagead2.googlesyndication.com',
  'amazon-adsystem.com', 'adnxs.com', 'criteo.com', 'criteo.net',
  'taboola.com', 'outbrain.com', 'mgid.com', 'revcontent.com',
  'popads.net', 'popcash.net', 'propellerads.com', 'propellerclick.com',
  'exoclick.com', 'exosrv.com', 'juicyads.com', 'adsterra.com',
  'adsterratech.com', 'trafficjunky.net', 'clickadu.com', 'hilltopads.net',
  'onclickads.net', 'onclkds.com', 'adcash.com', 'admaven.com',
  'zeropark.com', 'richpush.co', 'pushame.com', 'adskeeper.com',
  'yieldmo.com', 'pubmatic.com', 'rubiconproject.com', 'openx.net',
  'smartadserver.com', 'teads.tv', 'media.net', 'adform.net',
  'mobon.net', 'adpnut.com', 'cauly.co.kr', 'tenping.kr',
  // 트래커
  'scorecardresearch.com', 'quantserve.com', 'hotjar.com',
  'mixpanel.com', 'app-measurement.com',
];

/// 흔한 광고 자리 · 플로팅 광고 · 스폰서 슬롯 (CSS 선택자)
const builtInHideSelectors = <String>[
  'ins.adsbygoogle',
  '[id^="google_ads_"]',
  '[id^="div-gpt-ad"]',
  'iframe[src*="doubleclick.net"]',
  'iframe[src*="googlesyndication.com"]',
  '[data-ad-slot]',
  '[data-ad-unit]',
  // class는 '단어' 일치(~=)로: *= 를 쓰면 head-banner 같은 것까지 숨겨져요
  '[class~="ad-banner"]',
  '[class~="ad_banner"]',
  '[class~="banner-ad"]',
  '#ad-banner',
  '#ad_banner',
  '[class~="floating-ad"]',
  '[class~="floating_ad"]',
  '[class~="sticky-ad"]',
  '[class~="ad-sticky"]',
  '[class~="sponsor-slot"]',
  '[class~="sponsored-content"]',
  // 레이어 · 팝업형 광고 (흔한 이름)
  '[class~="ad-popup"]',
  '[class~="popup-ad"]',
  '[class~="ad-layer"]',
  '[class~="layer-ad"]',
  '[class~="layer_ad"]',
  '[class~="ad_layer"]',
  '[class~="modal-ad"]',
  '[id^="ad_layer"]',
  '[id^="adLayer"]',
  '[id^="popup_ad"]',
  '[id^="ad_popup"]',
  '[aria-label="advertisement" i]',
  '[aria-label="광고"]',
];

/// 강화 단계: '광고 차단을 꺼 주세요' 안내 막 (흔한 이름)
const antiAdblockSelectors = <String>[
  '[class*="adblock-notice"]',
  '[id*="adblock-notice"]',
  '[class*="adblock-overlay"]',
  '[id*="adblock-overlay"]',
  '[class*="adblocker"]',
  '[id*="adblocker"]',
  '.fc-ab-root',
];

/// JS 대화상자(alert · confirm · prompt · 페이지 나가기 확인) 처리 방식
enum DialogMode {
  off('모두 보이기'),
  smart('의심스러운 것만 막기'),
  all('모두 막기');

  final String label;
  const DialogMode(this.label);

  static DialogMode? parse(Object? v) =>
      DialogMode.values.where((m) => m.name == v).firstOrNull;
}

enum JsDialogKind { alert, confirm, prompt, beforeUnload }

/// 광고 · 낚시 대화상자에 흔한 말
final _suspiciousDialogText = RegExp(
  r'(광고|이벤트|당첨|축하|쿠폰|무료|설치|다운로드|앱으로|바로\s*가기|클릭|방문|'
  r'이동하시겠|새\s*창|성인|카지노|토토|배팅|베팅|대출|'
  r'congrat|winner|prize|install|download|casino|\bbet\b|bonus|click|visit|'
  r'ad\s*-?block|https?://|www\.|\.com\b|\.net\b|bit\.ly)',
  caseSensitive: false,
);

/// 같은 페이지에서 짧은 시간에 대화상자가 계속 뜨는지 세요
class DialogGuard {
  final int windowMs;
  final List<int> _times = [];
  DialogGuard({this.windowMs = 10000});

  /// 이번 것을 포함해 최근 [windowMs] 안에 뜬 개수
  int record(int nowMs) {
    _times.removeWhere((t) => nowMs - t > windowMs);
    _times.add(nowMs);
    return _times.length;
  }

  void reset() => _times.clear();
}

/// JS 대화상자를 보일지 막을지.
/// - 차단이 꺼졌거나(끄기 단계 · 일시 우회) 모드가 '모두 보이기'면 보여요.
/// - '모두 막기'면 다 막아요.
/// - '의심만': 페이지 나가기 확인, 다른 사이트(광고 칸 등)에서 띄운 것, 광고 주소,
///   10초에 3번째부터(도배)는 막아요. 강화 단계는 빈 메시지 · 광고성 문구 · 주소가 든 것도.
///   그 밖의 사이트 안내(예: '로그인이 필요합니다', '삭제할까요?')는 그대로 보여요.
bool shouldBlockDialog({
  required JsDialogKind kind,
  required String message,
  required String frameUrl,
  required String pageUrl,
  required bool? isMainFrame,
  required BlockPolicy policy,
  required DialogMode mode,
  required int recentCount,
  bool blockAllApplies = false,
}) {
  if (mode == DialogMode.off) return false;
  // '모두 막기'는 우회 강도(끄기 포함)와 상관없이, 이 페이지에 광고 차단 기능이
  // 켜져 있으면(전역 또는 사이트 켬, 일시 우회 아님) 다 막아요.
  if (mode == DialogMode.all) return blockAllApplies || policy.active;
  if (!policy.active) return false;
  if (kind == JsDialogKind.beforeUnload) return true;
  if (isMainFrame == false) return true;
  if (frameUrl.isNotEmpty && pageUrl.isNotEmpty) {
    final f = Uri.tryParse(frameUrl);
    if (f != null &&
        (f.scheme == 'http' || f.scheme == 'https') &&
        !sameSite(frameUrl, pageUrl)) {
      return true;
    }
    if (blockReason(frameUrl, policy) != null) return true;
  }
  if (recentCount >= 3) return true;
  if (policy.strong) {
    if (message.trim().isEmpty) return true;
    if (_suspiciousDialogText.hasMatch(message)) return true;
  }
  return false;
}

/// 화면 가운데를 덮는 팝업 · 모달 레이어 치우기 (강화 단계, 또는 메뉴에서 직접).
/// 광고 신호(다른 사이트 iframe · 깨진 이미지 · 바깥 링크뿐 · 광고성 문구/이름)가
/// 있는 레이어와 그 뒤의 어두운 막만 숨겨요. 입력칸 · 폼이 있는 레이어(로그인 등)와
/// 화면 위·아래 가장자리의 메뉴 막대는 건드리지 않아요.
/// [aggressive]: 메뉴에서 '지금 팝업 치우기'를 누른 경우. 광고 신호가 없어도 가운데 레이어를 숨겨요.
/// 결과로 숨긴 개수를 돌려줘요.
String popupCleanerJs({bool aggressive = false, bool watch = false}) =>
    // 보안 확인 화면 · iframe에서는 아무것도 하지 않아요
    skipOnSecurityCheck(
        _popupCleanerCore(aggressive: aggressive, watch: watch));

String _popupCleanerCore({required bool aggressive, required bool watch}) => '''
(function(aggr, watch){
  function base(h){ var p = (h || '').toLowerCase().split('.');
    if (p.length > 2 && p[p.length-1].length === 2 &&
        /^(co|or|ne|go|ac|com|net|org)\$/.test(p[p.length-2])) return p.slice(-3).join('.');
    return p.slice(-2).join('.'); }
  var here = base(location.hostname);
  var AD = /(광고|이벤트|당첨|축하|쿠폰|무료|설치|다운로드|바로\\s*가기|sponsor|advert|promo|popup|pop-up|casino|bonus|ad\\s*-?block|광고\\s*차단)/i;
  function hostOf(u){ try { return new URL(u, location.href).hostname; } catch(e){ return ''; } }
  function foreign(u){ var h = hostOf(u); return !h || base(h) !== here; }
  function broken(g){ return g.complete && g.naturalWidth === 0 && (g.currentSrc || g.getAttribute('src')); }
  var SEC = ${_jsString(securityWidgetSelector)};
  function signal(el){
    // 보안 확인 위젯(Turnstile · reCAPTCHA · hCaptcha)은 절대 숨기지 않음
    if (el.matches && (el.matches(SEC) || (el.querySelector && el.querySelector(SEC)))) return -1;
    // 실제 입력칸(아이디 · 비밀번호 · 검색 등)이 있는 창은 사이트 기능이라 건드리지 않음.
    // 버튼만 든 form(예: <form method=dialog>)은 입력칸으로 보지 않아요.
    if (el.querySelector && el.querySelector('input:not([type=hidden]):not([type=button]):not([type=submit]):not([type=reset]):not([type=image]),textarea,select,[contenteditable=true]')) return -1;
    var s = 0, i;
    // 레이어 자체가 다른 사이트 iframe인 경우 (화면을 덮는 광고 iframe)
    if (el.tagName === 'IFRAME' && foreign(el.src)) s += 2;
    if (el.tagName === 'IMG' && broken(el)) s += 2;
    var fr = el.querySelectorAll ? el.querySelectorAll('iframe') : [];
    for (i = 0; i < fr.length; i++) { if (foreign(fr[i].src)) { s += 2; break; } }
    var im = el.querySelectorAll ? el.querySelectorAll('img') : [];
    for (i = 0; i < im.length; i++) { if (broken(im[i])) { s += 2; break; } }
    var a = el.querySelectorAll ? el.querySelectorAll('a[href]') : [], ext = 0;
    for (i = 0; i < a.length; i++) { var ah = hostOf(a[i].href); if (ah && base(ah) !== here) ext++; }
    if (a.length > 0 && ext === a.length) s += 1;
    var name = (el.id || '') + ' ' + (typeof el.className === 'string' ? el.className : '');
    if (AD.test(name) || AD.test((el.innerText || '').slice(0, 400))) s += 1;
    return s;
  }
  function hide(el){
    if (el.tagName === 'DIALOG' && el.open && el.close) { try { el.close(); } catch(e){} }
    el.style.setProperty('display', 'none', 'important');
    el.setAttribute('data-toonhub-hidden', 'popup'); }
  function layered(el){
    var cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden') return null;
    var z = parseInt(cs.zIndex, 10); if (isNaN(z)) z = 0;
    var top = el.tagName === 'DIALOG' && el.open;
    if (cs.position === 'fixed' || top || (cs.position === 'absolute' && z >= 100)) return cs;
    return null;
  }
  // 화면 가운데 점에 겹친 요소들과 그 조상 중, 떠 있는(fixed · 높은 absolute · 열린 dialog) 것들.
  // 깊이에 상관없이 찾아요 (React 같은 앱은 여러 겹 안쪽에 레이어를 둬요).
  function candidates(W, H){
    var out = [], seen = [], pts = [[W/2, H/2], [W/2, H*0.4], [W/2, H*0.6]];
    var add = function(el){ if (seen.indexOf(el) < 0) { seen.push(el); out.push(el); } };
    pts.forEach(function(p){
      var stack = document.elementsFromPoint ? document.elementsFromPoint(p[0], p[1]) : [];
      for (var i = 0; i < stack.length; i++) {
        for (var e = stack[i]; e && e !== document.body && e !== document.documentElement; e = e.parentElement) {
          if (layered(e)) add(e);
        }
      }
    });
    document.querySelectorAll('dialog[open]').forEach(add);
    return out;
  }
  function sweep(){
    if (!document.body) return 0;
    var W = innerWidth, H = innerHeight, cx = W / 2, cy = H / 2, n = 0, backs = [];
    var els = candidates(W, H);
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      if (el.hasAttribute('data-toonhub-hidden')) continue;
      if (el.closest && el.closest('[data-toonhub-hidden]')) continue;
      if (!layered(el)) continue;
      var r = el.getBoundingClientRect();
      if (r.width < 100 || r.height < 60) continue;
      // 위 · 아래 가장자리에 붙은 얇은 막대(사이트 메뉴)는 건드리지 않음
      if (r.height < H * 0.25 && (r.top <= 1 || r.bottom >= H - 1)) continue;
      if (!(r.left < cx && r.right > cx && r.top < cy && r.bottom > cy)) continue;
      var full = r.width >= W * 0.9 && r.height >= H * 0.9;
      var sg = signal(el);
      if (sg < 0) continue;
      // 화면 전체를 덮는 막: 안(또는 자신)에 광고 신호가 있으면 숨기고, 아니면 뒤 막 후보로
      if (full && sg < 2) { backs.push(el); continue; }
      if (sg >= 2 || aggr) { hide(el); n++; }
    }
    // 팝업을 숨겼으면, 내용이 거의 없는 어두운 전체 막도 같이 숨김
    if (n > 0 || aggr) {
      for (var j = 0; j < backs.length; j++) {
        var b = backs[j];
        if (b.hasAttribute('data-toonhub-hidden')) continue;
        if ((b.innerText || '').trim().length < 30 || aggr) { hide(b); n++; }
      }
    }
    if (n > 0) {
      [document.documentElement, document.body].forEach(function(e){
        if (!e) return; var c = getComputedStyle(e);
        if (c.overflow === 'hidden' || c.overflowY === 'hidden')
          e.style.setProperty('overflow', 'auto', 'important');
      });
    }
    return n;
  }
  var total = sweep();
  if (watch && !window.__toonhubPopupWatch && window.MutationObserver) {
    window.__toonhubPopupWatch = 1;
    var t = null, last = 0;
    new MutationObserver(function(){
      if (t) return;
      var wait = Math.max(0, 600 - (Date.now() - last));
      t = setTimeout(function(){ t = null; last = Date.now(); sweep(); }, wait);
    }).observe(document.documentElement, { childList: true, subtree: true,
      attributes: true, attributeFilter: ['style', 'class', 'open'] });
    // 이미지가 늦게 깨지는 경우를 위해 한 번 더
    setTimeout(sweep, 2500);
  }
  return total;
})($aggressive, $watch)
''';

/// 페이지 안에서 alert · confirm · prompt 자체를 막는 스크립트 (모든 프레임, 문서 시작 시).
/// 네이티브 처리기(onJsConfirm 등)가 1차로 막고, 이건 2차 방어예요.
/// [block]이 false면 원래 함수로 되돌려요 ('이 페이지 허용', 모드 변경 시).
String dialogGuardJs({required bool block}) =>
    // 보안 확인 화면 · iframe에서는 내장 함수를 바꾸지 않아요 (자동화로 보일 수 있어서)
    skipOnSecurityCheck(_dialogGuardCore(block: block));

String _dialogGuardCore({required bool block}) => '''
(function(block){
  try {
    if (!window.__toonhubDlg) window.__toonhubDlg = {
      a: window.alert, c: window.confirm, p: window.prompt };
    var o = window.__toonhubDlg;
    if (block) {
      window.alert = function(){ };
      window.confirm = function(){ return false; };
      window.prompt = function(){ return null; };
      window.onbeforeunload = null;
    } else {
      window.alert = o.a; window.confirm = o.c; window.prompt = o.p;
    }
  } catch (e) {}
})($block)
''';

/// 이 페이지에서 알림창을 페이지 안에서부터 막을지 ('모두 막기' 모드일 때)
bool pageBlocksAllDialogs(BlockPolicy policy, DialogMode mode,
        {bool blockAllApplies = false}) =>
    mode == DialogMode.all && (policy.active || blockAllApplies);

/// 이 도메인(사이트)에 대한 사용자 설정
class DomainBlockSettings {
  /// null = 전역 설정 따름, true = 이 사이트에서 켬, false = 이 사이트는 예외(끔)
  final bool? enabled;

  /// null = 전역 단계 따름
  final BypassLevel? level;

  /// 더 막을 도메인(점이 있으면) 또는 주소 키워드(점이 없으면)
  final List<String> extraBlocks;

  /// 더 숨길 CSS 선택자
  final List<String> hideSelectors;

  /// 차단을 하지 않을 경로 (앞부분 일치, 예: /login, /payment)
  final List<String> allowPaths;

  const DomainBlockSettings({
    this.enabled,
    this.level,
    this.extraBlocks = const [],
    this.hideSelectors = const [],
    this.allowPaths = const [],
  });

  bool get isDefault =>
      enabled == null &&
      level == null &&
      extraBlocks.isEmpty &&
      hideSelectors.isEmpty &&
      allowPaths.isEmpty;

  Map<String, dynamic> toJson() => {
        if (enabled != null) 'enabled': enabled,
        if (level != null) 'level': level!.name,
        if (extraBlocks.isNotEmpty) 'extraBlocks': extraBlocks,
        if (hideSelectors.isNotEmpty) 'hideSelectors': hideSelectors,
        if (allowPaths.isNotEmpty) 'allowPaths': allowPaths,
      };

  factory DomainBlockSettings.fromJson(Map<String, dynamic> j) {
    List<String> list(String k) =>
        [for (final v in (j[k] ?? const []) as List) v as String];
    return DomainBlockSettings(
      enabled: j['enabled'] as bool?,
      level: BypassLevel.parse(j['level']),
      extraBlocks: list('extraBlocks'),
      hideSelectors: list('hideSelectors'),
      allowPaths: list('allowPaths'),
    );
  }
}

/// 여러 줄 입력 → 목록 (빈 줄 · # 주석 제외)
List<String> parseLines(String text) => [
      for (final l in const LineSplitter().convert(text))
        if (l.trim().isNotEmpty && !l.trim().startsWith('#')) l.trim()
    ];

/// 지금 페이지에 적용할 규칙
class BlockPolicy {
  final BypassLevel level;
  final List<String> blocks; // 도메인 또는 키워드
  final List<String> selectors;

  /// 왜 이 단계인지 (설명 · 시험용)
  final String reason;

  const BlockPolicy(this.level, this.blocks, this.selectors, this.reason);

  static const none = BlockPolicy(BypassLevel.off, [], [], '끔');

  bool get active => level != BypassLevel.off;
  bool get strong => level == BypassLevel.strong;
}

/// 전역 + 사이트별 설정
class AdBlockConfig {
  final bool enabled;
  final BypassLevel level;
  final DialogMode dialogMode;
  final Map<String, DomainBlockSettings> domains; // 기준 도메인 → 설정

  const AdBlockConfig({
    this.enabled = true,
    this.level = BypassLevel.basic,
    this.dialogMode = DialogMode.smart,
    this.domains = const {},
  });

  static String domainKey(String urlOrHost) {
    final u = Uri.tryParse(urlOrHost);
    final host = (u != null && u.host.isNotEmpty) ? u.host : urlOrHost;
    return baseDomain(host.toLowerCase());
  }

  DomainBlockSettings settingsFor(String url) =>
      domains[domainKey(url)] ?? const DomainBlockSettings();

  /// 이 페이지에 광고 차단 기능 자체가 켜져 있는지 (우회 강도와 별개).
  /// 알림창 '모두 막기'가 이것을 기준으로 해요.
  bool featureOnFor(String url, {bool bypassOnce = false}) =>
      !bypassOnce && (settingsFor(url).enabled ?? enabled);

  /// 페이지 주소에 맞는 규칙. [bypassOnce]면 이 페이지만 끔.
  BlockPolicy policyFor(String pageUrl, {bool bypassOnce = false}) {
    if (bypassOnce) return const BlockPolicy(BypassLevel.off, [], [], '일시 우회');
    final d = settingsFor(pageUrl);
    final on = d.enabled ?? enabled;
    if (!on) {
      return BlockPolicy(BypassLevel.off, const [], const [],
          d.enabled == false ? '이 사이트는 예외' : '광고 차단 꺼짐');
    }
    final path = Uri.tryParse(pageUrl)?.path ?? '';
    for (final p in d.allowPaths) {
      if (p.isNotEmpty && path.startsWith(p)) {
        return BlockPolicy(BypassLevel.off, const [], const [], '허용 경로 $p');
      }
    }
    final lv = d.level ?? level;
    if (lv == BypassLevel.off) {
      return const BlockPolicy(BypassLevel.off, [], [], '우회 단계 끄기');
    }
    return BlockPolicy(
      lv,
      [...builtInAdDomains, ...d.extraBlocks],
      [
        ...builtInHideSelectors,
        if (lv == BypassLevel.strong) ...antiAdblockSelectors,
        ...d.hideSelectors,
      ],
      d.level != null || d.enabled == true
          ? '사이트 설정 (${lv.label})'
          : '전역 설정 (${lv.label})',
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'level': level.name,
        'dialogMode': dialogMode.name,
        'domains': {
          for (final e in domains.entries)
            if (!e.value.isDefault) e.key: e.value.toJson()
        },
      };

  factory AdBlockConfig.fromJson(Map<String, dynamic> j) => AdBlockConfig(
        enabled: (j['enabled'] ?? true) as bool,
        level: BypassLevel.parse(j['level']) ?? BypassLevel.basic,
        dialogMode: DialogMode.parse(j['dialogMode']) ?? DialogMode.smart,
        domains: {
          for (final e in ((j['domains'] ?? const {}) as Map).entries)
            e.key as String: DomainBlockSettings.fromJson(
                Map<String, dynamic>.from(e.value as Map))
        },
      );

  AdBlockConfig copyWith({
    bool? enabled,
    BypassLevel? level,
    DialogMode? dialogMode,
    Map<String, DomainBlockSettings>? domains,
  }) =>
      AdBlockConfig(
        enabled: enabled ?? this.enabled,
        level: level ?? this.level,
        dialogMode: dialogMode ?? this.dialogMode,
        domains: domains ?? this.domains,
      );
}

/// 이 주소가 막을 대상인지. 막으면 이유(맞은 도메인/키워드), 아니면 null.
String? blockReason(String url, BlockPolicy p) {
  if (!p.active) return null;
  // 보안 확인(Cloudflare · reCAPTCHA · hCaptcha) 주소는 막지 않아요
  if (isSecurityCheckUrl(url)) return null;
  final u = Uri.tryParse(url);
  if (u == null) return null;
  final host = u.host.toLowerCase();
  final lower = url.toLowerCase();
  for (final b in p.blocks) {
    final k = b.toLowerCase();
    if (k.contains('.')) {
      if (host == k || host.endsWith('.$k')) return k;
    } else if (k.length >= 3 && lower.contains(k)) {
      return k; // 키워드
    }
  }
  return null;
}

/// 웹뷰 콘텐츠 차단기용 정규식 (도메인 → 호스트 일치, 키워드 → 주소 포함)
List<String> contentBlockerFilters(BlockPolicy p) {
  if (!p.active) return const [];
  // 안드로이드 웹뷰는 규칙을 주소 '전체'와 비교해요(Java matches()). 그래서 도메인 규칙도
  // 주소 끝까지 덮어야 하고(예전엔 경로가 붙은 주소를 못 막았어요), 보안 확인 주소는
  // 앞에 붙인 예외(부정 전방탐색)로 어떤 규칙에도 걸리지 않게 해요.
  return [
    for (final b in p.blocks)
      if (b.contains('.'))
        exemptSecurityChecks(r'^[a-z]+://([^/?#]*\.)?' +
            RegExp.escape(b.toLowerCase()) +
            r'([:/?#].*)?$')
      else if (b.length >= 3)
        exemptSecurityChecks('.*${RegExp.escape(b.toLowerCase())}.*')
  ];
}

const _webSchemes = {
  'http',
  'https',
  'about',
  'data',
  'blob',
  'javascript',
  'file'
};

enum NavVerdict { allow, block, blockAppLink }

/// 메인 화면 이동 판단
/// - 광고 주소: 막음 (기본 이상)
/// - 앱 링크(intent:// 등): 사용자가 누른 게 아니면 막음 (기본 이상)
/// - 강화: 열리자마자 사용자 조작 없이 다른 사이트로 가면 막음 (광고성 리다이렉트)
NavVerdict decideNavigation({
  required String url,
  required String currentUrl,
  required bool? hasGesture,
  required int msSinceLoad,
  required BlockPolicy policy,
  int quickMs = 2500,
}) {
  if (!policy.active) return NavVerdict.allow;
  final u = Uri.tryParse(url);
  if (u == null) return NavVerdict.allow;
  if (!_webSchemes.contains(u.scheme)) {
    return hasGesture == true ? NavVerdict.allow : NavVerdict.blockAppLink;
  }
  // 보안 확인(Cloudflare 등)으로 가는 이동 · 리다이렉트는 막지 않아요
  if (isSecurityCheckUrl(url)) return NavVerdict.allow;
  if (blockReason(url, policy) != null) return NavVerdict.block;
  if (policy.strong &&
      hasGesture != true &&
      msSinceLoad >= 0 &&
      msSinceLoad < quickMs &&
      currentUrl.isNotEmpty &&
      (u.scheme == 'http' || u.scheme == 'https') &&
      !sameSite(currentUrl, url)) {
    return NavVerdict.block;
  }
  return NavVerdict.allow;
}

enum PopupVerdict { openHere, block, ask }

/// 새 창(target=_blank · window.open) 판단
/// - 끄기: 지금 화면에서 열기
/// - 기본: 광고 주소 · 사용자가 누르지 않은 창은 막기, 나머지는 지금 화면에서
/// - 강화: 기본 + 다른 사이트로 여는 창은 묻기 (로그인 창 등은 '열기'로 허용)
PopupVerdict decidePopup({
  required String url,
  required String currentUrl,
  required bool? hasGesture,
  required BlockPolicy policy,
}) {
  if (!policy.active) return PopupVerdict.openHere;
  if (isSecurityCheckUrl(url)) return PopupVerdict.openHere;
  if (blockReason(url, policy) != null) return PopupVerdict.block;
  if (hasGesture == false) return PopupVerdict.block;
  if (policy.strong && currentUrl.isNotEmpty && !sameSite(currentUrl, url)) {
    return PopupVerdict.ask;
  }
  return PopupVerdict.openHere;
}

/// 광고 페이지로 넘어갔을 때 되돌아가기의 반복 방지.
/// 짧은 시간([windowMs]) 안에 [maxReturns]번 넘게 되돌리면 그만둬요.
class RedirectGuard {
  final int windowMs;
  final int maxReturns;
  final List<int> _times = [];
  RedirectGuard({this.windowMs = 8000, this.maxReturns = 2});

  /// 지금 되돌려도 되는지 (되돌리면 기록)
  bool tryReturn(int nowMs) {
    _times.removeWhere((t) => nowMs - t > windowMs);
    if (_times.length >= maxReturns) return false;
    _times.add(nowMs);
    return true;
  }

  void reset() => _times.clear();
}

/// 광고 자리 숨기기 CSS. 선택자마다 규칙을 따로 만들어서, 하나가 잘못돼도
/// 나머지는 그대로 적용돼요.
String cosmeticCss(BlockPolicy p) {
  if (!p.active || p.selectors.isEmpty) return '';
  return [
    for (final s in p.selectors)
      if (s.trim().isNotEmpty && !s.contains('{') && !s.contains('}'))
        // 보안 확인 위젯(Turnstile 등)과 그 조상은 우리 규칙에서 빼요 (keepSecurityWidgetsJs가 표시)
        '${exceptKept(s.trim())} { display: none !important; }',
  ].join('\n');
}

String _jsString(String s) => jsonEncode(s);

/// 페이지에 넣을 스크립트: 숨김 CSS + (강화) 몰래 여는 창 막기 · 안내 막 치우기
String adblockPageJs(BlockPolicy p) {
  if (!p.active) {
    return '(function(){var s=document.getElementById("__toonhub_adblock");'
        'if(s) s.remove();})()';
  }
  final css = cosmeticCss(p);
  final strong = p.strong
      ? r'''
  // 스크립트가 사용자 조작 없이 여는 window.open 막기
  if (!window.__toonhubOpenGuard) {
    window.__toonhubOpenGuard = 1;
    var _open = window.open;
    window.open = function(){
      var ua = navigator.userActivation;
      if (ua && !ua.isActive) { return null; }
      return _open.apply(window, arguments);
    };
  }
  // '광고 차단 해제' 안내 막이 화면을 덮고 스크롤을 막은 경우 되살리기
  function unlock(){
    var de = document.documentElement, b = document.body;
    [de, b].forEach(function(el){
      if (!el) return;
      var cs = getComputedStyle(el);
      if (cs.overflow === 'hidden' || cs.overflowY === 'hidden') {
        el.style.setProperty('overflow', 'auto', 'important');
      }
    });
    var words = /(ad\s*-?block|광고\s*차단|광고\s*차단기)/i;
    var all = document.querySelectorAll('body > div, body > section, body > aside');
    for (var i = 0; i < all.length; i++) {
      var el = all[i], cs = getComputedStyle(el);
      if ((cs.position === 'fixed' || cs.position === 'absolute') &&
          parseInt(cs.zIndex || '0', 10) > 999 &&
          el.offsetWidth >= innerWidth * 0.6 && el.offsetHeight >= innerHeight * 0.4 &&
          words.test(el.innerText || '')) {
        el.style.setProperty('display', 'none', 'important');
      }
    }
  }
  unlock(); setTimeout(unlock, 1500); setTimeout(unlock, 4000);
''' +
          // 가운데 광고 팝업 레이어 치우기 + 늦게 뜨는 것도 지켜보기
          '  ${popupCleanerJs(watch: true)};\n'
      : '';
  return skipOnSecurityCheck('''
(function(){
  var id = "__toonhub_adblock";
  var st = document.getElementById(id);
  if (!st) { st = document.createElement("style"); st.id = id;
    (document.head || document.documentElement).appendChild(st); }
  st.textContent = ${_jsString(css)};
$keepSecurityWidgetsJs
$strong})()
''');
}
