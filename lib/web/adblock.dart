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
  final Map<String, DomainBlockSettings> domains; // 기준 도메인 → 설정

  const AdBlockConfig({
    this.enabled = true,
    this.level = BypassLevel.basic,
    this.domains = const {},
  });

  static String domainKey(String urlOrHost) {
    final u = Uri.tryParse(urlOrHost);
    final host = (u != null && u.host.isNotEmpty) ? u.host : urlOrHost;
    return baseDomain(host.toLowerCase());
  }

  DomainBlockSettings settingsFor(String url) =>
      domains[domainKey(url)] ?? const DomainBlockSettings();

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
        'domains': {
          for (final e in domains.entries)
            if (!e.value.isDefault) e.key: e.value.toJson()
        },
      };

  factory AdBlockConfig.fromJson(Map<String, dynamic> j) => AdBlockConfig(
        enabled: (j['enabled'] ?? true) as bool,
        level: BypassLevel.parse(j['level']) ?? BypassLevel.basic,
        domains: {
          for (final e in ((j['domains'] ?? const {}) as Map).entries)
            e.key as String: DomainBlockSettings.fromJson(
                Map<String, dynamic>.from(e.value as Map))
        },
      );

  AdBlockConfig copyWith({
    bool? enabled,
    BypassLevel? level,
    Map<String, DomainBlockSettings>? domains,
  }) =>
      AdBlockConfig(
        enabled: enabled ?? this.enabled,
        level: level ?? this.level,
        domains: domains ?? this.domains,
      );
}

/// 이 주소가 막을 대상인지. 막으면 이유(맞은 도메인/키워드), 아니면 null.
String? blockReason(String url, BlockPolicy p) {
  if (!p.active) return null;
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
  return [
    for (final b in p.blocks)
      if (b.contains('.'))
        r'^[a-z]+://([^/?#]*\.)?' +
            RegExp.escape(b.toLowerCase()) +
            r'([:/?#]|$)'
      else if (b.length >= 3)
        '.*${RegExp.escape(b.toLowerCase())}.*'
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
        '${s.trim()} { display: none !important; }'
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
'''
      : '';
  return '''
(function(){
  var id = "__toonhub_adblock";
  var st = document.getElementById(id);
  if (!st) { st = document.createElement("style"); st.id = id;
    (document.head || document.documentElement).appendChild(st); }
  st.textContent = ${_jsString(css)};
$strong})()
''';
}
