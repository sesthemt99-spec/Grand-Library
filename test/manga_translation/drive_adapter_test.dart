import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:toonhub/features/manga_translation/drive_remote_adapter.dart';
import 'package:toonhub/features/manga_translation/manga_sync_service.dart';
import 'package:toonhub/features/manga_translation/models.dart';

import 'fakes.dart';

/// 가짜 Drive: 폴더 트리 + 요청 기록
class FakeDrive {
  final requests = <Uri>[];
  // id → (parent, name, mime, modified, md5, body)
  final items = <String, Map<String, Object?>>{};
  int status = 200;
  String errorBody = '';

  void add(String id, String parent, String name,
      {bool folder = false,
      List<int>? body,
      String modified = '2026-12-19T10:53:15.320Z',
      String? md5}) {
    items[id] = {
      'parent': parent,
      'name': name,
      'mime':
          folder ? 'application/vnd.google-apps.folder' : 'application/json',
      'modified': modified,
      'md5': md5,
      'body': body,
    };
  }

  Future<DriveHttpResponse> get(Uri uri) async {
    requests.add(uri);
    if (status != 200) return DriveHttpResponse(status, utf8.encode(errorBody));
    final segs = uri.pathSegments;
    if (segs.last == 'files') {
      final q = uri.queryParameters['q']!;
      final m = RegExp(
              r"^'(.+?)' in parents and name = '((?:\\'|[^'])*)' and trashed = false$")
          .firstMatch(q)!;
      final parent = m.group(1), name = m.group(2)!.replaceAll("\\'", "'");
      final found = [
        for (final e in items.entries)
          if (e.value['parent'] == parent && e.value['name'] == name)
            {
              'id': e.key,
              'name': name,
              'mimeType': e.value['mime'],
              'modifiedTime': e.value['modified'],
              if (e.value['md5'] != null) 'md5Checksum': e.value['md5'],
            }
      ];
      return DriveHttpResponse(200, utf8.encode(jsonEncode({'files': found})));
    }
    final id = Uri.decodeComponent(segs.last);
    expect(uri.queryParameters['alt'], 'media');
    final body = items[id]?['body'] as List<int>?;
    return body == null
        ? const DriveHttpResponse(404, [])
        : DriveHttpResponse(200, body);
  }
}

