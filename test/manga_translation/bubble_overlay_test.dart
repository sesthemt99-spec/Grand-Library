import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/assist/viewer_sheet.dart';
import 'package:toonhub/features/manga_translation/manga_translation.dart';

import 'fakes.dart';

/// 1쪽: 좌표 있는 줄 2개 + 아주 작은 상자 1개 + 좌표 없는 줄 1개 / 2쪽: 좌표 없음 (패널 폴백)
Map<String, dynamic> boxedChapter() => {
      'chapter': 84,
      'updated_at': '2026-12-19T19:53:08+09:00',
      'pages': [
        {
          'page': 1,
          'raw_file': '1.jpg',
          'status': 'translated',
          'lines': [
            {
              'id': 'p01-01',
              'src': 'Hurry!',
              'ko': '서둘러!',
              'note': '',
              'box': [0.1, 0.1, 0.2, 0.5]
            },
            {
              'id': 'p01-02',
              'src': 'BAM',
              'ko': '쾅',
              'note': '효과음',
              'kind': 'sfx',
              'box': [0.5, 0.5, 0.6, 0.9]
            },
            {
              'id': 'p01-03',
              'src': 'tiny text here',
              'ko': '아주 좁은 말풍선의 긴 대사',
              'note': '',
              'box': [0.7, 0.1, 0.75, 0.12]
            },
            {'id': 'p01-04', 'src': 'caption', 'ko': '좌표 없는 줄', 'note': ''},
          ]
        },
        {
          'page': 2,
          'raw_file': '2.jpg',
          'status': 'translated',
          'lines': [
            {'id': 'p02-01', 'src': 'no box', 'ko': '패널로 보여요', 'note': ''}
          ]
        }
      ]
    };

