import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'web/url_utils.dart';

/// 서비스 목록, 책갈피, 최근 기록, 이어보기 위치, 테마를 기기에 저장
class AppStore extends ChangeNotifier {
  late SharedPreferences _p;

  List<Site> customSites = [];
  List<PageEntry> bookmarks = [];
  List<PageEntry> history = [];
  Map<String, String> lastUrl = {};
  Map<String, bool> desktopPref = {};
  ThemeMode themeMode = ThemeMode.system;

  // ---------- PC 버전 보기 (서비스별) ----------
  void setDesktop(String siteId, bool v) {
    desktopPref[siteId] = v;
    _p.setString('desktopPref', jsonEncode(desktopPref));
  }

  static const _historyMax = 300;

  List<Site> get sites => [...builtInSites, ...customSites];

  Site? siteById(String id) {
    for (final s in sites) {
      if (s.id == id) return s;
    }
    return null;
  }

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    customSites = _readList('customSites', Site.fromJson);
    bookmarks = _readList('bookmarks', PageEntry.fromJson);
    history = _readList('history', PageEntry.fromJson);
    final lu = _p.getString('lastUrl');
    if (lu != null) {
      lastUrl = Map<String, String>.from(jsonDecode(lu) as Map);
    }
    final dp = _p.getString('desktopPref');
    if (dp != null) {
      desktopPref = Map<String, bool>.from(jsonDecode(dp) as Map);
    }
    final tm = _p.getInt('themeMode') ?? 0;
    themeMode = ThemeMode.values[tm.clamp(0, ThemeMode.values.length - 1)];
    _repairSavedUrls();
  }

  /// 예전 버전에서 저장된 잘못된 주소 고치기
  /// - 사용자 추가 서비스: 'https://https://x.com' 처럼 겹친 주소
  /// - 이어보기: 로그인 콜백 · 다른 도메인 주소 (다시 열면 404)
  void _repairSavedUrls() {
    var changed = false;
    customSites = [
      for (final s in customSites)
        () {
          final fixed = normalizeUserUrl(s.url);
          if (fixed == null || fixed == s.url) return s;
          changed = true;
          return Site(
            id: s.id,
            name: s.name,
            url: fixed,
            description: Uri.parse(fixed).host,
            color: s.color,
            custom: true,
          );
        }()
    ];
    if (changed) _writeList('customSites', customSites);
    final before = lastUrl.length;
    lastUrl.removeWhere((id, url) {
      final site = siteById(id);
      return site != null && !isResumableUrl(site.url, url);
    });
    if (lastUrl.length != before) {
      _p.setString('lastUrl', jsonEncode(lastUrl));
    }
  }

  List<T> _readList<T>(String key, T Function(Map<String, dynamic>) f) {
    final s = _p.getString(key);
    if (s == null) return [];
    try {
      return (jsonDecode(s) as List)
          .map((e) => f(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeList(String key, List<dynamic> items) =>
      _p.setString(key, jsonEncode(items.map((e) => e.toJson()).toList()));

  // ---------- 테마 ----------
  void cycleTheme() {
    themeMode = ThemeMode
        .values[(themeMode.index + 1) % ThemeMode.values.length];
    _p.setInt('themeMode', themeMode.index);
    notifyListeners();
  }

  // ---------- 사용자 추가 서비스 ----------
  void addSite(String name, String url) {
    customSites.add(Site(
      id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      url: url,
      description: Uri.tryParse(url)?.host ?? '',
      custom: true,
    ));
    _writeList('customSites', customSites);
    notifyListeners();
  }

  void removeSite(String id) {
    customSites.removeWhere((s) => s.id == id);
    lastUrl.remove(id);
    _writeList('customSites', customSites);
    _p.setString('lastUrl', jsonEncode(lastUrl));
    notifyListeners();
  }

  // ---------- 책갈피 ----------
  bool isBookmarked(String url) => bookmarks.any((b) => b.url == url);

  void toggleBookmark(String siteId, String title, String url) {
    if (isBookmarked(url)) {
      bookmarks.removeWhere((b) => b.url == url);
    } else {
      bookmarks.insert(
        0,
        PageEntry(
          siteId: siteId,
          title: title.isEmpty ? url : title,
          url: url,
          time: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    _writeList('bookmarks', bookmarks);
    notifyListeners();
  }

  void removeBookmark(String url) {
    bookmarks.removeWhere((b) => b.url == url);
    _writeList('bookmarks', bookmarks);
    notifyListeners();
  }

  // ---------- 기록 / 이어보기 ----------
  void recordVisit(String siteId, String title, String url) {
    if (!url.startsWith('http')) return;
    lastUrl[siteId] = url;
    history.removeWhere((h) => h.url == url);
    history.insert(
      0,
      PageEntry(
        siteId: siteId,
        title: title.isEmpty ? url : title,
        url: url,
        time: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (history.length > _historyMax) {
      history = history.sublist(0, _historyMax);
    }
    _writeList('history', history);
    _p.setString('lastUrl', jsonEncode(lastUrl));
    notifyListeners();
  }

  /// 더 이상 열리지 않는(404) 이어보기 위치를 지웁니다
  void forgetLastUrl(String siteId) {
    if (lastUrl.remove(siteId) == null) return;
    _p.setString('lastUrl', jsonEncode(lastUrl));
    notifyListeners();
  }

  void removeHistoryUrl(String url) {
    final n = history.length;
    history.removeWhere((h) => h.url == url);
    if (history.length == n) return;
    _writeList('history', history);
    notifyListeners();
  }

  void clearHistory() {
    history.clear();
    lastUrl.clear();
    _writeList('history', history);
    _p.setString('lastUrl', jsonEncode(lastUrl));
    notifyListeners();
  }
}
