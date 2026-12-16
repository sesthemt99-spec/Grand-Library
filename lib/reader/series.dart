import 'package:path/path.dart' as p;

import '../models.dart';
import 'library_store.dart';
import 'local_book.dart';

/// 서재 시리즈 자동 묶기.
///
/// '작품명 1권' · '작품명 vol.2' · '작품명 03화' · '[작품명] 제4권' 처럼 끝에 권/화 번호만 다른
/// 제목, 또는 '001화' · '002화'처럼 번호뿐인 파일이 같은 폴더에 있으면 한 시리즈로 묶어요.
final _numTail = RegExp(
  r'^(.*?)[\s_\-.,:#\[\(]*'
  r'(?:제\s*)?(?:vol(?:ume)?|v|ch(?:apter)?|ep(?:isode)?|no|권|#)?\.?\s*'
  r'(\d{1,4})(?:\s*[~\-]\s*\d{1,4})?'
  r'\s*(?:권|화|부|편|장|회|話|巻)?[\]\)]?'
  r'\s*(?:\(?(?:완결|완|end|final)\)?)?\s*$',
  caseSensitive: false,
);

/// 제목에서 시리즈 이름과 권/화 번호. 번호가 없으면 (제목, null).
({String name, int? number}) splitSeriesTitle(String title) {
  var t = title.trim();
  // 확장자 (zip · cbz · txt · epub) 빼기
  t = t.replaceFirst(
      RegExp(r'\.(zip|cbz|txt|epub)$', caseSensitive: false), '');
  final m = _numTail.firstMatch(t);
  if (m == null) return (name: t, number: null);
  final name = m.group(1)!
      .replaceAll(RegExp(r'[\s_\-.,:\[\]\(\)]+$'), '')
      .replaceAll(RegExp(r'^[\[\(]+'), '')
      .trim();
  return (name: name, number: int.tryParse(m.group(2)!));
}

String _norm(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[\s_\-.,:·\[\]\(\)]+'), ' ').trim();

/// 묶음 열쇠 (같으면 같은 시리즈). 번호가 없으면 null (묶지 않음).
String? seriesKeyOf(BookMeta b) {
  final s = splitSeriesTitle(b.title);
  if (s.number == null) {
    // 파일 이름에 번호가 있을 수도 (제목을 바꾼 책은 제목 기준만)
    return null;
  }
  final name = _norm(s.name);
  if (name.isNotEmpty) return 'n:$name';
  // '001화'처럼 번호뿐이면 같은 폴더끼리
  return 'd:${p.dirname(b.path)}';
}

/// 책 하나의 진행률 (0~1). 완독 상태면 1.
double bookProgress(BookMeta b, int lastPage) {
  if (b.status == ReadStatus.completed) return 1;
  if (b.pageCount <= 0) return lastPage > 0 ? 0.5 : 0;
  if (lastPage <= 0 && b.lastReadAt == 0) return 0;
  return ((lastPage + 1) / b.pageCount).clamp(0.0, 1.0);
}

bool bookFinished(BookMeta b, int lastPage) => bookProgress(b, lastPage) >= 0.999;

class SeriesGroup {
  final String key;
  final String title;

  /// 권/화 순서대로
  final List<BookMeta> books;
  const SeriesGroup(this.key, this.title, this.books);

  /// 전체 진행률 (권별 진행률 평균)
  double progress(int Function(String path) lastPage) => books.isEmpty
      ? 0
      : books.fold(0.0, (s, b) => s + bookProgress(b, lastPage(b.path))) /
          books.length;

  int finishedCount(int Function(String path) lastPage) =>
      books.where((b) => bookFinished(b, lastPage(b.path))).length;

  /// 다음에 이어 볼 권: 가장 최근에 읽던 권이 아직 안 끝났으면 그 권,
  /// 끝났으면 그 다음 권, 읽은 적이 없으면 첫 권. 다 읽었으면 마지막 권.
  BookMeta next(int Function(String path) lastPage) {
    final read = books.where((b) => b.lastReadAt > 0).toList()
      ..sort((a, b) => b.lastReadAt.compareTo(a.lastReadAt));
    if (read.isNotEmpty) {
      final recent = read.first;
      if (!bookFinished(recent, lastPage(recent.path))) return recent;
      final i = books.indexOf(recent);
      for (var j = i + 1; j < books.length; j++) {
        if (!bookFinished(books[j], lastPage(books[j].path))) return books[j];
      }
    }
    return books.firstWhere((b) => !bookFinished(b, lastPage(b.path)),
        orElse: () => books.last);
  }

  int get latestReadAt =>
      books.fold(0, (m, b) => b.lastReadAt > m ? b.lastReadAt : m);
}

/// 서재 목록 한 칸: 시리즈 묶음 또는 낱권
class LibraryEntry {
  final SeriesGroup? series;
  final BookMeta? book;
  const LibraryEntry.series(SeriesGroup this.series) : book = null;
  const LibraryEntry.book(BookMeta this.book) : series = null;
}

/// [books](이미 정렬 · 검색된 목록)를 시리즈로 묶어요. 2권 이상일 때만 묶고,
/// [ungrouped]에 든 열쇠는 묶지 않아요. 묶음은 그 시리즈 첫 책이 있던 자리에 놓여요.
List<LibraryEntry> groupSeries(List<BookMeta> books,
    {Set<String> ungrouped = const {}}) {
  final byKey = <String, List<BookMeta>>{};
  for (final b in books) {
    final k = seriesKeyOf(b);
    if (k != null && !ungrouped.contains(k)) (byKey[k] ??= []).add(b);
  }
  final groups = <String, SeriesGroup>{};
  for (final e in byKey.entries) {
    if (e.value.length < 2) continue;
    final sorted = [...e.value]..sort((a, b) {
        final na = splitSeriesTitle(a.title).number ?? 0;
        final nb = splitSeriesTitle(b.title).number ?? 0;
        return na != nb
            ? na.compareTo(nb)
            : LocalBook.naturalCompare(a.title, b.title);
      });
    final first = splitSeriesTitle(sorted.first.title).name;
    final title = first.isNotEmpty
        ? first
        : p.basename(p.dirname(sorted.first.path));
    groups[e.key] = SeriesGroup(e.key, title, sorted);
  }
  final out = <LibraryEntry>[];
  final placed = <String>{};
  for (final b in books) {
    final k = seriesKeyOf(b);
    final g = k == null ? null : groups[k];
    if (g == null) {
      out.add(LibraryEntry.book(b));
    } else if (placed.add(k!)) {
      out.add(LibraryEntry.series(g));
    }
  }
  return out;
}

/// 같은 시리즈에서 [path]의 앞(-1) · 뒤(+1) 권 (없으면 null). 묶기 설정과 상관없이 찾아요.
String? seriesNeighbor(LibraryStore lib, String path, int dir) {
  final me = lib[path];
  if (me == null) return null;
  final k = seriesKeyOf(me);
  if (k == null) return null;
  final groups = groupSeries(lib.query());
  for (final e in groups) {
    final g = e.series;
    if (g == null || g.key != k) continue;
    final i = g.books.indexWhere((b) => b.path == path);
    final j = i + dir;
    return i < 0 || j < 0 || j >= g.books.length ? null : g.books[j].path;
  }
  return null;
}
