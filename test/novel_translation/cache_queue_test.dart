import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/features/novel_translation/chunker.dart';
import 'package:toonhub/features/novel_translation/novel_text_translator.dart';
import 'package:toonhub/features/novel_translation/novel_translation_cache.dart';
import 'package:toonhub/features/novel_translation/novel_translation_export.dart';
import 'package:toonhub/features/novel_translation/novel_translation_queue.dart';
import 'package:toonhub/features/novel_translation/novel_translation_settings.dart';
import 'package:toonhub/novel/novel_book.dart';

import 'fakes.dart';

Future<void> waitFor(bool Function() ok, {int ms = 4000}) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TestFailure('시간 안에 끝나지 않았어요');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late Directory tmp;
  final s = NovelTranslationSettings.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    s.debugReset();
    s.enabled = true;
    s.requestDelayMs = 1;
    s.maxChunkChars = 40;
    tmp = Directory.systemTemp.createTempSync('nt');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  NovelTranslationCache cache() =>
      NovelTranslationCache(root: () async => p.join(tmp.path, 'nt'));

  group('캐시', () {
    test('키: 책 · 화 · 원문 · 모델 · 프롬프트 · 용어집 중 하나만 바뀌어도 달라요', () {
      String k(
              {String book = '/a.txt',
              int ch = 0,
              String title = '1화',
              String src = 'h',
              String model = 'm',
              int pv = 1,
              String gv = '0'}) =>
          novelChunkKey(
              bookPath: book,
              chapter: ch,
              chapterTitle: title,
              sourceHash: src,
              model: model,
              promptVersion: pv,
              glossaryVersion: gv);
      final base = k();
      for (final other in [
        k(book: '/b.txt'),
        k(ch: 1),
        k(title: '2화'),
        k(src: 'x'),
        k(model: 'm2'),
        k(pv: 2),
        k(gv: '1'),
      ]) {
        expect(other, isNot(base));
      }
      expect(k(), base);
      expect(s.glossaryVersion, '0');
      s.glossary['アリス'] = '앨리스';
      expect(s.glossaryVersion, isNot('0'));
    });

    test('저장 · 읽기 · 개수 검사 · 책 / 전체 비우기 (원본은 그대로)', () async {
      final src = File(p.join(tmp.path, 'book.txt'))..writeAsStringSync('원문');
      final c = cache();
      await c.write(src.path, 'k1', ['가', '나']);
      await c.write('/other.txt', 'k2', ['다']);
      expect(await c.read(src.path, 'k1'), ['가', '나']);
      expect(await c.read(src.path, 'k1', expected: 3), isNull);
      expect(await c.read(src.path, 'none'), isNull);
      expect((await c.stats()).files, 2);
      expect(await c.clearBook(src.path), 1);
      expect(await c.read(src.path, 'k1'), isNull);
      expect(await c.read('/other.txt', 'k2'), ['다']);
      expect(await c.clearAll(), 1);
      expect(src.readAsStringSync(), '원문');
    });

    test('자동 만료: 기간 · LRU 용량, 지금 책 · 북마크 책은 보호', () async {
      final c = cache();
      final now = DateTime.now();
      Future<void> put(String book, String key, int ageDays, int size) async {
        await c.write(book, key, ['x' * size]);
        final f = File(p.join(tmp.path, 'nt', novelBookKey(book), '$key.json'));
        await f.setLastModified(now.subtract(Duration(days: ageDays)));
      }

      await put('/old.txt', 'a', 40, 10);
      await put('/keep.txt', 'b', 40, 10); // 오래됐지만 보호
      await put('/lru.txt', 'c', 5, 3000);
      await put('/lru.txt', 'd', 1, 3000);
      final removed = await c.prune(
          maxAge: const Duration(days: 30),
          maxBytes: 4000,
          protectedBooks: {'/keep.txt'},
          now: now);
      expect(removed, 2); // old(기간) + c(가장 오래 안 읽은 LRU)
      expect(await c.read('/old.txt', 'a'), isNull);
      expect(await c.read('/keep.txt', 'b'), isNotNull);
      expect(await c.read('/lru.txt', 'c'), isNull);
      expect(await c.read('/lru.txt', 'd'), isNotNull);
    });
  });

  group('큐', () {
    final paras = [for (var i = 0; i < 8; i++) '문단$i 내용입니다 열 글자'];

    NovelTranslationQueue make(FakeNovelTranslator f,
            {NovelTranslationCache? c, Future<bool> Function()? net}) =>
        NovelTranslationQueue(
            settings: s,
            translator: () => f,
            cache: c ?? cache(),
            isUnmetered: net ?? () async => true,
            random: math.Random(1))
          ..backoffBaseMs = 5;

    test('백그라운드: 화 전체를 차례로, 다 끝나야 보여요 · 즉시 캐시 저장 · 카운터', () async {
      final f = FakeNovelTranslator();
      final q = make(f);
      addTearDown(q.dispose);
      final seen = <int>[];
      q.addListener(() {
        if (q.state == NovelQueueState.running && q.doneCount < q.total) {
          // 진행 중에는 아직 아무것도 보이지 않아요
          seen.add(q.shownTranslations.length);
        }
      });
      await q.open('/b.txt', 0, '1화', paras);
      expect(q.total, greaterThan(2));
      await waitFor(() => q.state == NovelQueueState.done);
      expect(seen.every((n) => n == 0), isTrue);
      expect(q.shownTranslations.length, paras.length);
      expect(q.shownTranslations[3], 'KO:${paras[3]}');
      expect(q.statusLine, contains('백그라운드 · 완료'));
      // 차례대로
      expect([for (final c in f.calls) c.first.para],
          [for (final c in chunkParagraphs(paras, maxChars: 40)) c.firstPara]);
      expect(q.sessionRequests, q.total);
      expect(q.dailyRequests, q.total);
      expect(q.sessionTokens, 15 * q.total);
      // 다시 열면 캐시에서 (요청 없음)
      final f2 = FakeNovelTranslator();
      final q2 = make(f2);
      addTearDown(q2.dispose);
      await q2.open('/b.txt', 0, '1화', paras);
      expect(q2.state, NovelQueueState.done);
      expect(f2.calls, isEmpty);
    });

    test('실시간: 지금 보이는 쪽 청크부터, 끝난 청크는 바로 보여요', () async {
      s.mode = NovelTranslateMode.realtime;
      final f = FakeNovelTranslator();
      final q = make(f);
      addTearDown(q.dispose);
      await q.open('/r.txt', 0, '1화', paras, visible: {6, 7});
      await waitFor(() => f.calls.isNotEmpty);
      expect(f.calls.first.map((u) => u.para), contains(6));
      await waitFor(() => q.shownTranslations.containsKey(6));
      expect(q.complete, isFalse); // 아직 다 안 끝났어도 보여요
      await waitFor(() => q.state == NovelQueueState.done);
    });

    test('백그라운드에서 "지금 이 쪽만": 그 청크만 먼저, 바로 보여요', () async {
      final f = FakeNovelTranslator()..gate = Completer();
      final q = make(f);
      addTearDown(q.dispose);
      await q.open('/n.txt', 0, '1화', paras);
      await waitFor(() => f.calls.length == 1); // 0번 청크가 진행 중
      q.translateNow({7});
      f.gate!.complete();
      f.gate = null;
      await waitFor(() => f.calls.length >= 2);
      expect(f.calls[1].map((u) => u.para), contains(7));
      await waitFor(() => q.shownTranslations.containsKey(7));
      expect(q.shownTranslations.containsKey(0), isFalse); // 0번은 화 완료 전엔 숨김
      await waitFor(() => q.state == NovelQueueState.done);
      expect(q.shownTranslations.containsKey(0), isTrue);
    });

    test('429: Retry-After 만큼 쉬고 이어서 · 없으면 백오프', () async {
      final f = FakeNovelTranslator();
      f.script.addAll([
        const NovelTranslateFailure(
            NovelFailCode.rateLimited, 'HTTP 429', Duration(milliseconds: 150)),
        const NovelTranslateFailure(NovelFailCode.rateLimited, 'HTTP 429'),
      ]);
      final q = make(f);
      addTearDown(q.dispose);
      final states = <NovelQueueState>{};
      String? line;
      q.addListener(() {
        states.add(q.state);
        if (q.state == NovelQueueState.rateLimited) line ??= q.statusLine;
      });
      final t0 = DateTime.now();
      await q.open('/l.txt', 0, '1화', paras);
      await waitFor(() => q.state == NovelQueueState.done);
      expect(states, contains(NovelQueueState.rateLimited));
      expect(line, contains('429 대기'));
      expect(DateTime.now().difference(t0).inMilliseconds,
          greaterThanOrEqualTo(150));
      expect(f.calls.length, q.total + 2); // 같은 청크를 다시
      expect(q.consecutiveFailures, 0);
    });

    test('문단 수 불일치 · 빈 응답은 저장하지 않고 재시도', () async {
      final c = cache();
      final f = FakeNovelTranslator();
      f.script.addAll([
        <String>['하나뿐'], // 개수 불일치
        const NovelTranslateFailure(NovelFailCode.mismatch, '빈 번역'),
      ]);
      final q = make(f, c: c);
      addTearDown(q.dispose);
      await q.open('/m.txt', 0, '1화', paras);
      await waitFor(() => q.state == NovelQueueState.done);
      expect(f.calls.length, q.total + 2);
      expect((await c.stats()).files, q.total);
      expect(q.shownTranslations[0], 'KO:${paras[0]}');
    });

    test('연속 실패 임계값 → 자동 일시정지, 남은 청크 수 · 상태 보존 → 재개', () async {
      s.failThreshold = 2;
      final f = FakeNovelTranslator();
      f.script.addAll([
        const NovelTranslateFailure(NovelFailCode.network, 'x'),
        const NovelTranslateFailure(NovelFailCode.network, 'y'),
      ]);
      final q = make(f);
      addTearDown(q.dispose);
      await q.open('/p.txt', 0, '1화', paras);
      await waitFor(() => q.state == NovelQueueState.paused);
      expect(q.reason, contains('연속 실패 2회'));
      expect(q.remaining, q.total);
      expect(q.statusLine, contains('일시정지'));
      expect(await q.savedRemaining(), q.total);
      // 앱을 다시 열어도 일시정지 그대로 (자동으로 요청하지 않음)
      final f2 = FakeNovelTranslator();
      final q2 = make(f2);
      addTearDown(q2.dispose);
      await q2.open('/p.txt', 0, '1화', paras);
      expect(q2.state, NovelQueueState.paused);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(f2.calls, isEmpty);
      q2.resume();
      await waitFor(() => q2.state == NovelQueueState.done);
      expect(await q2.savedRemaining(), isNull);
    });

    test('API 키 없음 → 즉시 중단 (요청 없음) · Wi-Fi 전용인데 아님 → 일시정지', () async {
      final f = FakeNovelTranslator(configured: false);
      final q = make(f);
      addTearDown(q.dispose);
      await q.open('/k.txt', 0, '1화', paras);
      await waitFor(() => q.state == NovelQueueState.stopped);
      expect(q.reason, contains('API 키'));
      expect(f.calls, isEmpty);

      s.wifiOnly = true;
      final f2 = FakeNovelTranslator();
      final q2 = make(f2, net: () async => false);
      addTearDown(q2.dispose);
      await q2.open('/w.txt', 0, '1화', paras);
      await waitFor(() => q2.state == NovelQueueState.paused);
      expect(q2.reason, contains('Wi-Fi'));
      expect(f2.calls, isEmpty);
    });

    test('일시정지 · 취소 · 강제 재번역', () async {
      final c = cache();
      final f = FakeNovelTranslator()..gate = Completer();
      final q = make(f, c: c);
      addTearDown(q.dispose);
      await q.open('/x.txt', 0, '1화', paras);
      await waitFor(() => f.calls.length == 1);
      q.pause();
      f.gate!.complete();
      f.gate = null;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(q.state, NovelQueueState.paused);
      expect(f.calls.length, 1); // 진행 중이던 것만 끝내고 멈춤
      expect(q.doneCount, 1);
      q.cancel();
      expect(q.state, NovelQueueState.idle);
      q.resume();
      await waitFor(() => q.state == NovelQueueState.done);
      final before = f.calls.length;
      f.map = (t) => 'NEW:$t';
      await q.retranslate(paras: {0});
      await waitFor(() =>
          q.state == NovelQueueState.done && f.calls.length == before + 1);
      expect(q.shownTranslations[0], 'NEW:${paras[0]}');
      expect(q.shownTranslations[7], 'KO:${paras[7]}');
    });

    test('직전 문맥 · 용어집이 요청에 들어가요', () async {
      s.glossary['문단'] = 'Paragraph';
      final f = FakeNovelTranslator();
      final q = make(f);
      addTearDown(q.dispose);
      await q.open('/c.txt', 0, '1화', paras);
      await waitFor(() => q.state == NovelQueueState.done);
      expect(f.requests.first.context, isEmpty);
      expect(f.requests[1].context, contains('KO:'));
      expect(f.requests[1].glossary, {'문단': 'Paragraph'});
      expect(f.requests.first.chapterTitle, '1화');
    });
  });

  test('내보내기: 번역본 TXT · 병기 (없는 문단은 원문)', () async {
    final book = NovelBook(path: '/e.txt', title: '책', chapters: const [
      NovelChapter('1화', ['첫 문단', '둘째 문단']),
      NovelChapter('2화', ['셋째 문단']),
    ]);
    final c = cache();
    final ch =
        chunkParagraphs(book.chapters[0].paragraphs, maxChars: s.maxChunkChars)
            .first;
    await c.write(
        book.path,
        novelChunkKey(
            bookPath: book.path,
            chapter: 0,
            chapterTitle: '1화',
            sourceHash: ch.sourceHash,
            model: 'm',
            promptVersion: NovelTranslationSettings.promptVersion,
            glossaryVersion: s.glossaryVersion),
        ['First', 'Second']);
    final ko =
        await buildNovelExport(book, bilingual: false, model: 'm', cache: c);
    expect(ko.translated, 2);
    expect(ko.total, 3);
    expect(ko.text, '1화\n\nFirst\nSecond\n\n\n2화\n\n셋째 문단');
    final bi =
        await buildNovelExport(book, bilingual: true, model: 'm', cache: c);
    expect(bi.text, contains('첫 문단\nFirst\n\n둘째 문단\nSecond'));
    expect(bi.text, contains('셋째 문단'));
  });
}
