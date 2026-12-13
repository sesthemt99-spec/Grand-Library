import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'web/history_nav.dart';
import 'web/url_utils.dart';

/// 서비스 목록, 책갈피, 최근 기록, 이어보기 위치, 테마를 기기에 저장
class AppStore extends ChangeNotifier {
  late SharedPreferences _p;

  List<Site> customSites = [];
  List<PageEntry> bookmarks = [];
  List<PageEntry> history = [];
  Map<String, String> lastUrl = {};
  Map<String, bool> desktopPref = {};

  /// 서비스별 회차/목록 주소 규칙 (siteId → 규칙)
  Map<String, SiteRules> siteRules = {};

  SiteRules? rulesFor(String siteId) {
    final r = siteRules[siteId];
    return (r == null || r.isEmpty) ? null : r;
  }

  void setSiteRules(String siteId, SiteRules rules) {
    rules.isEmpty ? siteRules.remove(siteId) : siteRules[siteId] = rules;
    _p.setString(
        'siteRules',
        jsonEncode(
            {for (final e in siteRules.entries) e.key: e.value.toJson()}));
    // 규칙이 바뀌면 북마크 작품 키도 다시 계산
    bookmarks = [
      for (final b in bookmarks)
        b.siteId == siteId
            ? b.copyWith(workKey: workKeyOf(b.url, rules: rulesFor(siteId)))
            : b
    ];
    _writeList('bookmarks', bookmarks);
    notifyListeners();
  }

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
    final sr = _p.getString('siteRules');
    if (sr != null) {
      try {
        siteRules = {
          for (final e in (jsonDecode(sr) as Map).entries)
            e.key as String:
                SiteRules.fromJson(Map<String, dynamic>.from(e.value as Map))
        };
      } catch (_) {}
    }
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
    themeMode =
        ThemeMode.values[(themeMode.index + 1) % ThemeMode.values.length];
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
      final now = DateTime.now().millisecondsSinceEpoch;
      final rules = rulesFor(siteId);
      final episode = isEpisodeUrl(url, rules: rules);
      bookmarks.insert(
        0,
        PageEntry(
          siteId: siteId,
          title: title.isEmpty ? url : title,
          url: url,
          time: now,
          workKey: workKeyOf(url, rules: rules),
          // 회차 화면에서 북마크하면 그 화를 '마지막 본 화'로
          lastEpisodeUrl: episode ? url : null,
          lastEpisodeTitle: episode ? title : null,
          readAt: episode ? now : 0,
        ),
      );
    }
    _saveBookmarks();
  }

  void _saveBookmarks() {
    _writeList('bookmarks', bookmarks);
    notifyListeners();
  }

  void removeBookmark(String url) => removeBookmarks([url]);

  /// 북마크만 지웁니다 (사이트 · 기록 · 서재는 그대로).
  /// 되돌리기용으로 (원래 위치, 항목) 목록을 돌려줘요.
  List<(int, PageEntry)> removeBookmarks(Iterable<String> urls) {
    final set = urls.toSet();
    final removed = <(int, PageEntry)>[
      for (var i = 0; i < bookmarks.length; i++)
        if (set.contains(bookmarks[i].url)) (i, bookmarks[i])
    ];
    if (removed.isEmpty) return removed;
    bookmarks.removeWhere((b) => set.contains(b.url));
    _saveBookmarks();
    return removed;
  }

  List<(int, PageEntry)> clearBookmarks() =>
      removeBookmarks(bookmarks.map((b) => b.url).toList());

  /// 지운 북마크를 원래 자리로 되돌리기
  void restoreBookmarks(List<(int, PageEntry)> removed) {
    for (final (i, e) in [...removed]..sort((a, b) => a.$1.compareTo(b.$1))) {
      if (isBookmarked(e.url)) continue;
      bookmarks.insert(i.clamp(0, bookmarks.length), e);
    }
    _saveBookmarks();
  }

  void _updateBookmarks(
      Iterable<String> urls, PageEntry Function(PageEntry b) f) {
    final set = urls.toSet();
    bookmarks = [for (final b in bookmarks) set.contains(b.url) ? f(b) : b];
    _saveBookmarks();
  }

  void setBookmarkStatus(Iterable<String> urls, ReadStatus s) =>
      _updateBookmarks(urls, (b) => b.copyWith(status: s));

  void renameBookmark(String url, String title) {
    if (title.trim().isEmpty) return;
    _updateBookmarks([url], (b) => b.copyWith(title: title.trim()));
  }

  void addBookmarkTags(Iterable<String> urls, Iterable<String> tags) {
    final add = {
      for (final t in tags)
        if (t.trim().isNotEmpty) normalizeTagName(t)
    };
    if (add.isEmpty) return;
    _updateBookmarks(
        urls, (b) => b.copyWith(tags: ({...b.tags, ...add}.toList()..sort())));
  }

  void removeBookmarkTag(Iterable<String> urls, String tag) => _updateBookmarks(
      urls, (b) => b.copyWith(tags: b.tags.where((t) => t != tag).toList()));

  /// 백업의 웹 북마크 합치기: 같은 주소는 백업 내용으로 바꾸고, 없던 건 추가
  int importBookmarks(List<Map<String, dynamic>> list) {
    var n = 0;
    for (final m in list) {
      try {
        final e = PageEntry.fromJson(m);
        final i = bookmarks.indexWhere((b) => b.url == e.url);
        if (i >= 0) {
          bookmarks[i] = e;
        } else {
          bookmarks.add(e);
        }
        n++;
      } catch (_) {}
    }
    _saveBookmarks();
    return n;
  }

  /// 회차를 볼 때 호출: 같은 작품 북마크의 '마지막 본 화 · 읽은 시각' 갱신
  void updateProgress(String siteId, String url, String title) {
    final rules = rulesFor(siteId);
    if (!isEpisodeUrl(url, rules: rules)) return;
    final key = workKeyOf(url, rules: rules);
    if (key == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    var hit = false;
    bookmarks = [
      for (final b in bookmarks)
        if (b.workKey == key)
          () {
            hit = true;
            return b.copyWith(
                lastEpisodeUrl: url, lastEpisodeTitle: title, readAt: now);
          }()
        else
          b
    ];
    if (hit) _saveBookmarks();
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
