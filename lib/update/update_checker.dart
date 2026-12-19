import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../app_info.dart';
import 'update_state.dart';
import 'updater_store.dart';

/// GitHub Releases 로 새 버전 확인.
///
/// - 현재 버전: [appVersion] (pubspec.yaml 버전과 같음 — 테스트가 확인. 설치된 APK의
///   versionName도 이 값이라 package_info_plus 없이 같은 결과)
/// - 최신 버전: `releases/latest` 의 `tag_name` (예: v1.18.0)
/// - 그 릴리스에 `.apk` 파일이 있어야 '새 버전 있음'
const String updateRepo = 'sesthemt99-spec/Grand-Library';
final Uri latestReleaseApi =
    Uri.parse('https://api.github.com/repos/$updateRepo/releases/latest');

/// "v1.18.0" · "1.18.0+40" · "1.18" → [1, 18, 0]. 숫자가 아니면 null.
List<int>? parseVersion(String s) {
  var v = s.trim();
  if (v.startsWith('v') || v.startsWith('V')) v = v.substring(1);
  v = v.split('+').first.split('-').first;
  final parts = v.split('.');
  if (parts.isEmpty || parts.length > 4) return null;
  final out = <int>[];
  for (final p in parts) {
    final n = int.tryParse(p);
    if (n == null || n < 0) return null;
    out.add(n);
  }
  while (out.length < 3) {
    out.add(0);
  }
  return out;
}

/// RC · 베타 · 알파 · pre 태그 (v1.20.0-rc.1, 1.20.0-beta 등)
bool isPrereleaseTag(String tag) =>
    RegExp(r'^v?\d+(\.\d+)*-', caseSensitive: false).hasMatch(tag.trim());

