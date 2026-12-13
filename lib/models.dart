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
    url: 'https://mangamillion.shueisha.co.jp/en/manga-list',
    description: '슈에이샤 공식 (영문)',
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
    url: 'https://ridibooks.com/webtoon/recommendation',
    description: '웹툰 · 만화 · 전자책',
    color: 0xFF1F8CE6,
  ),
  Site(
    id: 'mangaplus',
    name: 'MANGA Plus',
    url: 'https://mangaplus.shueisha.co.jp',
    description: '점프 연재작 동시 공개 (영문)',
    color: 0xFFD6001C,
  ),
];

class PageEntry {
  final String siteId;
  final String title;
  final String url;
  final int time;

  const PageEntry({
    required this.siteId,
    required this.title,
    required this.url,
    required this.time,
  });

  Map<String, dynamic> toJson() =>
      {'siteId': siteId, 'title': title, 'url': url, 'time': time};

  factory PageEntry.fromJson(Map<String, dynamic> j) => PageEntry(
        siteId: j['siteId'] as String,
        title: (j['title'] ?? '') as String,
        url: j['url'] as String,
        time: (j['time'] ?? 0) as int,
      );
}