void main() {
  late FakeDrive drive;
  late DriveApiAdapter api;
  const ref = ChapterRef('다크 개더링', 84);

  setUp(() {
    drive = FakeDrive()
      ..add('series', 'ROOT', '다크 개더링', folder: true)
      ..add('smeta', 'series', 'meta', folder: true)
      ..add('gloss', 'smeta', 'glossary.json',
          body: utf8.encode(jsonEncode(sampleGlossary())), md5: 'g1')
      ..add('ch', 'series', '84화', folder: true)
      ..add('raw', 'ch', 'raw', folder: true)
      ..add('img', 'raw', '1.jpg', body: [1, 2, 3])
      ..add('out', 'ch', 'out', folder: true)
      ..add('kr', 'out', 'chapter_84_kr.json',
          body: utf8.encode(jsonEncode(sampleChapter())), md5: 'c1');
    api = DriveApiAdapter(apiKey: 'KEY', rootFolderId: 'ROOT', get: drive.get);
  });

  test('경로를 폴더 ID로 풀어 조회 · 다운로드 (키 · alt=media)', () async {
    final st = await api.stat(ref.outPath);
    expect(st!.md5, 'c1');
    expect(st.modifiedTime, DateTime.utc(2026, 12, 19, 10, 53, 15, 320));
    final bytes = await api.download(ref.outPath);
    expect(ChapterTranslation.fromJson(jsonDecode(utf8.decode(bytes))).chapter,
        84);
    expect(
        drive.requests.every((u) => u.queryParameters['key'] == 'KEY'), isTrue);
    expect(drive.requests.first.queryParameters['q'],
        "'ROOT' in parents and name = '다크 개더링' and trashed = false");
    // 중간 폴더는 기억해서 다시 묻지 않아요 (마지막 파일은 매번 새로)
    final n = drive.requests.length;
    await api.stat(ref.outPath);
    expect(drive.requests.length - n, 1);
  });

  test('동기화 서비스와 함께: 같은 md5면 다시 받지 않아요', () async {
    final tmp = await Directory.systemTemp.createTemp('mt_drive');
    addTearDown(() => tmp.delete(recursive: true));
    final s = MangaSyncService(source: api, cacheRoot: p.join(tmp.path, 'c'));
    expect((await s.syncChapter(ref)).status, SyncStatus.updated);
    expect((await s.syncGlossary(ref.series)).status, SyncStatus.updated);
    final media =
        drive.requests.where((u) => u.queryParameters['alt'] == 'media').length;
    expect((await s.syncChapter(ref)).status, SyncStatus.unchanged);
    expect((await s.syncGlossary(ref.series)).status, SyncStatus.unchanged);
    expect(
        drive.requests.where((u) => u.queryParameters['alt'] == 'media').length,
        media);
  });

  test('없는 경로 · 폴더를 파일로 읽기', () async {
    expect(await api.stat('다크 개더링/99화/out/chapter_99_kr.json'), isNull);
    expect(await api.stat('다크 개더링/84화'), isNull);
    expect(
        () => api.download('다크 개더링/99화/x.json'),
        throwsA(isA<RemoteFailure>()
            .having((e) => e.code, 'code', RemoteErrorCode.notFound)));
    expect(() => api.stat('../x'), throwsA(isA<RemoteFailure>()));
  });

  test("이름의 ' 는 이스케이프", () async {
    drive.add('q', 'ROOT', "It's", folder: true);
    drive.add('qf', 'q', 'a.json', body: [123, 125]);
    expect(await api.stat("It's/a.json"), isNotNull);
  });

  test('오류 코드 분류', () async {
    drive
      ..status = 429
      ..errorBody = '';
    expect(
        () => api.stat(ref.outPath),
        throwsA(isA<RemoteFailure>()
            .having((e) => e.code, 'c', RemoteErrorCode.rateLimited)));
    drive
      ..status = 403
      ..errorBody = '{"error":{"errors":[{"reason":"rateLimitExceeded"}]}}';
    expect(
        () => api.stat(ref.outPath),
        throwsA(isA<RemoteFailure>()
            .having((e) => e.code, 'c', RemoteErrorCode.rateLimited)));
    drive.errorBody =
        '{"error":{"message":"The caller does not have permission"}}';
    expect(
        () => api.stat(ref.outPath),
        throwsA(isA<RemoteFailure>()
            .having((e) => e.code, 'c', RemoteErrorCode.unauthorized)));
    drive.status = 500;
    expect(
        () => api.stat(ref.outPath),
        throwsA(isA<RemoteFailure>()
            .having((e) => e.code, 'c', RemoteErrorCode.offline)));
  });

  test('폴더 주소 · ID 파싱', () {
    expect(
        parseDriveFolderId(
            'https://drive.google.com/drive/folders/1Ilb2tJ8lXTbY8ga4uZuz2MHRksB9jxD6?usp=x'),
        '1Ilb2tJ8lXTbY8ga4uZuz2MHRksB9jxD6');
    expect(
        parseDriveFolderId(
            'https://drive.google.com/open?id=1Ilb2tJ8lXTbY8ga4'),
        '1Ilb2tJ8lXTbY8ga4');
    expect(
        parseDriveFolderId(' 1Ilb2tJ8lXTbY8ga4uZu '), '1Ilb2tJ8lXTbY8ga4uZu');
    expect(parseDriveFolderId('hello world'), isNull);
    expect(parseDriveFolderId(''), isNull);
  });

  test('기본 HTTP는 GET만 보내요 (실제 로컬 서버)', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final methods = <String>[];
    server.listen((req) async {
      methods.add(req.method);
      req.response.headers.contentType = ContentType.json;
      if (req.uri.path.endsWith('/files')) {
        req.response.write(jsonEncode({
          'files': [
            {
              'id': 'f1',
              'name': 'a.json',
              'mimeType': 'application/json',
              'modifiedTime': '2026-01-01T00:00:00Z'
            }
          ]
        }));
      } else {
        req.response.write('{"ok":true}');
      }
      await req.response.close();
    });
    final a = DriveApiAdapter(
        apiKey: 'K',
        rootFolderId: 'ROOT',
        base: Uri.parse('http://127.0.0.1:${server.port}/drive/v3/'));
    expect(utf8.decode(await a.download('a.json')), '{"ok":true}');
    expect(methods, isNotEmpty);
    expect(methods.toSet(), {'GET'});
  });

  test('연결 거부는 offline', () async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    final a = DriveApiAdapter(
        apiKey: 'K',
        rootFolderId: 'R',
        base: Uri.parse('http://127.0.0.1:$port/'));
    expect(
        () => a.stat('x.json'),
        throwsA(isA<RemoteFailure>()
            .having((e) => e.code, 'c', RemoteErrorCode.offline)));
  });
}
