import 'dart:convert';

import 'package:toonhub/features/manga_translation/drive_remote_adapter.dart';
import 'package:toonhub/features/manga_translation/models.dart';
import 'package:toonhub/features/manga_translation/ondemand_translator.dart';

/// 84화와 같은 구조의 합성 샘플 (실제 번역문은 넣지 않아요)
Map<String, dynamic> sampleChapter({
  int chapter = 84,
  String updatedAt = '2026-12-19T19:53:08+09:00',
  int pages = 3,
  String ko = '번역',
}) =>
    {
      'chapter': chapter,
      'updated_at': updatedAt,
      'pages': [
        for (var i = 1; i <= pages; i++)
          {
            'page': i,
            'raw_file': '$i.jpg',
            'status': 'translated',
            'lines': [
              {
                'id': 'p0$i-01',
                'src': 'src $i-1',
                'ko': '$ko $i-1',
                'note': ''
              },
              {
                'id': 'p0$i-02',
                'src': 'src $i-2',
                'ko': '$ko $i-2',
                'note': i == 1 ? '효과음' : ''
              },
            ],
          },
      ],
    };

Map<String, dynamic> sampleGlossary(
        {String updatedAt = '2026-12-19T10:20:00+09:00',
        List<Map<String, String>>? terms}) =>
    {
      'series': '다크 개더링',
      'updated_at': updatedAt,
      'source_chapters': [84],
      'terms': terms ??
          [
            {'src': 'onmyoji', 'ko': '음양사'},
            {'src': 'Shikigami', 'ko': '식신'},
          ],
      'rules': {'sfx': '의성어'},
    };

class FakeFile {
  List<int> bytes;
  DateTime modified;
  String? md5;
  FakeFile(this.bytes, this.modified, [this.md5]);
}

/// 메모리 원격. 다운로드 횟수를 세고, 오프라인으로 바꿀 수 있어요.
class FakeSource implements RemoteTranslationSource {
  final Map<String, FakeFile> files = {};
  bool offline = false;
  int downloads = 0;
  int stats = 0;
  Duration delay = Duration.zero;

  void putJson(String rel, Object json, DateTime modified, [String? md5]) =>
      files[rel] = FakeFile(utf8.encode(jsonEncode(json)), modified, md5);

  @override
  String get label => 'fake';

  @override
  Future<RemoteStat?> stat(String relPath) async {
    stats++;
    if (offline) throw const RemoteFailure(RemoteErrorCode.offline);
    final f = files[relPath];
    return f == null
        ? null
        : RemoteStat(
            modifiedTime: f.modified.toUtc(), md5: f.md5, size: f.bytes.length);
  }

  @override
  Future<List<int>> download(String relPath) async {
    if (offline) throw const RemoteFailure(RemoteErrorCode.offline);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    downloads++;
    final f = files[relPath];
    if (f == null) throw const RemoteFailure(RemoteErrorCode.notFound);
    return f.bytes;
  }
}

/// 설정된 가짜 엔진
class FakeTranslator implements OnDemandTranslator {
  int calls = 0;
  Duration delay = Duration.zero;
  bool fail = false;
  @override
  String get label => '테스트 엔진';
  @override
  bool get isConfigured => true;
  @override
  Future<PageTranslation> translatePage(OnDemandRequest r) async {
    calls++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (fail) throw StateError('boom');
    return PageTranslation(page: r.page, status: 'translated', lines: [
      TranslationLine(id: 'od-1', src: 'hello', ko: '안녕 ${r.page}', note: '추정'),
    ]);
  }
}
