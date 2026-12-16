import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import '../novel/novel_book.dart';
import 'local_book.dart';
import 'reader_settings.dart';

/// 서재에 등록된 책 한 권의 정보 (파일 자체가 아니라 메타데이터만 저장)
class BookMeta {
  final String path;
  String title;
  List<String> tags;
  bool favorite;
  ReadStatus status;
  int pageCount;
  final int addedAt;
  int lastReadAt;

  BookMeta({
    required this.path,
    required this.title,
    List<String>? tags,
    this.favorite = false,
    this.status = ReadStatus.none,
    this.pageCount = 0,
    int? addedAt,
    this.lastReadAt = 0,
  })  : tags = tags ?? [],
        addedAt = addedAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {
        'path': path,
        'title': title,
        'tags': tags,
        'favorite': favorite,
        if (status != ReadStatus.none) 'status': status.name,
        'pageCount': pageCount,
        'addedAt': addedAt,
        'lastReadAt': lastReadAt,
      };

  factory BookMeta.fromJson(Map<String, dynamic> j) => BookMeta(
        path: j['path'] as String,
        title: (j['title'] ?? p.basename(j['path'] as String)) as String,
        tags: [for (final t in (j['tags'] ?? const []) as List) t as String],
        favorite: (j['favorite'] ?? false) as bool,
        status: ReadStatus.parse(j['status']),
        pageCount: (j['pageCount'] ?? 0) as int,
        addedAt: j['addedAt'] as int?,
        lastReadAt: (j['lastReadAt'] ?? 0) as int,
      );

  bool get exists =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;
}

enum LibrarySort {
  recentRead('최근 읽은 순', '최근'),
  added('추가한 순', '추가'),
  title('제목 순', '제목');

  final String label;
  final String short;
  const LibrarySort(this.label, this.short);
}

/// 검색어 해석 결과. "tag:액션 -tag:공포 제목" 형식을 지원합니다.
class LibraryQuery {
  final List<String> include;
  final List<String> exclude;
  final String text;
  const LibraryQuery(this.include, this.exclude, this.text);

  static LibraryQuery parse(String q) {
    final inc = <String>[], exc = <String>[], words = <String>[];
    for (final w in q.trim().split(RegExp(r'\s+'))) {
      if (w.isEmpty) continue;
      final lw = w.toLowerCase();
      if (lw.startsWith('-tag:') && w.length > 5) {
        exc.add(normalizeTag(w.substring(5)));
      } else if (lw.startsWith('tag:') && w.length > 4) {
        inc.add(normalizeTag(w.substring(4)));
      } else {
        words.add(lw);
      }
    }
    return LibraryQuery(inc, exc, words.join(' '));
  }

  // ---------- 검색창 글자 다루기 (칩 → 검색어) ----------

  /// 자동완성 칩을 눌렀을 때: 입력 중이던 마지막 단어가 태그 일부라면 그 단어를
  /// 바꾸고, 아니면 맨 뒤에 붙입니다. 이미 있는 태그는 다시 넣지 않아요.
  static String applyTag(String text, String tag, {bool exclude = false}) {
    final token = '${exclude ? '-' : ''}tag:$tag';
    final words =
        text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.contains(token)) return '${words.join(' ')} ';
    // 반대 부호의 같은 태그는 지웁니다 (tag:x ↔ -tag:x)
    words.remove('${exclude ? '' : '-'}tag:$tag');
    final endsWithSpace = text.isNotEmpty && text.endsWith(' ');
    if (!endsWithSpace && words.isNotEmpty) {
      final last = words.last.toLowerCase();
      final bare = last.replaceFirst(RegExp(r'^-?tag:'), '');
      final partial = bare.isNotEmpty && tag.contains(normalizeTag(bare));
      if (partial) words.removeLast();
    }
    words.add(token);
    return '${words.join(' ')} ';
  }

  /// 검색어에서 태그 하나 지우기 (활성 칩의 x 버튼)
  static String removeTag(String text, String tag) {
    final words = text
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty && w != 'tag:$tag' && w != '-tag:$tag');
    final s = words.join(' ');
    return s.isEmpty ? '' : '$s ';
  }

  bool matches(BookMeta b) {
    if (include.any((t) => !b.tags.contains(t))) return false;
    if (exclude.any(b.tags.contains)) return false;
    if (text.isNotEmpty && !b.title.toLowerCase().contains(text)) return false;
    return true;
  }
}

String normalizeTag(String t) => normalizeTagName(t);