/// a > b 면 양수, 같으면 0, 작으면 음수. 읽을 수 없으면 0 (= 새 버전 아님)
int compareVersions(String a, String b) {
  final x = parseVersion(a), y = parseVersion(b);
  if (x == null || y == null) return 0;
  for (var i = 0; i < 4; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

class ReleaseAsset {
  final String name;
  final String url; // browser_download_url
  final int size;
  const ReleaseAsset(this.name, this.url, this.size);
}

class ReleaseInfo {
  final String tag;
  final String name;
  final String body;
  final String htmlUrl;
  final ReleaseAsset? apk;

  /// 같은 릴리스에 올라간 `<apk>.sha256` (있으면 받은 파일 확인에 사용)
  final ReleaseAsset? sha256;
  const ReleaseInfo({
    required this.tag,
    required this.name,
    required this.body,
    required this.htmlUrl,
    this.apk,
    this.sha256,
  });

  String get version => tag.startsWith('v') ? tag.substring(1) : tag;

  static ReleaseInfo? fromJson(Object? j) {
    if (j is! Map) return null;
    final tag = j['tag_name'];
    if (tag is! String || tag.isEmpty) return null;
    if (j['draft'] == true || j['prerelease'] == true) return null;
    // RC · 베타 태그(v1.20.0-rc.1 등)는 정식 업데이트 계산에 섞지 않아요
    if (isPrereleaseTag(tag)) return null;
    ReleaseAsset? apk, sha;
    final assets = j['assets'];
    if (assets is List) {
      for (final a in assets) {
        if (a is! Map) continue;
        final name = a['name'], url = a['browser_download_url'];
        if (name is! String || url is! String) continue;
        final size = a['size'] is int ? a['size'] as int : 0;
        final lower = name.toLowerCase();
        if (lower.endsWith('.apk') && apk == null) {
          apk = ReleaseAsset(name, url, size);
        } else if (lower.endsWith('.apk.sha256')) {
          sha = ReleaseAsset(name, url, size);
        }
      }
    }
    // .sha256 은 고른 APK 짝일 때만
    if (sha != null && apk != null && sha.name != '${apk.name}.sha256') {
      sha = null;
    }
    return ReleaseInfo(
      tag: tag,
      name: j['name'] is String ? j['name'] as String : tag,
      body: j['body'] is String ? j['body'] as String : '',
      htmlUrl: j['html_url'] is String ? j['html_url'] as String : '',
      apk: apk,
      sha256: apk == null ? null : sha,
    );
  }
}

/// 릴리스 노트(마크다운) → 다이얼로그용 짧은 요약
String summarizeNotes(String body, {int maxLines = 10, int maxChars = 700}) {
  final lines = <String>[];
  var chars = 0;
  var truncated = false;
  for (var raw in const LineSplitter().convert(body)) {
    var l = raw.trim();
    if (l.isEmpty) continue;
    if (l.startsWith('```')) continue;
    l = l
        .replaceFirst(RegExp(r'^#{1,6}\s*'), '')
        .replaceFirst(RegExp(r'^[-*+]\s+'), '• ')
        .replaceAll(RegExp(r'\*\*|__|`'), '')
        .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m.group(1)!);
    if (l.isEmpty) continue;
    if (lines.length >= maxLines || chars + l.length > maxChars) {
      truncated = true;
      break;
    }
    lines.add(l);
    chars += l.length;
  }
  return lines.join('\n') + (truncated ? '\n…' : '');
}

/// 확인 결과
class UpdateCheckResult {
  /// available · upToDate · failed (자동 확인 간격 안이면 idle)
  final UpdatePhase phase;
  final ReleaseInfo? release;
  final UpdateErrorCode? error;
  final String? message;

  /// 새 버전이지만 '이 버전 건너뛰기'로 넘긴 버전 (자동 확인에서만)
  final bool skipped;

  /// 304 Not Modified (ETag 캐시로 답함)
  final bool fromCache;

  /// 쿨다운이 끝나는 시각 (rateLimited 일 때)
  final DateTime? retryAt;

  const UpdateCheckResult(
    this.phase, {
    this.release,
    this.error,
    this.message,
    this.skipped = false,
    this.fromCache = false,
    this.retryAt,
  });

  bool get throttled => phase == UpdatePhase.idle;
}

/// HTTP GET 결과 (테스트에서 바꿔 끼울 수 있게 단순화). 헤더 이름은 소문자.
class HttpResult {
  final int status;
  final String body;
  final Map<String, String> headers;
  const HttpResult(this.status, this.body, [this.headers = const {}]);
}

typedef HttpGet = Future<HttpResult> Function(Uri url,
    {Map<String, String> headers});

/// 연결 실패는 [UpdateFailure] (network · timeout) 로 던져요
Future<HttpResult> defaultHttpGet(Uri url,
    {Map<String, String> headers = const {}}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await client.getUrl(url);
    req.headers
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
      ..set('X-GitHub-Api-Version', '2022-11-28')
      ..set(HttpHeaders.userAgentHeader, 'GrandLibrary/$appVersion');
    headers.forEach(req.headers.set);
    final res = await req.close().timeout(const Duration(seconds: 12));
    final body = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 12));
    final h = <String, String>{};
    res.headers.forEach((k, v) => h[k.toLowerCase()] = v.join(','));
    return HttpResult(res.statusCode, body, h);
  } on TimeoutException {
    throw const UpdateFailure(UpdateErrorCode.timeout);
  } on SocketException catch (e) {
    throw UpdateFailure(UpdateErrorCode.network, e.osError?.message);
  } on HttpException catch (e) {
    throw UpdateFailure(UpdateErrorCode.network, e.message);
  } on HandshakeException {
    throw const UpdateFailure(UpdateErrorCode.network, 'TLS');
  } finally {
    client.close(force: true);
  }
}

/// GitHub `releases/latest` 확인.
/// - `If-None-Match` 로 ETag 캐시 → 304 면 저장해 둔 본문으로 답해요 (호출 제한에도 덜 걸림)
/// - 403/429 호출 제한: `Retry-After` / `X-RateLimit-Reset` 까지 쿨다운 — 그동안은 네트워크를 쓰지 않아요
/// - 모든 키는 `grand_library_updater:` 로 격리 ([UpdaterStore])
/// - 예외를 밖으로 던지지 않아요 (앱 사용을 방해하지 않게)
class UpdateChecker {
  /// 자동 확인은 이 간격보다 자주 하지 않아요 (GitHub 비로그인 호출은 시간당 60회)
  static const autoInterval = Duration(hours: 3);

  final HttpGet get;
  final String currentVersion;
  final DateTime Function() now;

  UpdateChecker({
    HttpGet? get,
    this.currentVersion = appVersion,
    DateTime Function()? now,
  })  : get = get ?? defaultHttpGet,
        now = now ?? DateTime.now;

  static final instance = UpdateChecker();

  Future<String?> skippedVersion() async =>
      (await UpdaterStore.open()).skippedVersion;

  Future<void> skip(String version) async =>
      (await UpdaterStore.open()).skippedVersion = version;

