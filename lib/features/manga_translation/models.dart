/// 만화 번역 데이터 모델.
///
/// Drive 폴더 구조 (원본 `raw`는 앱이 절대 쓰지 않아요 — 읽기 전용):
/// ```
/// MangaTranslate/<시리즈>/meta/glossary.json          공용 용어집 (SSOT)
/// MangaTranslate/<시리즈>/<N화>/raw/1.jpg …            원본 (손대지 않음)
/// MangaTranslate/<시리즈>/<N화>/meta/chapter_N.json    작업용 메타
/// MangaTranslate/<시리즈>/<N화>/out/chapter_N_kr.json  확정 번역본 (SSOT)
/// ```
library;

/// 확정 번역 상태
const String statusTranslated = 'translated';

/// 실시간 보조 번역(기기에서 1장씩 요청, 미확정)
const String statusOnDemand = 'ondemand';

DateTime? _parseTime(Object? v) =>
    v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;

int? _parseInt(Object? v) => switch (v) {
      int i => i,
      num n => n.toInt(),
      String s => int.tryParse(s.trim()),
      _ => null,
    };

String _str(Object? v) => v is String ? v : (v == null ? '' : '$v');

/// 대사 한 줄
class TranslationLine {
  final String id;
  final String src;
  final String ko;
  final String note;
  const TranslationLine(
      {required this.id, required this.src, required this.ko, this.note = ''});

  factory TranslationLine.fromJson(Map<String, dynamic> j) => TranslationLine(
        id: _str(j['id']),
        src: _str(j['src']),
        ko: _str(j['ko']),
        note: _str(j['note']),
      );

  Map<String, dynamic> toJson() =>
      {'id': id, 'src': src, 'ko': ko, 'note': note};

  bool get hasNote => note.trim().isNotEmpty;
}

/// 한 쪽의 번역
class PageTranslation {
  /// 1부터 시작하는 쪽 번호
  final int page;

  /// 원본 파일 이름 (예: 1.jpg)
  final String rawFile;
  final String status;
  final List<TranslationLine> lines;

  /// 쪽 전체에 대한 메모 (실시간 번역의 엔진 · 주의 문구 등)
  final String note;

  /// 실시간 번역이 만들어진 시각
  final DateTime? createdAt;

  const PageTranslation({
    required this.page,
    this.rawFile = '',
    this.status = statusTranslated,
    this.lines = const [],
    this.note = '',
    this.createdAt,
  });

  bool get isOnDemand => status == statusOnDemand;
  bool get isEmpty => lines.isEmpty;

  factory PageTranslation.fromJson(Map<String, dynamic> j) => PageTranslation(
        page: _parseInt(j['page']) ?? 0,
        rawFile: _str(j['raw_file']),
        status:
            _str(j['status']).isEmpty ? statusTranslated : _str(j['status']),
        lines: [
          for (final l in (j['lines'] as List? ?? const []))
            if (l is Map) TranslationLine.fromJson(l.cast<String, dynamic>()),
        ],
        note: _str(j['note']),
        createdAt: _parseTime(j['created_at']),
      );

  Map<String, dynamic> toJson() => {
        'page': page,
        'raw_file': rawFile,
        'status': status,
        if (note.isNotEmpty) 'note': note,
        if (createdAt != null) 'created_at': createdAt!.toIso8601String(),
        'lines': [for (final l in lines) l.toJson()],
      };

  PageTranslation copyWith({String? status, String? note}) => PageTranslation(
        page: page,
        rawFile: rawFile,
        status: status ?? this.status,
        lines: lines,
        note: note ?? this.note,
        createdAt: createdAt,
      );
}

/// 한 화의 번역 (`out/chapter_N_kr.json`)
class ChapterTranslation {
  final String series;
  final int chapter;
  final DateTime? updatedAt;
  final List<PageTranslation> pages;

  const ChapterTranslation({
    this.series = '',
    required this.chapter,
    this.updatedAt,
    this.pages = const [],
  });

  /// [FormatException]: 화 번호나 쪽 목록이 없으면
  factory ChapterTranslation.fromJson(Map<String, dynamic> j,
      {String series = ''}) {
    final chapter = _parseInt(j['chapter']);
    final pages = j['pages'];
    if (chapter == null || pages is! List) {
      throw const FormatException('chapter · pages가 없는 번역 파일이에요');
    }
    return ChapterTranslation(
      series: _str(j['series']).isEmpty ? series : _str(j['series']),
      chapter: chapter,
      updatedAt: _parseTime(j['updated_at']),
      pages: [
        for (final p in pages)
          if (p is Map) PageTranslation.fromJson(p.cast<String, dynamic>()),
      ],
    );
  }

  Map<String, dynamic> toJson() => {
        if (series.isNotEmpty) 'series': series,
        'chapter': chapter,
        if (updatedAt != null) 'updated_at': updatedAt!.toIso8601String(),
        'pages': [for (final p in pages) p.toJson()],
      };

  /// 1부터 시작하는 쪽 번호로 찾기
  PageTranslation? pageAt(int page) {
    for (final p in pages) {
      if (p.page == page) return p;
    }
    return null;
  }

  /// 원본 파일 이름으로 찾기 (대소문자 무시)
  PageTranslation? pageByFile(String fileName) {
    final f = fileName.toLowerCase();
    for (final p in pages) {
      if (p.rawFile.toLowerCase() == f) return p;
    }
    return null;
  }

