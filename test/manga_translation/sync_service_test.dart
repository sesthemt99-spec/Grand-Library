import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:toonhub/features/manga_translation/drive_remote_adapter.dart';
import 'package:toonhub/features/manga_translation/manga_sync_service.dart';
import 'package:toonhub/features/manga_translation/models.dart';

import 'fakes.dart';

void main() {
  late Directory tmp;
  late FakeSource src;
  late MangaSyncService sync;
  const ref = ChapterRef('다크 개더링', 84);
  final t0 = DateTime.utc(2026, 12, 19, 10, 53);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mt_sync');
    src = FakeSource();
    sync = MangaSyncService(source: src, cacheRoot: p.join(tmp.path, 'cache'));
  });
  tearDown(() => tmp.delete(recursive: true));

  List<String> tmpFiles() => Directory(tmp.path)
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.tmp'))
      .map((f) => f.path)
      .toList();

  test('처음엔 받아서 캐시에 쓰고, 같으면 다시 받지 않아요', () async {
    src.putJson(ref.outPath, sampleChapter(), t0);
    expect(await sync.cachedChapter(ref), isNull);
    final r1 = await sync.syncChapter(ref);
    expect(r1.status, SyncStatus.updated);
    expect(r1.value!.pages, hasLength(3));
    expect(src.downloads, 1);
    expect((await sync.cachedChapter(ref))!.chapter, 84);
    expect(sync.paths.chapter(ref).path,
        endsWith(p.join('다크_개더링', '84화', 'out', 'chapter_84_kr.json')));

    // 새 서비스(앱 재시작)도 상태 파일로 같은 걸 알아봐요
    final again =
        MangaSyncService(source: src, cacheRoot: p.join(tmp.path, 'cache'));
    final r2 = await again.syncChapter(ref);
    expect(r2.status, SyncStatus.unchanged);
    expect(src.downloads, 1);
    expect(tmpFiles(), isEmpty);
  });

  test('modifiedTime이 바뀌고 updated_at이 새것이면 교체', () async {
    src.putJson(ref.outPath, sampleChapter(), t0);
    await sync.syncChapter(ref);
    src.putJson(
        ref.outPath,
        sampleChapter(updatedAt: '2026-12-20T09:00:00+09:00', ko: '고침'),
        t0.add(const Duration(hours: 1)));
    final r = await sync.syncChapter(ref);
    expect(r.status, SyncStatus.updated);
    expect(
        (await sync.cachedChapter(ref))!.pageAt(1)!.lines.first.ko, '고침 1-1');
  });

  test('원격 파일의 updated_at이 캐시보다 오래되면 그대로 둬요', () async {
    src.putJson(ref.outPath,
        sampleChapter(updatedAt: '2026-12-20T00:00:00Z', ko: '새것'), t0);
    await sync.syncChapter(ref);
    src.putJson(
        ref.outPath,
        sampleChapter(updatedAt: '2026-12-01T00:00:00Z', ko: '옛것'),
        t0.add(const Duration(hours: 2)));
    final r = await sync.syncChapter(ref);
    expect(r.status, SyncStatus.keptNewer);
    expect(r.value!.pageAt(1)!.lines.first.ko, '새것 1-1');
    expect(
        (await sync.cachedChapter(ref))!.pageAt(1)!.lines.first.ko, '새것 1-1');
    // 다음엔 같은 modifiedTime이라 받지 않아요
    await sync.syncChapter(ref);
    expect(src.downloads, 2);
  });

  test('깨진 JSON은 캐시를 지키고 .tmp를 남기지 않아요', () async {
    src.putJson(ref.outPath, sampleChapter(), t0);
    await sync.syncChapter(ref);
    src.files[ref.outPath] = FakeFile(
        utf8.encode('{"chapter": 84, "pages": [ 깨짐'),
        t0.add(const Duration(hours: 1)));
    final r = await sync.syncChapter(ref);
    expect(r.status, SyncStatus.failed);
    expect(r.error!.code, RemoteErrorCode.invalid);
    expect(r.value!.pages, hasLength(3));
    expect((await sync.cachedChapter(ref))!.pages, hasLength(3));
    expect(tmpFiles(), isEmpty);
  });

  test('오프라인이면 캐시를 그대로 돌려줘요', () async {
    src.putJson(ref.outPath, sampleChapter(), t0);
    await sync.syncChapter(ref);
    src.offline = true;
    final r = await sync.syncChapter(ref);
    expect(r.status, SyncStatus.failed);
    expect(r.error!.code, RemoteErrorCode.offline);
    expect(r.value!.chapter, 84);
    expect((await sync.cachedChapter(ref))!.chapter, 84);
  });

  test('없는 화 · 한 자리 화는 0 붙인 이름도 찾아요', () async {
    expect((await sync.syncChapter(ref)).status, SyncStatus.notFound);
    const r8 = ChapterRef('A', 8);
    src.putJson('A/8화/out/chapter_08_kr.json', sampleChapter(chapter: 8), t0);
    final r = await sync.syncChapter(r8);
    expect(r.status, SyncStatus.updated);
    expect((await sync.cachedChapter(r8))!.chapter, 8);
  });

  test('동시에 불러도 한 번만 받아요', () async {
    src.putJson(ref.outPath, sampleChapter(), t0);
    src.delay = const Duration(milliseconds: 30);
    final rs =
        await Future.wait([sync.syncChapter(ref), sync.syncChapter(ref)]);
    expect(rs.map((r) => r.status), everyElement(SyncStatus.updated));
    expect(src.downloads, 1);
  });

  test('남은 .tmp 정리 · writeAtomic', () async {
    final f = File(p.join(tmp.path, 'cache', 'x', 'a.json'));
    await writeAtomic(f, utf8.encode('{"a":1}'));
    expect(await f.readAsString(), '{"a":1}');
    await File('${f.path}.tmp').writeAsString('half');
    expect(await sync.sweepTemp(), 1);
    expect(tmpFiles(), isEmpty);
    expect(await f.readAsString(), '{"a":1}');
  });

  group('용어집 증분 캐싱', () {
    test('바뀔 때만 받고 변화 수를 알려 줘요', () async {
      src.putJson(ref.glossaryPath, sampleGlossary(), t0, 'md5a');
      final r1 = await sync.syncGlossary(ref.series);
      expect(r1.status, SyncStatus.updated);
      expect(r1.diff!.added, 2);
      expect(
          (await sync.syncGlossary(ref.series)).status, SyncStatus.unchanged);
      expect(src.downloads, 1);

      src.putJson(
          ref.glossaryPath,
          sampleGlossary(updatedAt: '2026-12-21T00:00:00+09:00', terms: [
            {'src': 'onmyoji', 'ko': '음양사'},
            {'src': 'Shikigami', 'ko': '시키가미'},
            {'src': 'Miko', 'ko': '무녀'},
          ]),
          t0,
          'md5b'); // 시간은 같아도 md5가 다르면 받아요
      final r3 = await sync.syncGlossary(ref.series);
      expect(r3.status, SyncStatus.updated);
      expect([r3.diff!.added, r3.diff!.changed, r3.diff!.removed], [1, 1, 0]);
      expect((await sync.cachedGlossary(ref.series))!.terms, hasLength(3));
      expect(src.downloads, 2);
    });
  });

  group('LocalFolderAdapter (읽기 전용)', () {
    late Directory root;
    Map<String, String> snapshot() => {
          for (final e in root.listSync(recursive: true))
            e.path: e is File
                ? '${e.lengthSync()}:${e.lastModifiedSync().millisecondsSinceEpoch}'
                : 'dir',
        };

    setUp(() async {
      root = Directory(p.join(tmp.path, 'MangaTranslate'));
      final raw = Directory(p.join(root.path, '다크 개더링', '84화', 'raw'));
      await raw.create(recursive: true);
      await File(p.join(raw.path, '1.jpg')).writeAsBytes([1, 2, 3]);
      final out = Directory(p.join(root.path, '다크 개더링', '84화', 'out'));
      await out.create(recursive: true);
      await File(p.join(out.path, 'chapter_84_kr.json'))
          .writeAsString(jsonEncode(sampleChapter()));
      final meta = Directory(p.join(root.path, '다크 개더링', 'meta'));
      await meta.create(recursive: true);
      await File(p.join(meta.path, 'glossary.json'))
          .writeAsString(jsonEncode(sampleGlossary()));
    });

    test('동기화해도 폴더(raw · out · meta)는 한 바이트도 안 바뀌어요', () async {
      final before = snapshot();
      final adapter =
          LocalFolderAdapter(LocalFolderAdapter.resolveRoot(tmp.path));
      expect(adapter.root, root.path);
      final s = MangaSyncService(
          source: adapter, cacheRoot: p.join(tmp.path, 'cache'));
      expect((await s.syncGlossary(ref.series)).status, SyncStatus.updated);
      expect((await s.syncChapter(ref)).status, SyncStatus.updated);
      expect((await s.syncChapter(ref)).status, SyncStatus.unchanged);
      expect(snapshot(), before);
    });

    test('.. · 절대 경로는 거절', () async {
      final a = LocalFolderAdapter(root.path);
      expect(() => a.download('../secret'), throwsA(isA<RemoteFailure>()));
      expect(() => a.stat('/etc/passwd'), throwsA(isA<RemoteFailure>()));
      expect(await a.stat('없는/파일.json'), isNull);
    });

    test('폴더가 사라지면 offline', () async {
      final a = LocalFolderAdapter(p.join(tmp.path, 'nope'));
      expect(
          () => a.stat('a.json'),
          throwsA(isA<RemoteFailure>()
              .having((e) => e.code, 'code', RemoteErrorCode.offline)));
    });
  });

  test('clearCache는 앱 캐시만 지워요', () async {
    src.putJson(ref.outPath, sampleChapter(), t0);
    await sync.syncChapter(ref);
    await sync.clearCache();
    expect(await sync.cachedChapter(ref), isNull);
    expect(src.files, contains(ref.outPath));
  });
}