  /// [manual]: 설정의 '업데이트 확인' — 자동 간격 · 건너뛴 버전은 무시 (쿨다운은 지켜요)
  Future<UpdateCheckResult> check({bool manual = false}) async {
    final store = await UpdaterStore.open();
    final t = now();
    // 호출 제한 쿨다운 중이면 네트워크를 쓰지 않아요 (수동 확인도)
    final cool = store.cooldownUntil;
    if (cool != null) {
      if (t.isBefore(cool)) return _rateLimited(cool, t);
      store.clearCooldown();
    }
    if (!manual) {
      final last = store.lastCheck;
      if (last != null && t.difference(last) < autoInterval) {
        return const UpdateCheckResult(UpdatePhase.idle);
      }
    }
    final etag = store.etag;
    final cached = store.cachedBody;
    HttpResult r;
    try {
      r = await get(latestReleaseApi, headers: {
        if (etag != null && cached != null) 'If-None-Match': etag,
      });
    } on UpdateFailure catch (e) {
      return UpdateCheckResult(UpdatePhase.failed,
          error: e.code, message: e.code.message);
    } on TimeoutException {
      return const UpdateCheckResult(UpdatePhase.failed,
          error: UpdateErrorCode.timeout,
          message: '응답이 너무 늦어요. 잠시 후 다시 시도해 주세요.');
    } catch (_) {
      return UpdateCheckResult(UpdatePhase.failed,
          error: UpdateErrorCode.network,
          message: UpdateErrorCode.network.message);
    }

    if (_isRateLimit(r)) {
      final until = cooldownUntilFrom(r.headers, t);
      store.setCooldown(until, 'HTTP ${r.status}');
      return _rateLimited(until, t);
    }

    var fromCache = false;
    String body;
    if (r.status == 304 && cached != null) {
      body = cached;
      fromCache = true;
    } else if (r.status == 404) {
      store.lastCheck = t;
      store.clearCache();
      return const UpdateCheckResult(UpdatePhase.upToDate,
          message: '아직 올라온 릴리스가 없어요.');
    } else if (r.status != 200) {
      return UpdateCheckResult(UpdatePhase.failed,
          error: UpdateErrorCode.httpError,
          message: '업데이트 정보를 받지 못했어요 (HTTP ${r.status}).');
    } else {
      body = r.body;
    }

    ReleaseInfo? rel;
    try {
      rel = ReleaseInfo.fromJson(jsonDecode(body));
    } catch (_) {
      rel = null;
    }
    if (rel == null || parseVersion(rel.tag) == null) {
      if (fromCache) store.clearCache(); // 이상한 캐시는 버리고 다음엔 새로
      return const UpdateCheckResult(UpdatePhase.failed,
          error: UpdateErrorCode.invalidResponse, message: '업데이트 정보를 읽지 못했어요.');
    }
    if (!fromCache) store.saveResponse(r.headers['etag'], body);
    store.lastCheck = t;

    if (compareVersions(rel.version, currentVersion) <= 0) {
      return UpdateCheckResult(UpdatePhase.upToDate,
          release: rel, fromCache: fromCache);
    }
    if (rel.apk == null) {
      return UpdateCheckResult(UpdatePhase.failed,
          release: rel,
          error: UpdateErrorCode.noApkAsset,
          fromCache: fromCache,
          message: '${rel.tag}이 나왔지만 아직 APK 파일이 준비되지 않았어요.');
    }
    final skipped = !manual && store.skippedVersion == rel.version;
    return UpdateCheckResult(UpdatePhase.available,
        release: rel, skipped: skipped, fromCache: fromCache);
  }

  static bool _isRateLimit(HttpResult r) {
    if (r.status == 429) return true;
    if (r.status != 403) return false;
    return r.headers['x-ratelimit-remaining'] == '0' ||
        r.headers.containsKey('retry-after') ||
        r.body.toLowerCase().contains('rate limit');
  }

  UpdateCheckResult _rateLimited(DateTime until, DateTime t) {
    final mins = until.difference(t).inMinutes;
    final when = mins >= 1 ? '$mins분 뒤' : '잠시 후';
    return UpdateCheckResult(UpdatePhase.failed,
        error: UpdateErrorCode.rateLimited,
        retryAt: until,
        message: 'GitHub 확인 횟수 제한에 걸렸어요. $when 다시 확인해 주세요.');
  }
}
