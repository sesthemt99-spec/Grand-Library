import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';

/// 웹 북마크 새 회차 확인 (사용자가 누를 때만, 자동 백그라운드 확인 없음).
///
/// 북마크한 작품 목록 페이지를 한 번씩 받아, 회차처럼 보이는 링크 묶음의 '지문'을 만들어
/// 지난번과 비교해요. 달라졌으면 'N' 배지. 처음 확인은 기준만 저장해요.
/// - 한 번에 3개씩, 페이지당 12초 · 2MB까지만 받아요
/// - 오류 · 시간 초과는 조용히 건너뛰어요 (배지 그대로, 다음에 다시)
/// - 스크립트로만 목록을 그리는 사이트는 회차 링크가 안 보여 '확인 불가'로 세요
/// - 북마크를 열면 그 작품의 N 배지는 사라져요

/// 회차 링크처럼 보이는지 (주소 모양)
final _episodeLike = RegExp(
  r'(episode|viewer|detail|chapter|/ep\b|/ep[-_/]?\d|[?&](no|ep|episode|chapter|seq|id)=\d|/\d{2,}(/|$|\?)|화)',
  caseSensitive: false,
);

/// HTML에서 회차 링크 지문. 같은 사이트의 회차 모양 링크가 2개 미만이면 null (판단 못 함).
String? episodeSignature(String html, Uri base) {
  final hrefs = <String>{};
  for (final m in RegExp(r'''<a\b[^>]*?\bhref\s*=\s*["']([^"'#]+)''',
          caseSensitive: false)
      .allMatches(html)) {
    var raw = m.group(1)!.trim().replaceAll('&amp;', '&');
    if (raw.startsWith('javascript:') || raw.startsWith('mailto:')) continue;
    Uri u;
    try {
      u = base.resolve(raw);
    } catch (_) {
      continue;
    }
    if (u.host != base.host) continue;
    final s = u.replace(fragment: '').toString();
    if (s == base.toString()) continue;
    if (!_episodeLike.hasMatch(Uri.decodeFull('${u.path}?${u.query}'))) {
      continue;
    }
    hrefs.add(s);
  }
  if (hrefs.length < 2) return null;
  final sorted = hrefs.toList()..sort();
  final digest = sha1.convert(utf8.encode(sorted.join('\n'))).toString();
  return '${sorted.length}:${digest.substring(0, 16)}';
}

class UpdateCheckSummary {
  final int checked;
  final int newCount;
  final int unknown; // 회차 링크를 못 찾음
  final int failed; // 네트워크 · 서버 오류
  const UpdateCheckSummary(
      this.checked, this.newCount, this.unknown, this.failed);

  String get message => [
        '$checked개 확인',
        if (newCount > 0) '새 회차 $newCount개',
        if (newCount == 0) '새 회차 없음',
        if (unknown > 0) '확인 불가 $unknown개',
        if (failed > 0) '연결 실패 $failed개',
      ].join(' · ');
}

typedef PageFetcher = Future<String?> Function(Uri url);

/// 페이지 받기 (모바일 크롬처럼, 12초 · 2MB 제한). 실패하면 null.
Future<String?> defaultPageFetch(Uri url) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36';
  try {
    final req = await client.getUrl(url);
    final res = await req.close().timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) return null;
    final bytes = <int>[];
    await for (final chunk in res.timeout(const Duration(seconds: 12))) {
      bytes.addAll(chunk);
      if (bytes.length > 2 * 1024 * 1024) break;
    }
    return utf8.decode(bytes, allowMalformed: true);
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

class BookmarkUpdates extends ChangeNotifier {
  BookmarkUpdates({PageFetcher? fetch}) : _fetch = fetch ?? defaultPageFetch;
  static final instance = BookmarkUpdates();

  static const _sigKey = 'bookmark.updateSig';
  static const _newKey = 'bookmark.updateNew';

  PageFetcher _fetch;
  @visibleForTesting
  set fetcher(PageFetcher f) => _fetch = f;

  SharedPreferences? _p;
  Map<String, String> _sig = {};
  Set<String> _new = {};
  bool checking = false;
  int done = 0, total = 0;

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    final raw = _p!.getString(_sigKey);
    try {
      _sig = raw == null
          ? {}
          : Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      _sig = {};
    }
    _new = (_p!.getStringList(_newKey) ?? const []).toSet();
  }

  bool isNew(String url) => _new.contains(url);
  int get newCount => _new.length;

  /// 북마크를 열면 배지 지우기
  void markSeen(String url) {
    if (_new.remove(url)) {
      _save();
      notifyListeners();
    }
  }

  /// 북마크에서 빠진 주소 정리
  void prune(Iterable<String> urls) {
    final keep = urls.toSet();
    final before = _sig.length + _new.length;
    _sig.removeWhere((k, _) => !keep.contains(k));
    _new.removeWhere((k) => !keep.contains(k));
    if (_sig.length + _new.length != before) _save();
  }

  void _save() {
    _p?.setString(_sigKey, jsonEncode(_sig));
    _p?.setStringList(_newKey, _new.toList());
  }

  /// [bookmarks] 목록 페이지를 모두 확인 (사용자가 눌렀을 때만)
  Future<UpdateCheckSummary> checkAll(List<PageEntry> bookmarks,
      {int concurrency = 3}) async {
    if (checking) return const UpdateCheckSummary(0, 0, 0, 0);
    _p ??= await SharedPreferences.getInstance();
    checking = true;
    done = 0;
    total = bookmarks.length;
    notifyListeners();
    var fresh = 0, unknown = 0, failed = 0;
    final queue = [...bookmarks];
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final b = queue.removeAt(0);
        final uri = Uri.tryParse(b.url);
        String? html;
        if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
          try {
            html = await _fetch(uri);
          } catch (_) {
            html = null;
          }
        }
        if (html == null) {
          failed++;
        } else {
          final sig = episodeSignature(html, uri!);
          if (sig == null) {
            unknown++;
          } else {
            final old = _sig[b.url];
            if (old != null && old != sig && _new.add(b.url)) fresh++;
            _sig[b.url] = sig;
          }
        }
        done++;
        notifyListeners();
      }
    }

    await Future.wait([
      for (var i = 0; i < concurrency.clamp(1, 6); i++) worker(),
    ]);
    checking = false;
    _save();
    notifyListeners();
    return UpdateCheckSummary(bookmarks.length, fresh, unknown, failed);
  }
}