  int get lineCount => pages.fold(0, (n, p) => n + p.lines.length);
}

/// 용어 하나
class GlossaryTerm {
  final String src;
  final String ko;
  final String note;
  const GlossaryTerm({required this.src, required this.ko, this.note = ''});

  factory GlossaryTerm.fromJson(Map<String, dynamic> j) => GlossaryTerm(
      src: _str(j['src']), ko: _str(j['ko']), note: _str(j['note']));

  Map<String, dynamic> toJson() =>
      {'src': src, 'ko': ko, if (note.isNotEmpty) 'note': note};
}

/// 시리즈 공용 용어집 (`<시리즈>/meta/glossary.json`)
class Glossary {
  final String series;
  final DateTime? updatedAt;
  final List<int> sourceChapters;
  final List<GlossaryTerm> terms;
  final Map<String, String> rules;

  const Glossary({
    this.series = '',
    this.updatedAt,
    this.sourceChapters = const [],
    this.terms = const [],
    this.rules = const {},
  });

  factory Glossary.fromJson(Map<String, dynamic> j) {
    final terms = j['terms'];
    if (terms is! List) {
      throw const FormatException('terms가 없는 용어집이에요');
    }
    final rules = j['rules'];
    return Glossary(
      series: _str(j['series']),
      updatedAt: _parseTime(j['updated_at']),
      sourceChapters: [
        for (final c in (j['source_chapters'] as List? ?? const []))
          if (_parseInt(c) != null) _parseInt(c)!,
      ],
      terms: [
        for (final t in terms)
          if (t is Map) GlossaryTerm.fromJson(t.cast<String, dynamic>()),
      ],
      rules: rules is Map
          ? {for (final e in rules.entries) '${e.key}': _str(e.value)}
          : const {},
    );
  }

  Map<String, dynamic> toJson() => {
        'series': series,
        if (updatedAt != null) 'updated_at': updatedAt!.toIso8601String(),
        'source_chapters': sourceChapters,
        'terms': [for (final t in terms) t.toJson()],
        'rules': rules,
      };

  /// 이전 용어집과 비교한 변화 (증분 갱신 알림용)
  GlossaryDiff diff(Glossary? old) {
    final before = {
      for (final t in old?.terms ?? const <GlossaryTerm>[]) t.src: t
    };
    var added = 0, changed = 0;
    final now = <String>{};
    for (final t in terms) {
      now.add(t.src);
      final o = before[t.src];
      if (o == null) {
        added++;
      } else if (o.ko != t.ko || o.note != t.note) {
        changed++;
      }
    }
    final removed = before.keys.where((k) => !now.contains(k)).length;
    return GlossaryDiff(added, changed, removed);
  }
}

class GlossaryDiff {
  final int added, changed, removed;
  const GlossaryDiff(this.added, this.changed, this.removed);
  bool get isEmpty => added == 0 && changed == 0 && removed == 0;
  @override
  String toString() => '+$added ~$changed -$removed';
}

/// 어느 시리즈의 몇 화인지 + Drive 안 상대 경로 규칙
class ChapterRef {
  final String series;
  final int chapter;
  const ChapterRef(this.series, this.chapter);

  /// Drive 폴더 이름 (예: 84화)
  String get chapterFolder => '$chapter화';

  /// `MangaTranslate/` 아래 상대 경로들
  String get glossaryPath => '$series/meta/glossary.json';
  String get outPath => '$series/$chapterFolder/out/chapter_${chapter}_kr.json';

  /// 한 자리 화는 `chapter_08_kr.json`처럼 0을 붙인 이름도 찾아봐요
  List<String> get outPathCandidates => [
        outPath,
        if (chapter >= 0 && chapter < 10)
          '$series/$chapterFolder/out/chapter_${chapter.toString().padLeft(2, '0')}_kr.json',
      ];

  @override
  bool operator ==(Object other) =>
      other is ChapterRef && other.series == series && other.chapter == chapter;
  @override
  int get hashCode => Object.hash(series, chapter);
  @override
  String toString() => '$series/$chapterFolder';

  /// 저장용 'series|chapter'
  String encode() => '$series|$chapter';
  static ChapterRef? decode(String? s) {
    if (s == null) return null;
    final i = s.lastIndexOf('|');
    if (i <= 0) return null;
    final c = int.tryParse(s.substring(i + 1));
    return c == null ? null : ChapterRef(s.substring(0, i), c);
  }
}

/// 원격(로컬 동기화 폴더 · Drive)에서 본 파일 정보
class RemoteStat {
  final DateTime? modifiedTime;
  final String? md5;
  final int? size;
  const RemoteStat({this.modifiedTime, this.md5, this.size});

  bool sameAs(Map<String, dynamic>? saved) {
    if (saved == null) return false;
    final m = saved['modified'] as String?;
    final h = saved['md5'] as String?;
    final sameTime = modifiedTime != null &&
        m != null &&
        DateTime.tryParse(m)?.isAtSameMomentAs(modifiedTime!) == true;
    if (md5 != null && h != null)
      return md5 == h && (modifiedTime == null || sameTime);
    return sameTime;
  }

  Map<String, dynamic> toJson() => {
        if (modifiedTime != null)
          'modified': modifiedTime!.toUtc().toIso8601String(),
        if (md5 != null) 'md5': md5,
        if (size != null) 'size': size,
      };
}
