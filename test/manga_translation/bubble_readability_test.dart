import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/assist/viewer_sheet.dart';
import 'package:toonhub/features/manga_translation/manga_translation.dart';
import 'package:toonhub/features/manga_translation/translation_settings.dart';
import 'package:toonhub/reader/local_book.dart';
import 'package:toonhub/reader/reader_screen.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/spread.dart';

import 'fakes.dart';

final _png = Uint8List.fromList([
  137,
  80,
  78,
  71,
  13,
  10,
  26,
  10,
  0,
  0,
  0,
  13,
  73,
  72,
  68,
  82,
  0,
  0,
  0,
  2,
  0,
  0,
  0,
  2,
  8,
  2,
  0,
  0,
  0,
  253,
  212,
  154,
  115,
  0,
  0,
  0,
  19,
  73,
  68,
  65,
  84,
  120,
  156,
  99,
  248,
  207,
  192,
  240,
  159,
  1,
  140,
  255,
  51,
  48,
  0,
  0,
  31,
  238,
  3,
  253,
  53,
  27,
  0,
  51,
  0,
  0,
  0,
  0,
  73,
  69,
  78,
  68,
  174,
  66,
  96,
  130
]);

Map<String, dynamic> _line(String id, String ko, List<double> box,
        {String kind = ''}) =>
    {
      'id': id,
      'src': 'src $id',
      'ko': ko,
      'note': '',
      'box': box,
      if (kind.isNotEmpty) 'kind': kind
    };

/// 1~3쪽에 좌표 있는 줄: 보통 대사 · 짧은 "…" · 세로로 긴 말풍선
Map<String, dynamic> _chapter() => {
      'chapter': 84,
      'updated_at': '2026-12-19T19:53:08+09:00',
      'pages': [
        for (var pg = 1; pg <= 3; pg++)
          {
            'page': pg,
            'raw_file': '$pg.jpg',
            'status': 'translated',
            'lines': [
              _line('p$pg-a', '서둘러!', [0.1, 0.1, 0.3, 0.6]),
              _line('p$pg-b', '…', [0.5, 0.45, 0.53, 0.49]),
              _line('p$pg-c', '세로 말풍선', [0.4, 0.85, 0.95, 0.9]),
            ]
          }
      ]
    };

