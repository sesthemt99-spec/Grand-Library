class Site {
  final String id;
  final String name;
  final String url;
  final String description;
  final int color;
  final bool custom;

  const Site({
    required this.id,
    required this.name,
    required this.url,
    this.description = '',
    this.color = 0xFF607D8B,
    this.custom = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'description': description,
        'color': color,
      };

  factory Site.fromJson(Map<String, dynamic> j) => Site(
        id: j['id'] as String,
        name: j['name'] as String,
        url: j['url'] as String,
        description: (j['description'] ?? '') as String,
        color: (j['color'] ?? 0xFF607D8B) as int,
        custom: true,
      );
}

/// 기본 제공 서비스 (정식 서비스만)
const builtInSites = <Site>[
  Site(
    id: 'naver',
    name: '네이버웹툰',
    url: 'https://comic.naver.com/webtoon',
    description: '요일별 웹툰 · 베스트도전',
    color: 0xFF00DC64,
  ),
  Site(
    id: 'kakao',
    name: '카카오웹툰',
    url: 'https://webtoon.kakao.com',
    description: '카카오웹툰 오리지널',
    color: 0xFFFFCD00,
  ),
  Site(
    id: 'lezhin',
    name: '레진코믹스',
    url: 'https://www.lezhin.com/ko',
    description: '레진 오리지널 웹툰',
    color: 0xFFE62E2D,
  ),
  Site(
    id: 'mangamillion',
    name: 'MANGA MILLION',
    url: 'https://mangamillion.shueisha.co.jp/',
    description: '슈에이샤 공식 · 기간 한정 무료 (다국어)',
    color: 0xFF2D2A8C,
  ),
  Site(
    id: 'kakaopage',
    name: '카카오페이지',
    url: 'https://page.kakao.com',
    description: '웹툰 · 웹소설',
    color: 0xFFFFD400,
  ),
  Site(
    id: 'naverseries',
    name: '네이버 시리즈',
    url: 'https://series.naver.com/comic/home.series',
    description: '만화 · 웹소설',
    color: 0xFF03C75A,
  ),
  Site(
    id: 'ridi',
    name: '리디',
    url: 'https://ridibooks.com/webtoon',
    description: '웹툰 · 만화 · 전자책',
    color: 0xFF1F8CE6,
  ),
  Site(
    id: 'mangaplus',
    name: 'MANGA Plus',
    url: 'https://mangaplus.shueisha.co.jp/',
    description: '점프 연재작 동시 공개 (영문)',
    color: 0xFFD6001C,
  ),
];

/// 태그 표기 통일: 앞뒤 공백 제거, 소문자, 띄어쓰기 → _
String normalizeTagName(String t) =>
    t.trim().toLowerCase().replaceAll(' ', '_');

/// 작품 읽기 상태 (웹 북마크 · 서재 책 공통)
enum ReadStatus {
  none('상태 없음', '—'),
  reading('읽는 중', '읽는중'),
  ongoing('연재중', '연재중'),
  completed('완독', '완독'),
  onHold('보류', '보류'),
  dropped('하차', '하차');

  final String label;
  final String short;
  const ReadStatus(this.label, this.short);

  static ReadStatus parse(Object? v) => ReadStatus.values
      .firstWhere((s) => s.name == v, orElse: () => ReadStatus.none);
}

/// 서비스별 주소 규칙 (커스텀 사이트 · 기본 서비스 덮어쓰기용).
/// 정규식이며, 첫 번째 괄호 그룹이 있으면 그 값을 '작품 키'로 써서
/// 회차와 북마크(작품)를 이어 줍니다. 예: 회차 `/series/(\d+)/ep/\d+`, 목록 `/series/(\d+)\$`
class SiteRules {
  final String episode;
  final String list;
  const SiteRules({this.episode = '', this.list = ''});

  bool get isEmpty => episode.trim().isEmpty && list.trim().isEmpty;

  static RegExp? _re(String p) {
    if (p.trim().isEmpty) return null;
    try {
      return RegExp(p.trim(), caseSensitive: false);
    } catch (_) {
      return null; // 잘못된 규칙은 무시
    }
  }

  /// 규칙 문법 오류 메시지 (없으면 null)
  static String? validate(String p) {
    if (p.trim().isEmpty) return null;
    try {
      RegExp(p.trim());
      return null;
    } catch (e) {
      return '규칙을 확인해 주세요 (정규식 오류)';
    }
  }

  /// 회차 주소인지: true/false, 규칙이 없으면 null(기본 판별 사용)
  bool? isEpisode(String url) {
    final e = _re(episode), l = _re(list);
    if (e != null && e.hasMatch(url)) return true;
    if (l != null && l.hasMatch(url)) return false;
    if (e != null) return false; // 회차 규칙이 있는데 안 맞으면 목록 쪽
    return null;
  }

  /// 규칙의 첫 괄호 그룹으로 작품 키 찾기
  String? workKey(String url) {
    for (final r in [_re(episode), _re(list)]) {
      final m = r?.firstMatch(url);
      if (m != null && m.groupCount >= 1 && (m.group(1) ?? '').isNotEmpty) {
        return m.group(1);
      }
    }
    return null;
  }

  Map<String, dynamic> toJson() => {'episode': episode, 'list': list};
  factory SiteRules.fromJson(Map<String, dynamic> j) => SiteRules(
      episode: (j['episode'] ?? '') as String,
      list: (j['list'] ?? '') as String);
}

/// 최근 기록 · 웹 북마크 한 줄.
/// 북마크는 작품 키(workKey)로 회차 방문과 이어져 '마지막 본 화'가 자동 갱신돼요.
class PageEntry {
  final String siteId;
  final String title;
  final String url;
  final int time;

  // ----- 북마크 전용 (기록에서는 비어 있음) -----
  final List<String> tags;
  final ReadStatus status;
  final String? workKey;
  final String? lastEpisodeUrl;
  final String? lastEpisodeTitle;
  final int readAt; // 마지막으로 읽은 시각 (0 = 없음)

  const PageEntry({
    required this.siteId,
    required this.title,
    required this.url,
    required this.time,
    this.tags = const [],
    this.status = ReadStatus.none,
    this.workKey,
    this.lastEpisodeUrl,
    this.lastEpisodeTitle,
    this.readAt = 0,
  });

  /// 이어서 볼 주소 (마지막 본 화가 있으면 그 화)
  String get resumeUrl => lastEpisodeUrl ?? url;

  PageEntry copyWith({
    String? title,
    List<String>? tags,
    ReadStatus? status,
    String? workKey,
    String? lastEpisodeUrl,
    String? lastEpisodeTitle,
    int? readAt,
  }) =>
      PageEntry(
        siteId: siteId,
        title: title ?? this.title,
        url: url,
        time: time,
        tags: tags ?? this.tags,
        status: status ?? this.status,
        workKey: workKey ?? this.workKey,
        lastEpisodeUrl: lastEpisodeUrl ?? this.lastEpisodeUrl,
        lastEpisodeTitle: lastEpisodeTitle ?? this.lastEpisodeTitle,
        readAt: readAt ?? this.readAt,
      );

  Map<String, dynamic> toJson() => {
        'siteId': siteId,
        'title': title,
        'url': url,
        'time': time,
        if (tags.isNotEmpty) 'tags': tags,
        if (status != ReadStatus.none) 'status': status.name,
        if (workKey != null) 'workKey': workKey,
        if (lastEpisodeUrl != null) 'lastEpisodeUrl': lastEpisodeUrl,
        if (lastEpisodeTitle != null) 'lastEpisodeTitle': lastEpisodeTitle,
        if (readAt != 0) 'readAt': readAt,
      };

  factory PageEntry.fromJson(Map<String, dynamic> j) => PageEntry(
        siteId: j['siteId'] as String,
        title: (j['title'] ?? '') as String,
        url: j['url'] as String,
        time: (j['time'] ?? 0) as int,
        tags: [for (final t in (j['tags'] ?? const []) as List) t as String],
        status: ReadStatus.parse(j['status']),
        workKey: j['workKey'] as String?,
        lastEpisodeUrl: j['lastEpisodeUrl'] as String?,
        lastEpisodeTitle: j['lastEpisodeTitle'] as String?,
        readAt: (j['readAt'] ?? 0) as int,
      );
}
