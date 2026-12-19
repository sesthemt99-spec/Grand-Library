import 'package:shared_preferences/shared_preferences.dart';

/// 자가 업데이트 저장소 — 모든 키는 `grand_library_updater:` 로 격리해요.
/// (다른 기능 · 다른 앱 업데이트 설정과 섞이지 않게, 예전 `update.*` 키는 한 번 옮겨요)
class UpdaterStore {
  static const ns = 'grand_library_updater:';
  static const etagKey = '${ns}etag';
  static const bodyKey = '${ns}latest_body';
  static const lastCheckKey = '${ns}last_check_ms';
  static const cooldownKey = '${ns}cooldown_until_ms';
  static const cooldownReasonKey = '${ns}cooldown_reason';
  static const skipKey = '${ns}skip_version';

  /// 예전(v1.18.x) 키
  static const legacySkipKey = 'update.skipVersion';
  static const legacyLastCheckKey = 'update.lastCheckMs';

  final SharedPreferences p;
  UpdaterStore(this.p) {
    _migrate();
  }

  static Future<UpdaterStore> open() async =>
      UpdaterStore(await SharedPreferences.getInstance());

  void _migrate() {
    final skip = p.getString(legacySkipKey);
    if (skip != null) {
      if (p.getString(skipKey) == null) p.setString(skipKey, skip);
      p.remove(legacySkipKey);
    }
    final last = p.getInt(legacyLastCheckKey);
    if (last != null) {
      if (p.getInt(lastCheckKey) == null) p.setInt(lastCheckKey, last);
      p.remove(legacyLastCheckKey);
    }
  }

  // ----- ETag 캐시 (If-None-Match) -----
  String? get etag => p.getString(etagKey);
  String? get cachedBody => p.getString(bodyKey);

  void saveResponse(String? etag, String body) {
    if (etag == null || etag.isEmpty) {
      p.remove(etagKey);
    } else {
      p.setString(etagKey, etag);
    }
    p.setString(bodyKey, body);
  }

  void clearCache() {
    p.remove(etagKey);
    p.remove(bodyKey);
  }

  // ----- 마지막 확인 (자동 확인 간격) -----
  DateTime? get lastCheck {
    final v = p.getInt(lastCheckKey);
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  set lastCheck(DateTime? t) => t == null
      ? p.remove(lastCheckKey)
      : p.setInt(lastCheckKey, t.millisecondsSinceEpoch);

  // ----- 403/429 쿨다운 -----
  DateTime? get cooldownUntil {
    final v = p.getInt(cooldownKey);
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  String? get cooldownReason => p.getString(cooldownReasonKey);

  void setCooldown(DateTime until, String reason) {
    p.setInt(cooldownKey, until.millisecondsSinceEpoch);
    p.setString(cooldownReasonKey, reason);
  }

  void clearCooldown() {
    p.remove(cooldownKey);
    p.remove(cooldownReasonKey);
  }

  // ----- 건너뛴 버전 -----
  String? get skippedVersion => p.getString(skipKey);
  set skippedVersion(String? v) =>
      v == null ? p.remove(skipKey) : p.setString(skipKey, v);
}

/// 403/429 응답의 쿨다운 끝 시각.
/// `Retry-After`(초 또는 HTTP 날짜) → `X-RateLimit-Reset`(epoch 초) → 기본 [fallback].
DateTime cooldownUntilFrom(Map<String, String> headers, DateTime now,
    {Duration fallback = const Duration(minutes: 15),
    Duration max = const Duration(hours: 6)}) {
  DateTime? until;
  final ra = headers['retry-after']?.trim();
  if (ra != null && ra.isNotEmpty) {
    final secs = int.tryParse(ra);
    if (secs != null) {
      until = now.add(Duration(seconds: secs < 0 ? 0 : secs));
    } else {
      try {
        until = HttpDateParser.parse(ra);
      } catch (_) {}
    }
  }
  if (until == null) {
    final reset = int.tryParse(headers['x-ratelimit-reset']?.trim() ?? '');
    if (reset != null) {
      until = DateTime.fromMillisecondsSinceEpoch(reset * 1000);
    }
  }
  until ??= now.add(fallback);
  if (until.isBefore(now)) until = now.add(const Duration(seconds: 30));
  final cap = now.add(max);
  return until.isAfter(cap) ? cap : until;
}

/// RFC 7231 HTTP 날짜 (dart:io HttpDate 와 같은 규칙, 테스트에서 dart:io 없이도)
class HttpDateParser {
  static const _months = {
    'Jan': 1,
    'Feb': 2,
    'Mar': 3,
    'Apr': 4,
    'May': 5,
    'Jun': 6,
    'Jul': 7,
    'Aug': 8,
    'Sep': 9,
    'Oct': 10,
    'Nov': 11,
    'Dec': 12,
  };

  /// "Sun, 06 Nov 1994 08:49:37 GMT"
  static DateTime parse(String s) {
    final m =
        RegExp(r'^\w{3}, (\d{2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$')
            .firstMatch(s.trim());
    if (m == null || !_months.containsKey(m.group(2))) {
      throw FormatException('HTTP 날짜가 아니에요: $s');
    }
    return DateTime.utc(
      int.parse(m.group(3)!),
      _months[m.group(2)]!,
      int.parse(m.group(1)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      int.parse(m.group(6)!),
    );
  }
}
