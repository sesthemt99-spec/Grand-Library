import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../app_info.dart';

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

enum UpdateStatus {
  /// 새 버전 + APK 있음
  available,

  /// 최신 버전 사용 중
  upToDate,

  /// 새 버전이지만 '이 버전 건너뛰기'로 넘긴 버전 (자동 확인에서만)
  skipped,

  /// 새 버전이지만 APK 파일이 아직 없음 (빌드 중 등)
  noApk,

  /// 최근에 확인해서 이번엔 건너뜀 (자동 확인에서만)
  throttled,

  /// 호출 제한 (GitHub API rate limit)
  rateLimited,

  /// 네트워크 · 서버 오류
  error,
}

class UpdateResult {
  final UpdateStatus status;
  final ReleaseInfo? release;
  final String? message;
  const UpdateResult(this.status, {this.release, this.message});
}

/// HTTP GET 결과 (테스트에서 바꿔 끼울 수 있게 단순화)
class HttpResult {
  final int status;
  final String body;
  final Map<String, String> headers;
  const HttpResult(this.status, this.body, [this.headers = const {}]);
}

typedef HttpGet = Future<HttpResult> Function(Uri url);

Future<HttpResult> defaultHttpGet(Uri url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await client.getUrl(url);
    req.headers
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
      ..set('X-GitHub-Api-Version', '2022-11-28')
      ..set(HttpHeaders.userAgentHeader, 'GrandLibrary/$appVersion');
    final res = await req.close().timeout(const Duration(seconds: 12));
    final body = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 12));
    final headers = <String, String>{};
    res.headers.forEach((k, v) => headers[k.toLowerCase()] = v.join(','));
    return HttpResult(res.statusCode, body, headers);
  } finally {
    client.close(force: true);
  }
}

class UpdateChecker {
  static const skipKey = 'update.skipVersion';
  static const lastCheckKey = 'update.lastCheckMs';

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
      (await SharedPreferences.getInstance()).getString(skipKey);

  Future<void> skip(String version) async =>
      (await SharedPreferences.getInstance()).setString(skipKey, version);

  /// [manual]: 설정의 '업데이트 확인' 버튼 — 간격 · 건너뛴 버전 무시, 오류 문구 채움.
  /// 예외를 밖으로 던지지 않아요 (앱 사용을 방해하지 않게).
  Future<UpdateResult> check({bool manual = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (!manual) {
      final last = prefs.getInt(lastCheckKey);
      if (last != null &&
          now().difference(DateTime.fromMillisecondsSinceEpoch(last)) <
              autoInterval) {
        return const UpdateResult(UpdateStatus.throttled);
      }
    }
    HttpResult r;
    try {
      r = await get(latestReleaseApi);
    } catch (e) {
      return const UpdateResult(UpdateStatus.error,
          message: '업데이트 서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요.');
    }
    if (r.status == 403 || r.status == 429) {
      final remaining = r.headers['x-ratelimit-remaining'];
      if (r.status == 429 ||
          remaining == '0' ||
          r.body.contains('rate limit')) {
        final reset = int.tryParse(r.headers['x-ratelimit-reset'] ?? '');
        var when = '잠시 후';
        if (reset != null) {
          final mins = DateTime.fromMillisecondsSinceEpoch(reset * 1000)
              .difference(now())
              .inMinutes;
          if (mins > 0) when = '$mins분 뒤';
        }
        return UpdateResult(UpdateStatus.rateLimited,
            message: 'GitHub 확인 횟수 제한에 걸렸어요. $when 다시 확인해 주세요.');
      }
    }
    if (r.status == 404) {
      await prefs.setInt(lastCheckKey, now().millisecondsSinceEpoch);
      return const UpdateResult(UpdateStatus.upToDate,
          message: '아직 올라온 릴리스가 없어요.');
    }
    if (r.status != 200) {
      return UpdateResult(UpdateStatus.error,
          message: '업데이트 정보를 받지 못했어요 (HTTP ${r.status}).');
    }
    ReleaseInfo? rel;
    try {
      rel = ReleaseInfo.fromJson(jsonDecode(r.body));
    } catch (_) {
      rel = null;
    }
    if (rel == null || parseVersion(rel.tag) == null) {
      return const UpdateResult(UpdateStatus.error,
          message: '업데이트 정보를 읽지 못했어요.');
    }
    await prefs.setInt(lastCheckKey, now().millisecondsSinceEpoch);
    if (compareVersions(rel.version, currentVersion) <= 0) {
      return UpdateResult(UpdateStatus.upToDate, release: rel);
    }
    if (rel.apk == null) {
      return UpdateResult(UpdateStatus.noApk,
          release: rel, message: '${rel.tag}이 나왔지만 아직 APK 파일이 준비되지 않았어요.');
    }
    if (!manual && prefs.getString(skipKey) == rel.version) {
      return UpdateResult(UpdateStatus.skipped, release: rel);
    }
    return UpdateResult(UpdateStatus.available, release: rel);
  }
}