void main() {
  group('글자 맞추기 기준', () {
    test('짧은 "…"은 좁은 칸에서도 글자로 (아이콘 폴백 아님, 7pt까지)', () {
      final f = fitBubbleText('…', const Size(14, 13));
      expect(f.fallback, isFalse);
      expect(f.fontSize, greaterThanOrEqualTo(7));
      expect(f.padding, 1.5);
    });

    test('좁고 긴 상자는 세로로 쌓고 띄어쓰기는 빼요', () {
      final f = fitBubbleText('세로 말풍선', const Size(18, 120));
      expect(f.vertical, isTrue);
      expect(f.text, '세\n로\n말\n풍\n선');
      expect(f.maxLines, 5);
    });

    test('한 줄 칸에 긴 대사: 절반 이상 보이면 …로 줄이고, 그보다 적으면 아이콘', () {
      final e = fitBubbleText('이 대사는 한 줄 칸에 다 들어가지 않아요', const Size(130, 16));
      expect(e.ellipsis, isTrue);
      expect(e.fallback, isFalse);
      expect(e.maxLines, 1);
      final x = fitBubbleText(
          '이 대사는 아주 길어서 한 줄 칸에 절반도 들어가지 않아요 정말로요', const Size(40, 14));
      expect(x.fallback, isTrue);
    });

    test('여백 · 라운드는 상자 크기에 맞춰 (작은 칩이 뭉개지지 않게)', () {
      expect(bubblePadding(const Size(10, 10)), 1.5);
      expect(bubblePadding(const Size(30, 30)), closeTo(2.4, 0.01));
      expect(bubblePadding(const Size(200, 100)), 4);
      expect(bubbleRadius(const Size(10, 10)), 3);
      expect(bubbleRadius(const Size(200, 100)), 8);
      expect(bubbleLineHeight, 1.12);
    });

    test('화면 가장자리에 조금 걸치면 안으로 밀고, 많이 벗어나면 그대로', () {
      const view = Rect.fromLTWH(0, 0, 400, 600);
      expect(nudgeIntoView(const Rect.fromLTWH(370, 10, 40, 20), view),
          const Rect.fromLTWH(360, 10, 40, 20)); // 10/40 = 25% 걸침 → 안으로
      expect(nudgeIntoView(const Rect.fromLTWH(-8, 585, 40, 20), view),
          const Rect.fromLTWH(0, 580, 40, 20));
      expect(nudgeIntoView(const Rect.fromLTWH(380, 10, 60, 20), view),
          const Rect.fromLTWH(380, 10, 60, 20)); // 1/3 넘게 벗어남 → 그대로
    });
  });

  group('오버레이: 1.0x · 확대 · 2쪽 펼침', () {
    late Directory tmp;
    const ref = ChapterRef('다크 개더링', 84);
    const img = Size(800, 1200);

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      TranslationSettings.instance.debugReset();
      tmp = Directory.systemTemp.createTempSync('mt_read');
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<TranslationSession> session(WidgetTester t) async {
      final src = FakeSource()
        ..putJson(ref.outPath, _chapter(), DateTime.utc(2026, 12, 19));
      final s = TranslationSession(
          ref: ref,
          cacheRoot: () async => p.join(tmp.path, 'c'),
          source: () => src);
      await t.runAsync(s.start);
      addTearDown(s.dispose);
      return s;
    }

    Future<void> pump(WidgetTester t, TranslationSession s, Size size,
        List<PageSlot> slots, List<VisiblePage> pages, Matrix4 m) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Stack(children: [
            Positioned.fill(
              child: TranslationOverlay(
                  session: s,
                  pages: pages,
                  bottomBar: SheetBottomBar.none,
                  slots: slots,
                  transform: m),
            ),
          ]),
        ),
      ));
      await t.pump();
    }

    Rect chip(WidgetTester t, String id) =>
        t.getRect(find.byKey(Key('mt-bubble-chip-$id')));

    /// 글자가 칩 밖으로 넘치지 않았는지 (말줄임이 아니면 줄 수도 넘치지 않음)
    void expectNoOverflow(WidgetTester t, String id) {
      final para = t
          .renderObject<RenderParagraph>(find.byKey(Key('mt-bubble-text-$id')));
      final text = t.widget<Text>(find.byKey(Key('mt-bubble-text-$id')));
      if (text.overflow != TextOverflow.ellipsis) {
        expect(para.didExceedMaxLines, isFalse, reason: id);
      }
      final c = chip(t, id);
      final r = t.getRect(find.byKey(Key('mt-bubble-text-$id')));
      expect(r.left >= c.left - 0.5 && r.right <= c.right + 0.5, isTrue,
          reason: '$id $r in $c');
      expect(r.top >= c.top - 0.5 && r.bottom <= c.bottom + 0.5, isTrue,
          reason: '$id $r in $c');
    }

    testWidgets('1.0x: 칩은 상자 가운데 · 상자 안 · 글자보다 크지 않게 (컷을 덜 가림)', (t) async {
      final s = await session(t);
      const size = Size(400, 600);
      await pump(
          t,
          s,
          size,
          [const PageSlot(0, Rect.fromLTWH(0, 0, 400, 600), imageSize: img)],
          const [VisiblePage(0)],
          Matrix4.identity());
      // 상자 [0.1, 0.1, 0.3, 0.6] → (40, 60)-(240, 180)
      const box = Rect.fromLTRB(40, 60, 240, 180);
      final c = chip(t, 'p1-a');
      expect((c.center - box.center).distance, lessThan(0.6));
      expect(
          box.contains(c.topLeft) &&
              box.contains(c.bottomRight - const Offset(0.01, 0.01)),
          isTrue);
      expect(c.width * c.height,
          lessThan(box.width * box.height * 0.5)); // 짧은 대사는 칩이 작게
      expectNoOverflow(t, 'p1-a');
      // 짧은 "…": 글자로 (아이콘 아님)
      expect(find.byKey(const Key('mt-bubble-text-p1-b')), findsOneWidget);
      expect(find.byKey(const Key('mt-bubble-fallback-p1-b')), findsNothing);
      expectNoOverflow(t, 'p1-b');
      // 세로 말풍선: 세로로 쌓기
      expect(t.widget<Text>(find.byKey(const Key('mt-bubble-text-p1-c'))).data,
          contains('\n'));
      expectNoOverflow(t, 'p1-c');
      // 배경은 반투명 · 모서리는 상자에 맞게
      final deco = t
          .widget<Container>(find.byKey(const Key('mt-bubble-chip-p1-a')))
          .decoration as BoxDecoration;
      expect(deco.color!.a, closeTo(0.82, 0.01));
      expect((deco.borderRadius as BorderRadius).topLeft.x, 8);
    });

    testWidgets('확대 2배 + 이동: 칩 중심이 확대된 상자 중심과 같고 글자는 넘치지 않아요', (t) async {
      final s = await session(t);
      const size = Size(400, 600);
      final m = Matrix4.identity()
        ..translateByDouble(-60, -80, 0, 1)
        ..scaleByDouble(2, 2, 1, 1);
      await pump(
          t,
          s,
          size,
          [const PageSlot(0, Rect.fromLTWH(0, 0, 400, 600), imageSize: img)],
          const [VisiblePage(0)],
          m);
      // (40,60)-(240,180) × 2 - (60,80) = (20,40)-(420,280): 오른쪽이 20(5%) 걸쳐 안으로 밀림
      final box = nudgeIntoView(
          MatrixUtils.transformRect(m, const Rect.fromLTRB(40, 60, 240, 180)),
          const Rect.fromLTWH(0, 0, 400, 600));
      expect(box, const Rect.fromLTRB(0, 40, 400, 280));
      expect((chip(t, 'p1-a').center - box.center).distance, lessThan(0.6));
      expect(chip(t, 'p1-a').right, lessThanOrEqualTo(400.01)); // 잘리지 않음
      expectNoOverflow(t, 'p1-a');
      expectNoOverflow(t, 'p1-b');
      // 확대로 화면 밖에 크게 벗어난 세로 말풍선은 억지로 끌어오지 않아요
      final c =
          MatrixUtils.transformRect(m, const Rect.fromLTRB(340, 240, 360, 570));
      expect(c.bottom, greaterThan(600));
    });

    testWidgets('2쪽 펼침 (왼→오 · 오→왼): 각 쪽 칩이 자기 절반 안, 중심이 계산과 같아요', (t) async {
      final s = await session(t);
      const size = Size(900, 600);
      for (final rtl in [false, true]) {
        final slots = slotsFor(
                viewport: size, spread: [1, 2], rtl: rtl, isSpreadMode: true)
            .map((e) => e.withImageSize(img))
            .toList();
        await pump(t, s, size, slots, const [VisiblePage(1), VisiblePage(2)],
            Matrix4.identity());
        for (final sl in slots) {
          final id = 'p${sl.index + 1}-a';
          final imgRect = containRect(img, sl.slot, sl.alignment);
          final want = boxToView(
              const NormBox(0.1, 0.1, 0.3, 0.6), imgRect, Matrix4.identity());
          final c = chip(t, id);
          expect((c.center - want.center).distance, lessThan(0.6),
              reason: 'rtl=$rtl $id');
          expect(c.left >= sl.slot.left && c.right <= sl.slot.right, isTrue,
              reason: 'rtl=$rtl $id $c in ${sl.slot}');
          expectNoOverflow(t, id);
        }
      }
    });

    testWidgets('가장자리에 조금 걸친 칩은 잘리지 않게 안으로', (t) async {
      final s = await session(t);
      const size = Size(400, 600);
      // 그림을 살짝 오른쪽으로 밀어 세로 말풍선이 화면 오른쪽에 걸치게
      final m = Matrix4.identity()..translateByDouble(45, 0, 0, 1);
      await pump(
          t,
          s,
          size,
          [const PageSlot(0, Rect.fromLTWH(0, 0, 400, 600), imageSize: img)],
          const [VisiblePage(0)],
          m);
      final c = t.getRect(find.byKey(const Key('mt-bubble-1-p1-c')));
      expect(c.right, lessThanOrEqualTo(400 + 0.01));
    });
  });

  group('실제 뷰어', () {
    late Directory tmp;
    late String rawDir;
    final ts = TranslationSettings.instance;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await ReaderSettings.instance.load();
      final mm =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final name in ['toggle', 'isEnabled']) {
        mm.setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
          (_) async => const StandardMessageCodec()
              .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
        );
      }
      ts.debugReset();
      TranslationLog.instance.printer = (_) {};
      tmp = Directory.systemTemp.createTempSync('mt_read_reader');
      final root = p.join(tmp.path, 'MangaTranslate', '다크 개더링', '84화');
      rawDir = p.join(root, 'raw');
      Directory(rawDir).createSync(recursive: true);
      for (var i = 1; i <= 3; i++) {
        File(p.join(rawDir, '$i.jpg')).writeAsBytesSync(_png);
      }
      Directory(p.join(root, 'out')).createSync();
      File(p.join(root, 'out', 'chapter_84_kr.json'))
          .writeAsStringSync(jsonEncode(_chapter()));
      translationCacheRoot = () async => p.join(tmp.path, 'app_cache');
      await ts.update((s) {
        s.source = TranslationSourceKind.localFolder;
        s.localPath = tmp.path;
      });
    });
    tearDown(() {
      translationCacheRoot = defaultTranslationCacheRoot;
      ts.debugReset();
      tmp.deleteSync(recursive: true);
    });

    Future<void> settle(WidgetTester t, [int n = 80]) async {
      for (var i = 0; i < n; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await t.pump();
      }
    }

    Future<void> open(WidgetTester t, Size size) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final book = await t.runAsync(() => LocalBook.open(rawDir));
      await t.pumpWidget(MaterialApp(home: ReaderScreen(book: book!)));
      await settle(t);
    }

    testWidgets('1.0x → 더블탭 확대: 칩이 InteractiveViewer 행렬을 그대로 따라가요', (t) async {
      ReaderSettings.instance.update((s) => s.spreadMode = SpreadMode.off);
      await open(t, const Size(600, 900));
      // 2x2 그림 → 600x600, 세로 가운데 (y 150~750)
      const img = Rect.fromLTWH(0, 150, 600, 600);
      final box =
          boxToView(const NormBox(0.1, 0.1, 0.3, 0.6), img, Matrix4.identity());
      expect(
          (t.getRect(find.byKey(const Key('mt-bubble-chip-p1-a'))).center -
                  box.center)
              .distance,
          lessThan(0.6));
      // 가운데 더블탭 → 확대
      await t.tapAt(const Offset(300, 450));
      await t.pump(const Duration(milliseconds: 50));
      await t.tapAt(const Offset(300, 450));
      await t.pumpAndSettle();
      final m = t
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value;
      expect(m.getMaxScaleOnAxis(), greaterThan(1.01));
      final zoomed = MatrixUtils.transformRect(m, box);
      expect(
          (t.getRect(find.byKey(const Key('mt-bubble-chip-p1-a'))).center -
                  zoomed.center)
              .distance,
          lessThan(0.6));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('가로 2쪽 펼침: 2 · 3쪽 칩이 각자 왼쪽 · 오른쪽 절반 안', (t) async {
      ReaderSettings.instance.update((s) => s.spreadMode = SpreadMode.always);
      ReaderSettings.instance.saveLastPage(rawDir, 1); // [표지] [2 · 3]
      await open(t, const Size(900, 600));
      const half = 450.0;
      // 2x2 그림 → 각 절반 450x600에 450x450, 세로 가운데 (y 75~525)
      const left = Rect.fromLTWH(0, 75, 450, 450),
          right = Rect.fromLTWH(450, 75, 450, 450);
      for (final (id, img, inLeft) in [
        ('p2-a', left, true),
        ('p3-a', right, false)
      ]) {
        final want = boxToView(
            const NormBox(0.1, 0.1, 0.3, 0.6), img, Matrix4.identity());
        final c = t.getRect(find.byKey(Key('mt-bubble-chip-$id')));
        expect((c.center - want.center).distance, lessThan(0.6), reason: id);
        expect(inLeft ? c.right <= half : c.left >= half, isTrue,
            reason: '$id $c');
      }
      await t.pumpWidget(const SizedBox());
    });
  });
}
