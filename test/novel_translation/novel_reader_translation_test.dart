import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/features/novel_translation/novel_translation_queue.dart';
import 'package:toonhub/features/novel_translation/novel_translation_settings.dart';
import 'package:toonhub/novel/novel_book.dart';
import 'package:toonhub/novel/novel_reader_screen.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/reader_settings.dart';

import 'fakes.dart';

void main() {
  final ns = NovelSettings.instance;
  final nts = NovelTranslationSettings.instance;
  var n = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    await ns.load();
    ns.update((s) => s
      ..flow = NovelFlow.paged
      ..pagesPerTurn = 1);
    nts.debugReset();
    nts
      ..enabled = true
      ..requestDelayMs = 0
      ..maxChunkChars = 200;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
  });

  final paras = [
    for (var i = 0; i < 60; i++) '$i번째 문단. 주인공은 천천히 길을 걸으며 오래된 기억을 떠올렸다.'
  ];
  NovelBook book() => NovelBook(
      path: '/t/nt-${n++}.txt',
      title: '번역',
      chapters: [NovelChapter('1화', List.of(paras))]);

  Future<
          (
            NovelReaderScreenState,
            NovelTranslationQueue,
            FakeNovelTranslator,
            NovelBook
          )>
      open(WidgetTester t,
          {Size size = const Size(600, 900), FakeNovelTranslator? fake}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final f = fake ?? FakeNovelTranslator();
    final q = NovelTranslationQueue(
        translator: () => f,
        cache: MemoryNovelCache(),
        isUnmetered: () async => true);
    addTearDown(q.dispose);
    final b = book();
    await t.pumpWidget(
        MaterialApp(home: NovelReaderScreen(book: b, translationQueue: q)));
    await settle(t);
    return (
      t.state<NovelReaderScreenState>(find.byType(NovelReaderScreen)),
      q,
      f,
      b
    );
  }

  /// 렌더된 본문 문단 번호들 (예: '12번째', 'KO:12번째')
  List<int> indicesIn(WidgetTester t, Finder scope) => [
        for (final w in t.widgetList<Text>(
            find.descendant(of: scope, matching: find.byType(Text))))
          if (RegExp(r'^(?:KO:)?(\d+)번째').firstMatch(w.data ?? '')
              case final m?)
            int.parse(m.group(1)!)
      ];

  testWidgets('백그라운드(기본): 화가 끝나면 번역으로 바꿔 보여요 · 원본은 그대로', (t) async {
    final (st, q, f, b) = await open(t);
    expect(q.state, NovelQueueState.done);
    expect(find.textContaining('KO:0번째'), findsOneWidget);
    expect(find.text(paras[0]), findsNothing);
    // 원본 책 문단은 바뀌지 않아요
    expect(b.chapters.first.paragraphs, paras);
    expect(st.visibleParagraphs(), contains(0));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('병기: 원문 다음 줄에 번역 · 원문 표시: 번역 숨김', (t) async {
    nts.display = NovelTranslateDisplay.bilingual;
    await open(t);
    final a = t.getRect(find.text(paras[0]));
    final k = t.getRect(find.text('KO:${paras[0]}'));
    expect(k.top, greaterThan(a.top));
    await nts.update((s) => s.display = NovelTranslateDisplay.original);
    await settle(t);
    expect(find.text(paras[0]), findsOneWidget);
    expect(find.textContaining('KO:'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  for (final rtl in [false, true]) {
    testWidgets('2쪽 펼침 ${rtl ? '오→왼' : '왼→오'}: 좌우 쪽 문단 순서 · 번역 매핑이 꼬이지 않아요',
        (t) async {
      ns.update((s) => s
        ..pagesPerTurn = 2
        ..rtl = rtl);
      nts.mode = NovelTranslateMode.realtime;
      final (st, q, f, _) = await open(t, size: const Size(1280, 800));
      expect(st.spread, isTrue);
      final left = indicesIn(t, find.byKey(const ValueKey('spread-0-L')));
      final right = indicesIn(t, find.byKey(const ValueKey('spread-0-R')));
      expect(left, isNotEmpty);
      expect(right, isNotEmpty);
      // 각 면 안에서는 순서대로
      expect(left, [...left]..sort());
      expect(right, [...right]..sort());
      final first = rtl ? right : left, second = rtl ? left : right;
      expect(first.last, lessThanOrEqualTo(second.first));
      expect(first.first, 0);
      // 보이는 문단 = 두 면 모두 (실시간 모드는 이 청크들부터)
      expect(st.visibleParagraphs(), containsAll({...left, ...right}));
      expect(f.calls.first.map((u) => u.para), contains(0));
      // 번역이 들어온 뒤에도 번역 문단이 자기 원문 번호에 맞게
      expect(find.textContaining('KO:0번째'), findsOneWidget);
      for (final w in t.widgetList<Text>(find.textContaining('KO:'))) {
        final i = int.parse(RegExp(r'KO:(\d+)').firstMatch(w.data!)!.group(1)!);
        expect(w.data, startsWith('KO:${paras[i].substring(0, 3)}'));
      }
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('상단바 1줄 배지: 모드 · 진행 n/m · 일시정지 · 재개', (t) async {
    final f = FakeNovelTranslator()..gate = Completer();
    final (st, q, _, _) = await open(t, fake: f);
    await t.sendKeyEvent(LogicalKeyboardKey.keyM); // 메뉴(상단바) 열기
    await t.pump();
    final badge = find.byKey(const Key('nt-badge'));
    expect(t.widget<Text>(badge).data, startsWith('백그라운드 · 진행 0/'));
    await t.tap(find.byKey(const Key('nt-pause')));
    await t.pump();
    expect(t.widget<Text>(badge).data, contains('일시정지'));
    f.gate!.complete();
    f.gate = null;
    await settle(t);
    expect(q.state, NovelQueueState.paused);
    await t.tap(find.byKey(const Key('nt-resume')));
    await settle(t);
    expect(q.state, NovelQueueState.done);
    expect(t.widget<Text>(badge).data, contains('완료'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('보기 설정 시트: 번역 묶음 · 모드 바꾸기 · 지금 이 쪽만', (t) async {
    await open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.keyM);
    await t.pump();
    await t.tap(find.byKey(const Key('novel-settings')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('nt-section')), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('nt-mode-realtime')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('nt-mode-realtime')));
    await t.pump();
    expect(nts.mode, NovelTranslateMode.realtime);
    await t.ensureVisible(find.byKey(const Key('nt-now')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('nt-export-bilingual')), findsOneWidget);
    expect(find.byKey(const Key('nt-clear-book')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('문단 길게 누르기 → 이 문단 다시 번역', (t) async {
    final (st, q, f, _) = await open(t);
    final before = f.calls.length;
    f.map = (s) => 'RE:$s';
    await t.longPress(find.textContaining('KO:1번째'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('nt-para-retranslate')));
    await settle(t);
    expect(f.calls.length, before + 1);
    expect(f.calls.last.map((u) => u.para), contains(1));
    expect(find.textContaining('RE:1번째'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}