/// 서재: 책 목록 · 태그 · 즐겨찾기 · 검색 · 백업/복원
class LibraryStore extends ChangeNotifier {
  LibraryStore._();
  static final LibraryStore instance = LibraryStore._();

  late SharedPreferences _p;
  final Map<String, BookMeta> _books = {};
  final Map<String, Future<Uint8List?>> _covers = {};

  static const _key = 'library.books';
  static const _favTagsKey = 'library.favoriteTags';
  List<String> favoriteTags = [];
  bool compact = false; // 목록 모양: 기본(표지 크게) / 간단히

  void setCompact(bool v) {
    compact = v;
    _p.setBool('library.compact', v);
    notifyListeners();
  }

  /// 시리즈 자동 묶기 (서재 목록에서 '작품명 1권 · 2권 …'을 한 카드로). 기본 끔.
  bool groupSeries = false;

  /// 묶지 않기로 한 시리즈 열쇠
  final Set<String> ungroupedSeries = {};

  void setGroupSeries(bool on) {
    groupSeries = on;
    _p.setBool('library.groupSeries', on);
    notifyListeners();
  }

  void ungroupSeries(String key) {
    if (!ungroupedSeries.add(key)) return;
    _p.setStringList('library.ungroupedSeries', ungroupedSeries.toList());
    notifyListeners();
  }

  void regroupSeries(String key) {
    if (!ungroupedSeries.remove(key)) return;
    _p.setStringList('library.ungroupedSeries', ungroupedSeries.toList());
    notifyListeners();
  }