void main() {
  late Directory tmp;
  final settings = TranslationSettings.instance;
  const ref = ChapterRef('다크 개더링', 84);
  const viewport = Size(400, 600);
  const img = Size(800, 1200); // 400x600에 꼭 맞게 (0.5배)

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings.debugReset();
    tmp = Directory.systemTemp.createTempSync('mt_bubble');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<TranslationSession> session(WidgetTester t) async {
    final src = FakeSource()
      ..putJson(ref.outPath, boxedChapter(), DateTime.utc(2026, 12, 19));
    final s = TranslationSession(
        ref: ref,
        cacheRoot: () async => p.join(tmp.path, 'cache'),
        source: () => src);
    await t.runAsync(s.start);
    addTearDown(s.dispose);
    return s;
  }

  Future<void> pump(WidgetTester t, TranslationSession s,
      {List<VisiblePage> pages = const [VisiblePage(0)],
      List<PageSlot>? slots,
      Matrix4? transform,
      bool stable = true,
      Size size = viewport}) async {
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
              slots: slots ?? [PageSlot(0, Offset.zero & size, imageSize: img)],
              transform: transform ?? Matrix4.identity(),
              stable: stable,
            ),
          ),
        ]),
      ),
    ));
    await t.pump();
  }

  testWidgets('말풍선 오버레이: 상자 위치에 칩, 탭하면 원문 ↔ 번역, 길게 누르면 팝업', (t) async {
    final s = await session(t);
    await pump(t, s);
    final chip = find.byKey(const Key('mt-bubble-text-p01-01'));
    expect(chip, findsOneWidget);
    expect(find.text('서둘러!'), findsOneWidget);
    // [0.1, 0.1, 0.2, 0.5] → 400x600에서 (40, 60) ~ (200, 120)
    final r = t.getRect(find.byKey(const Key('mt-bubble-1-p01-01')));
    expect(r, const Rect.fromLTRB(40, 60, 200, 120));
    await t.tap(chip);
    await t.pump();
    expect(find.text('Hurry!'), findsOneWidget);
    await t.longPress(find.text('Hurry!'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('mt-bubble-popup')), findsOneWidget);
    expect(find.text('서둘러!'), findsWidgets);
  });

  testWidgets('좁은 상자는 아이콘 칩으로 폴백 → 탭하면 원문 · 번역 팝업', (t) async {
    final s = await session(t);
    await pump(t, s);
    final fb = find.byKey(const Key('mt-bubble-fallback-p01-03'));
    expect(fb, findsOneWidget);
    expect(find.text('아주 좁은 말풍선의 긴 대사'), findsNothing);
    await t.tap(fb);
    await t.pumpAndSettle();
    expect(find.text('아주 좁은 말풍선의 긴 대사'), findsOneWidget);
    expect(find.text('tiny text here'), findsOneWidget);
  });

  testWidgets('좌표 없는 줄 · 좌표 없는 쪽은 하단 패널로 자동 폴백', (t) async {
    final s = await session(t);
    await pump(t, s, pages: const [
      VisiblePage(0),
      VisiblePage(1)
    ], slots: [
      const PageSlot(0, Rect.fromLTWH(0, 0, 200, 600),
          alignment: Alignment.centerRight, imageSize: img),
      const PageSlot(1, Rect.fromLTWH(200, 0, 200, 600),
          alignment: Alignment.centerLeft, imageSize: img),
    ]);
    expect(find.byKey(const Key('mt-bubble-layer')), findsOneWidget);
    expect(find.byKey(const Key('mt-overlay-phone')), findsOneWidget);
    expect(find.text('좌표 없는 줄'), findsOneWidget); // 1쪽의 좌표 없는 줄
    expect(find.text('패널로 보여요'), findsOneWidget); // 2쪽 전체
    expect(find.text('서둘러!'), findsOneWidget); // 칩으로만 (패널에 중복 없음)
  });

  testWidgets('그림 크기를 모르거나 패널 모드면 패널만', (t) async {
    final s = await session(t);
    await pump(t, s, slots: [PageSlot(0, Offset.zero & viewport)]);
    expect(find.byKey(const Key('mt-bubble-layer')), findsNothing);
    expect(find.text('서둘러!'), findsOneWidget);

    await t.runAsync(() =>
        settings.update((x) => x.overlayMode = TranslationOverlayMode.panel));
    await pump(t, s);
    expect(find.byKey(const Key('mt-bubble-layer')), findsNothing);
    expect(find.byKey(const Key('mt-overlay-phone')), findsOneWidget);
  });

  testWidgets('컷 번호 배지: 상자마다 번호, 패널에도 같은 번호', (t) async {
    final s = await session(t);
    await t.runAsync(() =>
        settings.update((x) => x.overlayMode = TranslationOverlayMode.badges));
    await pump(t, s);
    for (final n in [1, 2, 3]) {
      expect(find.byKey(Key('mt-badge-1-$n')), findsOneWidget);
      expect(find.byKey(Key('mt-panel-num-1-$n')), findsOneWidget);
    }
    expect(find.byKey(const Key('mt-badge-1-4')), findsNothing); // 좌표 없는 줄
    await t.tap(find.byKey(const Key('mt-badge-1-2')));
    await t.pumpAndSettle();
    expect(find.text('2번'), findsOneWidget);
  });

  testWidgets('핀치 줌 · 팬 행렬을 따라가고, 쪽을 넘기는 중엔 숨겨요', (t) async {
    final s = await session(t);
    final m = Matrix4.identity()
      ..translateByDouble(-40, -60, 0, 1)
      ..scaleByDouble(2, 2, 1, 1);
    await pump(t, s, transform: m);
    final r = t.getRect(find.byKey(const Key('mt-bubble-1-p01-01')));
    // (40,60)-(200,120) × 2 - (40,60) → (40,60)-(360,180)
    expect(r, const Rect.fromLTRB(40, 60, 360, 180));
    await pump(t, s, stable: false);
    expect(find.byKey(const Key('mt-bubble-layer')), findsNothing);
  });

  testWidgets('2쪽 펼침 오른쪽 면: 칩이 오른쪽 절반 안에', (t) async {
    final s = await session(t);
    final slots = slotsFor(
            viewport: const Size(800, 600),
            spread: [0, 1],
            rtl: true,
            isSpreadMode: true)
        .map((e) => e.withImageSize(img))
        .toList();
    // 오→왼: 앞 쪽(0)이 오른쪽
    expect(slots.firstWhere((e) => e.index == 0).slot.left, 400);
    await pump(t, s, slots: slots, size: const Size(800, 600));
    final r = t.getRect(find.byKey(const Key('mt-bubble-1-p01-01')));
    expect(r.left, greaterThanOrEqualTo(400));
    expect(r.right, lessThanOrEqualTo(800));
  });
}
