/// 웹 뷰어의 '사이트 안 뒤로/앞으로'와 '목록으로 돌아가기'를 위한 순수 함수.
///
/// 웹뷰 기록(back-forward list)을 통째로 받아 어디로 갈지 정합니다.
/// - 같은 주소가 겹친 항목, 자동으로 다른 주소로 넘겨 버리는 중간 페이지(리다이렉트),
///   about:blank 같은 빈 항목은 건너뛰어요. 그런 항목으로 '뒤로' 가면 곧바로 다시
///   앞으로 튕겨서 뒤로가기가 막힌 것처럼 보였어요.
/// - '목록으로 돌아가기'는 지금이 회차(뷰어) 화면이면 가장 가까운 이전 작품 목록 화면으로.
library;

import '../models.dart';
import 'url_utils.dart';

/// 기록 비교용 주소: #조각 제거, 끝 '/' 제거, 호스트 소문자
String historyKey(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return url;
  final n = u.removeFragment().replace(host: u.host.toLowerCase());
  var s = n.toString();
  if (n.path.endsWith('/') && !n.hasQuery && s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

bool _isWeb(String url) {
  final s = Uri.tryParse(url)?.scheme;
  return s == 'http' || s == 'https';
}

/// 뒤로(back=true) 또는 앞으로 갈 기록 위치. 갈 곳이 없으면 null.
/// [skip]: 자동 리다이렉트로 확인된 중간 페이지 (historyKey 기준)
int? smartHistoryTarget(
  List<String> urls,
  int current, {
  required bool back,
  Set<String> skip = const {},
}) {
  if (current < 0 || current >= urls.length) return null;
  final here = historyKey(urls[current]);
  final step = back ? -1 : 1;
  for (var i = current + step; i >= 0 && i < urls.length; i += step) {
    final u = urls[i];
    if (!_isWeb(u)) continue;
    final k = historyKey(u);
    if (k == here || skip.contains(k)) continue;
    return i;
  }
  return null;
}

final _episodeSegment = RegExp(
    r'^(viewer|view|read|reader|episode|chapter|ep)$',
    caseSensitive: false);

/// 회차(작품 내용을 보는) 화면인지. 아니면 목록 · 탐색 화면으로 봅니다.
/// 서비스별 주소 규칙 + 일반 규칙.
/// [rules]가 있으면 사이트 규칙이 먼저예요 (커스텀 사이트 등).
bool isEpisodeUrl(String url, {SiteRules? rules}) {
  final byRule = rules?.isEpisode(url);
  if (byRule != null) return byRule;
  final u = Uri.tryParse(url);
  if (u == null || u.host.isEmpty) return false;
  final host = u.host.toLowerCase();
  final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
  final q = u.queryParameters;

  // 네이버웹툰: /webtoon/detail?titleId=..&no=.. (목록은 /webtoon/list)
  if (host.endsWith('comic.naver.com')) {
    return segs.isNotEmpty && segs.last == 'detail' && q.containsKey('no');
  }
  // 레진: /ko/comic/{작품}/{회차} (목록은 /ko/comic/{작품})
  if (host.endsWith('lezhin.com')) {
    final i = segs.indexOf('comic');
    return i >= 0 && segs.length >= i + 3;
  }
  // 리디: view.ridibooks.com 등 뷰어 전용 호스트
  if (host.startsWith('view.') || host.startsWith('viewer.')) return true;

  // 일반: 경로에 viewer/read/episode/chapter 등이 있거나, 회차 번호 매개변수
  if (segs.any(_episodeSegment.hasMatch)) return true;
  const epParams = {'episodeId', 'episode_id', 'chapterId', 'chapter_id', 'no'};
  return q.keys.any(epParams.contains) &&
      !segs.any((s) => s == 'list' || s == 'episodes');
}

/// '목록으로 돌아가기'로 갈 기록 위치. null이면 뷰어를 닫아요.
/// - 지금이 회차 화면이면: 그 앞쪽 기록 중 가장 가까운 목록 화면.
///   [accept]로 후보를 거릅니다 (같은 사이트이고 로그인·결제 같은 일회용 페이지가
///   아닌 것: 보통 url_utils의 isResumableUrl)
/// - 지금이 이미 목록 · 탐색 화면이거나, 앞쪽에 목록 화면이 없으면: null
int? listReturnTarget(
  List<String> urls,
  int current, {
  required bool Function(String url) accept,
  Set<String> skip = const {},
  SiteRules? rules,
}) {
  if (current < 0 || current >= urls.length) return null;
  if (!isEpisodeUrl(urls[current], rules: rules)) return null;
  final here = historyKey(urls[current]);
  for (var i = current - 1; i >= 0; i--) {
    final u = urls[i];
    if (!_isWeb(u) || !accept(u)) continue;
    final k = historyKey(u);
    if (k == here || skip.contains(k)) continue;
    if (!isEpisodeUrl(u, rules: rules)) return i;
  }
  return null;
}

/// 자동 리다이렉트로 보이는 이동인지: 사용자가 누르지 않았고(제스처 없음),
/// 앞 페이지를 다 불러온 지 [quickMs] 안에 다른 주소로 넘어가면 앞 페이지를
/// '거쳐 가는 페이지'로 봐요.
/// (서버 3xx 리다이렉트는 기록에 남지 않아서 따로 볼 필요가 없어요.)
bool looksLikeAutoRedirect({
  required bool? hasGesture,
  required int msSinceLoadStop,
  int quickMs = 1200,
}) {
  if (hasGesture == true) return false;
  return msSinceLoadStop >= 0 && msSinceLoadStop < quickMs;
}

/// 작품 키: 같은 작품의 목록 화면과 회차 화면을 같은 키로 묶어요.
/// 북마크(작품)에 '마지막 본 화'를 이어 붙일 때 씁니다. 모르면 null.
/// 형식: '기준도메인:키' (예: 'naver.com:183559')
String? workKeyOf(String url, {SiteRules? rules}) {
  final u = Uri.tryParse(url);
  if (u == null || u.host.isEmpty) return null;
  final base = baseDomain(u.host);
  String? key = rules?.workKey(url);
  if (key == null) {
    final host = u.host.toLowerCase();
    final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
    final q = u.queryParameters;
    String? after(String seg) {
      final i = segs.indexOf(seg);
      return (i >= 0 && i + 1 < segs.length) ? segs[i + 1] : null;
    }

    if (host.endsWith('comic.naver.com')) {
      key = q['titleId'];
    } else if (host.endsWith('lezhin.com')) {
      key = after('comic');
    } else if (host.endsWith('webtoon.kakao.com')) {
      key = after('content') ?? after('viewer'); // 작품 이름 조각(slug)
    } else if (host.endsWith('page.kakao.com')) {
      key = after('content');
    } else {
      const params = [
        'titleId',
        'title_id',
        'seriesId',
        'series_id',
        'comicId',
        'comic_id',
        'productNo',
        'bookId',
        'book_id',
        'workId',
      ];
      for (final p in params) {
        if ((q[p] ?? '').isNotEmpty) {
          key = q[p];
          break;
        }
      }
      key ??= after('titles') ??
          after('series') ??
          after('comic') ??
          after('webtoon') ??
          after('work') ??
          after('works');
    }
  }
  if (key == null || key.isEmpty) return null;
  return '$base:$key';
}

/// 깨진(404 · 차단 · 광고) 주소에 닿았을 때 자동으로 정상 페이지로 되돌릴지.
/// - 뒤로/앞으로 누른 직후(8초 안)에 생긴 일
/// - 이미 깨졌거나 거쳐 가는 페이지로 알려진 주소
/// - 전에 잘 열렸던 주소가 다시 열 때 404 (일회용 중간 주소)
/// - 이 서비스 밖(광고 등) 주소
/// 그 밖(사용자가 링크를 눌러 처음 간 주소의 404)은 안내만 해요.
bool shouldAutoRecover({
  required int msSinceBackIntent,
  required bool knownBad,
  required bool loadedOkBefore,
  required bool crossSite,
}) =>
    (msSinceBackIntent >= 0 && msSinceBackIntent < 8000) ||
    knownBad ||
    loadedOkBefore ||
    crossSite;

/// 복구할 곳 (한 단계씩): 건너뛰어 여러 칸을 점프하지 않아요.
/// - 깨진 주소가 아직 기록에 들어오기 전이라 지금 위치가 깨진 주소가 아니면 그대로 머묾(steps: 0)
/// - 지금 위치가 깨진 주소면 바로 앞 칸(-1)
/// - 앞 칸이 없으면 마지막 정상 페이지, 그것도 없으면 서비스 첫 화면
({int? steps, String? url}) recoveryDestination({
  required List<String> urls,
  required int current,
  required String lastGood,
  required String home,
  String badUrl = '',
}) {
  final valid = current >= 0 && current < urls.length;
  final here = valid ? historyKey(urls[current]) : '';
  final bad = badUrl.isEmpty ? '' : historyKey(badUrl);
  if (valid && bad.isNotEmpty && here != bad) return (steps: 0, url: null);
  if (valid && current > 0) return (steps: -1, url: null);
  if (lastGood.isNotEmpty && historyKey(lastGood) != bad) {
    return (steps: null, url: lastGood);
  }
  return (steps: null, url: home);
}

/// 뒤로 한 칸 간 직후, 사용자 조작 없이 방금 떠난 주소로 곧장 되돌아가려는 이동인지.
/// (열리자마자 다음 주소로 넘기는 중간 페이지) → 막고 그 자리에 머물러요.
/// 한 번 더 ‹를 누르면 그 앞으로 한 칸 가요.
bool isBounceBack({
  required int msSinceBackIntent,
  required bool? hasGesture,
  required String targetUrl,
  required String leftUrl,
  int windowMs = 2500,
}) =>
    msSinceBackIntent >= 0 &&
    msSinceBackIntent < windowMs &&
    hasGesture != true &&
    leftUrl.isNotEmpty &&
    historyKey(targetUrl) == historyKey(leftUrl);

/// 페이지 이름: 제목이 있으면 제목, 없으면 '도메인/마지막 경로'
String pageLabel(String? title, String url) {
  final t = (title ?? '').trim();
  if (t.isNotEmpty && t != url && !t.startsWith('http')) return t;
  final u = Uri.tryParse(url);
  if (u == null || u.host.isEmpty) return url;
  final host = u.host.startsWith('www.') ? u.host.substring(4) : u.host;
  final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
  return segs.isEmpty ? host : '$host/${segs.last}'; // pathSegments는 이미 풀린 값
}

/// '돌아가기' 버튼 이름.
/// - 회차 화면이라 기록 안의 작품 목록으로 갈 때: 그 목록 페이지 이름
///   (제목이 없으면 도메인/경로, 그것도 없으면 '목록')
/// - 뷰어를 닫고 사이트 밖 이전 화면으로 갈 때: 진입한 화면 이름
///   (서비스 목록 · 북마크 · 최근 기록 · 서재, 또는 외부에서 들어온 경우 그 제목)
///   이 없을 때만 '이전 화면'
String returnButtonLabel({
  String? targetTitle,
  String? targetUrl,
  String? previousScreen,
}) {
  if (targetUrl != null && targetUrl.isNotEmpty) {
    final l = pageLabel(targetTitle, targetUrl).trim();
    return l.isEmpty ? '목록' : l;
  }
  final p = (previousScreen ?? '').trim();
  return p.isEmpty ? '이전 화면' : p;
}