  /// 풀어 둔 시리즈 다시 묶기
  void regroupAllSeries() {
    if (ungroupedSeries.isEmpty) return;
    ungroupedSeries.clear();
    _p.remove('library.ungroupedSeries');
    notifyListeners();
  }

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    groupSeries = _p.getBool('library.groupSeries') ?? false;
    ungroupedSeries
      ..clear()
      ..addAll(_p.getStringList('library.ungroupedSeries') ?? const []);
    _books.clear();
    _covers.clear();
    final raw = _p.getString(_key);
    if (raw != null) {
      try {
        for (final e in jsonDecode(raw) as List) {
          final b = BookMeta.fromJson(Map<String, dynamic>.from(e as Map));
          _books[b.path] = b;
        }
      } catch (_) {}
    }
    favoriteTags = _p.getStringList(_favTagsKey) ?? [];
    compact = _p.getBool('library.compact') ?? false;
    // 이전 버전(reader.recentBooks)의 최근 목록을 서재로 옮겨 옵니다.
    for (final path in ReaderSettings.instance.recentBooks) {
      _books.putIfAbsent(
          path, () => BookMeta(path: path, title: _titleOf(path)));
    }
  }

  static String _titleOf(String path) => FileSystemEntity.isDirectorySync(path)
      ? p.basename(path)
      : p.basenameWithoutExtension(path);

  void _save() {
    _p.setString(_key, jsonEncode([for (final b in _books.values) b.toJson()]));
    notifyListeners();
  }

  BookMeta? operator [](String path) => _books[path];
  bool get isEmpty => _books.isEmpty;
  int get length => _books.length;

  /// 책을 열 때 호출: 서재에 없으면 추가하고 읽은 시각·쪽수를 기록
  void touch(String path, {required int pageCount}) {
    final b = _books.putIfAbsent(
        path, () => BookMeta(path: path, title: _titleOf(path)));
    b.pageCount = pageCount;
    b.lastReadAt = DateTime.now().millisecondsSinceEpoch;
    _save();
  }

  void remove(String path) {
    _books.remove(path);
    _covers.remove(path);
    ReaderSettings.instance.removeRecentBook(path);
    _save();
  }

  /// 되돌리기용: 뺐던 책을 그대로 다시 넣기
  void restore(BookMeta b, int lastPage) {
    _books[b.path] = b;
    ReaderSettings.instance.saveLastPage(b.path, lastPage);
    _save();
  }

  void toggleFavorite(String path) {
    final b = _books[path];
    if (b == null) return;
    b.favorite = !b.favorite;
    _save();
  }

  void rename(String path, String title) {
    final b = _books[path];
    if (b == null || title.trim().isEmpty) return;
    b.title = title.trim();
    _save();
  }

  // ---------- 여러 권에 한 번에 ----------
  /// 여러 책에 태그를 더합니다 (이미 있는 태그는 그대로)
  void addTags(Iterable<String> paths, Iterable<String> tags) {
    final add = {
      for (final t in tags)
        if (t.trim().isNotEmpty) normalizeTag(t)
    };
    if (add.isEmpty) return;
    for (final path in paths) {
      final b = _books[path];
      if (b == null) continue;
      b.tags = {...b.tags, ...add}.toList()..sort();
    }
    _save();
  }

  /// 여러 책에서 태그 하나를 뺍니다
  void removeTagFrom(Iterable<String> paths, String tag) {
    for (final path in paths) {
      _books[path]?.tags.remove(tag);
    }
    _save();
  }

  void setStatus(Iterable<String> paths, ReadStatus s) {
    for (final path in paths) {
      _books[path]?.status = s;
    }
    _save();
  }

  /// 즐겨찾기(서재 북마크)만 해제. 책은 서재에 그대로 남아요.
  /// 되돌리기용으로 해제한 경로를 돌려줘요.
  List<String> clearFavorites() {
    final paths = [
      for (final b in _books.values)
        if (b.favorite) b.path
    ];
    setFavorite(paths, false);
    return paths;
  }

  void setFavorite(Iterable<String> paths, bool v) {
    for (final path in paths) {
      _books[path]?.favorite = v;
    }
    _save();
  }

  /// 서재 전체에서 태그 이름 바꾸기 (같은 이름이 있으면 합쳐져요)
  void renameTag(String from, String to) {
    final t = normalizeTag(to);
    if (t.isEmpty || t == from) return;
    for (final b in _books.values) {
      if (b.tags.remove(from)) b.tags = {...b.tags, t}.toList()..sort();
    }
    final i = favoriteTags.indexOf(from);
    if (i >= 0) {
      favoriteTags.contains(t) ? favoriteTags.removeAt(i) : favoriteTags[i] = t;
      _p.setStringList(_favTagsKey, favoriteTags);
    }
    _save();
  }

  /// 서재 전체에서 태그 지우기
  void deleteTag(String tag) {
    for (final b in _books.values) {
      b.tags.remove(tag);
    }
    if (favoriteTags.remove(tag)) _p.setStringList(_favTagsKey, favoriteTags);
    _save();
  }

  /// 선택한 책들에 붙은 태그와 그 개수 (일괄 편집 화면용)
  Map<String, int> tagCounts(Iterable<String> paths) {
    final m = <String, int>{};
    for (final path in paths) {
      for (final t in _books[path]?.tags ?? const <String>[]) {
        m[t] = (m[t] ?? 0) + 1;
      }
    }
    return m;
  }

  // ---------- 목록 정렬 (기억) ----------
  LibrarySort get sort => LibrarySort.values[
      (_p.getInt('library.sort') ?? 0).clamp(0, LibrarySort.values.length - 1)];
  void setSort(LibrarySort s) {
    _p.setInt('library.sort', s.index);
    notifyListeners();
  }

  void setTags(String path, Iterable<String> tags) {
    final b = _books[path];
    if (b == null) return;
    b.tags = {
      for (final t in tags)
        if (t.trim().isNotEmpty) normalizeTag(t)
    }.toList()
      ..sort();
    _save();
  }

  /// 서재 전체의 태그와 사용 횟수 (많이 쓴 순)
  List<MapEntry<String, int>> get allTags {
    final count = <String, int>{};
    for (final b in _books.values) {
      for (final t in b.tags) {
        count[t] = (count[t] ?? 0) + 1;
      }
    }
    return count.entries.toList()
      ..sort((a, b) => b.value != a.value
          ? b.value.compareTo(a.value)
          : a.key.compareTo(b.key));
  }

  /// 검색창 자동완성: 입력 중인 마지막 단어로 태그 제안
  List<String> suggestTags(String query, {int limit = 8}) {
    final words = query.split(RegExp(r'\s+'));
    var last = words.isEmpty ? '' : words.last.toLowerCase();
    last = last.replaceFirst(RegExp(r'^-?tag:'), '');
    if (last.isEmpty) return const [];
    final q = normalizeTag(last);
    return [
      for (final e in allTags)
        if (e.key.contains(q)) e.key
    ].take(limit).toList();
  }

  void toggleFavoriteTag(String tag) {
    favoriteTags.contains(tag)
        ? favoriteTags.remove(tag)
        : favoriteTags.add(tag);
    _p.setStringList(_favTagsKey, favoriteTags);
    notifyListeners();
  }

  List<BookMeta> query({
    String search = '',
    bool favoritesOnly = false,
    LibrarySort sort = LibrarySort.recentRead,
  }) {
    final q = LibraryQuery.parse(search);
    final list = _books.values
        .where((b) => (!favoritesOnly || b.favorite) && q.matches(b))
        .toList();
    switch (sort) {
      case LibrarySort.recentRead:
        list.sort((a, b) => (b.lastReadAt == 0 ? b.addedAt : b.lastReadAt)
            .compareTo(a.lastReadAt == 0 ? a.addedAt : a.lastReadAt));
      case LibrarySort.added:
        list.sort((a, b) => b.addedAt.compareTo(a.addedAt));
      case LibrarySort.title:
        list.sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    }
    return list;
  }

  // ---------- 표지 (첫 페이지만 읽어 메모리에 캐시) ----------
  /// 표지 미리보기 메모리 비우기 (설정 > 캐시 정리). 다음에 볼 때 다시 읽어요.
  void clearCoverCache() {
    _covers.clear();
    notifyListeners();
  }

  Future<Uint8List?> cover(String path) =>
      _covers.putIfAbsent(path, () => _readCover(path));

  static Future<Uint8List?> _readCover(String path) async {
    try {
      // 소설: EPUB은 책에 든 표지, TXT는 표지 없음(아이콘)
      final ext = p.extension(path).toLowerCase();
      if (ext == '.txt') return null;
      if (ext == '.epub') return epubCoverFromFile(path);
      if (FileSystemEntity.isDirectorySync(path)) {
        final files = Directory(path)
            .listSync()
            .whereType<File>()
            .where((f) => LocalBook.isImage(f.path))
            .toList()
          ..sort((a, b) => LocalBook.naturalCompare(a.path, b.path));
        return files.isEmpty ? null : await files.first.readAsBytes();
      }
      final input = InputFileStream(path);
      try {
        final entries = ZipDecoder()
            .decodeStream(input)
            .files
            .where((e) => e.isFile && LocalBook.isImage(e.name))
            .toList()
          ..sort((a, b) => LocalBook.naturalCompare(a.name, b.name));
        return entries.isEmpty ? null : entries.first.readBytes();
      } finally {
        await input.close();
      }
    } catch (_) {
      return null;
    }
  }

  // ---------- 백업 / 복원 ----------
  /// 서재 정보(책 목록·태그·즐겨찾기·이어보기 쪽)를 JSON으로 내보냅니다.
  /// 만화 파일 자체는 포함하지 않아요.
  /// 서재 정보(책 목록·태그·즐겨찾기·상태·이어보기 쪽)와 웹 북마크를 JSON으로 내보냅니다.
  /// 만화 파일 자체는 포함하지 않아요.
  String exportJson(
      {List<Map<String, dynamic>> webBookmarks = const [],
      Map<String, dynamic>? displayPresets}) {
    final rs = ReaderSettings.instance;
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'toonhub',
      'type': 'library-backup',
      'version': 2,
      'exportedAt': DateTime.now().toIso8601String(),
      'favoriteTags': favoriteTags,
      'books': [
        for (final b in _books.values)
          {...b.toJson(), 'lastPage': rs.lastPage(b.path)}
      ],
      if (webBookmarks.isNotEmpty) 'webBookmarks': webBookmarks,
      // 화면별 글자 · 여백 프리셋 (예전 백업엔 없어도 그대로 가져와요)
      if (displayPresets != null) 'displayPresets': displayPresets,
    });
  }

  static Map<String, dynamic> _parseBackup(String text) {
    final Object? data;
    try {
      data = jsonDecode(text);
    } on FormatException {
      throw const FormatException('JSON 파일이 아니에요.');
    }
    if (data is! Map || data['type'] != 'library-backup') {
      throw const FormatException('Grand Library(툰허브) 서재 백업 파일이 아니에요.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// 복원하기 전에 무엇이 바뀌는지 미리 셉니다 (아무것도 바꾸지 않아요).
  /// [webBookmarks]: 지금 기기의 웹 북마크 (주소 → JSON)
  BackupPreview previewImport(
    String text, {
    Map<String, Map<String, dynamic>> webBookmarks = const {},
    bool Function(String path)? fileExists,
  }) {
    final data = _parseBackup(text);
    final exists = fileExists ?? _exists;
    final rs = ReaderSettings.instance;
    var added = 0, changed = 0, same = 0, missing = 0;
    for (final e in (data['books'] ?? const []) as List) {
      final m = Map<String, dynamic>.from(e as Map);
      final path = m['path'] as String;
      if (!exists(path)) missing++;
      final cur = _books[path];
      if (cur == null) {
        added++;
      } else {
        final mine =
            jsonEncode({...cur.toJson(), 'lastPage': rs.lastPage(path)});
        final theirs = jsonEncode(
            {...BookMeta.fromJson(m).toJson(), 'lastPage': m['lastPage'] ?? 0});
        mine == theirs ? same++ : changed++;
      }
    }
    var wAdded = 0, wChanged = 0, wSame = 0;
    for (final e in (data['webBookmarks'] ?? const []) as List) {
      final m = Map<String, dynamic>.from(e as Map);
      final cur = webBookmarks[m['url']];
      if (cur == null) {
        wAdded++;
      } else {
        jsonEncode(cur) == jsonEncode(m) ? wSame++ : wChanged++;
      }
    }
    return BackupPreview(
      booksAdded: added,
      booksChanged: changed,
      booksUnchanged: same,
      booksMissingFiles: missing,
      webAdded: wAdded,
      webChanged: wChanged,
      webUnchanged: wSame,
      version: (data['version'] ?? 1) as int,
    );
  }

  static bool _exists(String path) =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

  /// 백업을 합칩니다. 같은 경로의 책은 백업 내용으로 덮어써요.
  /// [skipMissingFiles]: 이 기기에 없는 파일의 책은 가져오지 않기
  /// 돌려주는 값: 가져온 책 수. 웹 북마크는 [onWebBookmarks]로 넘겨요.
  int importJson(
    String text, {
    bool skipMissingFiles = false,
    bool Function(String path)? fileExists,
    void Function(List<Map<String, dynamic>> webBookmarks)? onWebBookmarks,
    void Function(Map<String, dynamic> presets)? onDisplayPresets,
  }) {
    final data = _parseBackup(text);
    final dp = data['displayPresets'];
    if (dp is Map && onDisplayPresets != null) {
      onDisplayPresets(Map<String, dynamic>.from(dp));
    }
    final exists = fileExists ?? _exists;
    var n = 0;
    for (final e in (data['books'] ?? const []) as List) {
      final m = Map<String, dynamic>.from(e as Map);
      final b = BookMeta.fromJson(m);
      if (skipMissingFiles && !exists(b.path)) continue;
      _books[b.path] = b;
      final lp = m['lastPage'];
      if (lp is int) ReaderSettings.instance.saveLastPage(b.path, lp);
      n++;
    }
    for (final t in (data['favoriteTags'] ?? const []) as List) {
      if (!favoriteTags.contains(t)) favoriteTags.add(t as String);
    }
    _p.setStringList(_favTagsKey, favoriteTags);
    _save();
    final web = [
      for (final e in (data['webBookmarks'] ?? const []) as List)
        Map<String, dynamic>.from(e as Map)
    ];
    if (web.isNotEmpty) onWebBookmarks?.call(web);
    return n;
  }

  // ---------- 깨진 파일 경로 정리 ----------
  /// 기기에서 찾을 수 없는 책들
  List<BookMeta> missingBooks({bool Function(String path)? fileExists}) {
    final exists = fileExists ?? _exists;
    return [
      for (final b in _books.values)
        if (!exists(b.path)) b
    ];
  }

  /// 찾을 수 없는 책을 서재에서 뺍니다 (되돌리기용으로 (책, 마지막 쪽) 반환)
  List<(BookMeta, int)> removeMissing(
      {bool Function(String path)? fileExists}) {
    final rs = ReaderSettings.instance;
    final gone = [
      for (final b in missingBooks(fileExists: fileExists))
        (b, rs.lastPage(b.path))
    ];
    for (final g in gone) {
      _books.remove(g.$1.path);
      _covers.remove(g.$1.path);
      rs.removeRecentBook(g.$1.path);
    }
    if (gone.isNotEmpty) _save();
    return gone;
  }
}

/// 복원 미리보기 결과
class BackupPreview {
  final int booksAdded, booksChanged, booksUnchanged, booksMissingFiles;
  final int webAdded, webChanged, webUnchanged;
  final int version;
  const BackupPreview({
    required this.booksAdded,
    required this.booksChanged,
    required this.booksUnchanged,
    required this.booksMissingFiles,
    required this.webAdded,
    required this.webChanged,
    required this.webUnchanged,
    required this.version,
  });

  int get totalChanges => booksAdded + booksChanged + webAdded + webChanged;
}
