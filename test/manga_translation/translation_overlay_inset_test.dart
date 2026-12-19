import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/assist/viewer_sheet.dart';
import 'package:toonhub/features/manga_translation/manga_translation.dart';

import 'fakes.dart';

/// 번역 오버레이도 24 + 아래쪽 바(하단 컨트롤 바 · 작은 쪽 표시) + 시스템 하단 영역을 비켜요 (v1.22: 시트와 같은 24)
void main() {
  late Directory tmp;
  late FakeSource src;
  final settings = TranslationSettings.instance;
  const ref = ChapterRef('다크 개더링', 84);

  Map<String, dynamic> longChapter() {
    final c = sampleChapter(pages: 2);
    (c['pages'] as List).first['lines'] = [
      for (var i = 1; i <= 40; i++)
        {'id': 'p01-$i', 'src': 's$i', 'ko': '긴 대사 $i', 'note': ''}
    ];
    return c;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings.debugReset();
    tmp = Directory.systemTemp.createTempSync('mt_ov_inset');
    src = FakeSource()
      ..putJson(ref.outPath, longChapter(), DateTime.utc(2026, 12, 19));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<TranslationSession> session(WidgetTester t) async {
    final s = TranslationSession(
      ref: ref,
      cacheRoot: () async => p.join(tmp.path, 'cache'),
      source: () => src,
    );
    await t.runAsync(s.start);
    addTearDown(s.dispose);
    return s;
  }

  Future<void> pumpOverlay(WidgetTester t, Size size, double nav,
      {required SheetBottomBar bar,
      double top = 0,
      List<VisiblePage> pages = const [VisiblePage(1)]}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.view.viewPadding = FakeViewPadding(bottom: nav);
    t.view.padding = FakeViewPadding(bottom: nav);
    addTearDown(t.view.reset);
    final s = await session(t);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(children: [
          Positioned.fill(
            child: TranslationOverlay(
                session: s, pages: pages, bottomBar: bar, topInset: top),
          ),
        ]),
      ),
    ));
    await t.pump();
  }

  Rect panel(WidgetTester t, String key) => t.getRect(find.byKey(Key(key)));

  test('남은 높이 가드: 비율 한도와 남은 높이 중 작은 쪽, 0 아래로는 안 내려감', () {
    expect(
        overlayMaxHeight(
            available: 915, topInset: 0, bottomInset: 182, factor: 0.35),
        closeTo(320.25, 0.01));
    expect(
        overlayMaxHeight(
            available: 250, topInset: 0, bottomInset: 182, factor: 0.35),
        60); // 250 - 8 - (24 + 110 + 48)
    expect(
        overlayMaxHeight(
            available: 120, topInset: 80, bottomInset: 182, factor: 0.35),
        0);
  });

  for (final (name, bar, want) in [
    (
      '하단 바 표시',
      const SheetBottomBar(height: 110, visible: true),
      24 + 110 + 48
    ),
    (
      '메뉴 숨김(작은 쪽 표시)',
      const SheetBottomBar(height: 30, visible: true),
      24 + 30 + 48
    ),
    ('바 없음', SheetBottomBar.none, 24 + 48),
  ]) {
    testWidgets('폰 $name: 패널 아래 = 화면 아래 - (24 + 바 + 시스템 영역) = ${want.toInt()}',
        (t) async {
      await pumpOverlay(t, const Size(412, 915), 48, bar: bar);
      expect(panel(t, 'mt-overlay-phone').bottom, closeTo(915.0 - want, 0.01));
    });
  }

  testWidgets('태블릿(스크린샷 크기 766×766): 하단 바 위에 떠요', (t) async {
    await pumpOverlay(t, const Size(766, 766), 24,
        bar: const SheetBottomBar(height: 110, visible: true));
    final r = panel(t, 'mt-overlay-tablet');
    expect(r.bottom, closeTo(766.0 - (24 + 110 + 24), 0.01));
    expect(r.height, lessThanOrEqualTo(766 * 0.3 + 0.01));
  });

  testWidgets('넓은 화면: 오른쪽 패널이 앱 바 아래부터 하단 바 위까지', (t) async {
    await pumpOverlay(t, const Size(1200, 800), 24,
        top: 80, bar: const SheetBottomBar(height: 110, visible: true));
    final r = panel(t, 'mt-overlay-wide');
    expect(r.bottom, closeTo(800.0 - (24 + 110 + 24), 0.01));
    expect(r.top, greaterThanOrEqualTo(80 + 8 - 0.01));
    expect(r.width, 360);
  });

  for (final (name, size) in [
    ('세로 폰', const Size(412, 700)),
    ('가로 폰 · 낮은 화면', const Size(700, 360)),
    ('아주 낮은 화면', const Size(500, 250)),
  ]) {
    testWidgets('$name: 긴 대사는 패널 안에서 스크롤, 마지막 줄이 바 위에 보여요', (t) async {
      await pumpOverlay(t, size, 48,
          bar: const SheetBottomBar(height: 110, visible: true),
          pages: const [VisiblePage(0)]); // 1쪽: 대사 40줄
      expect(t.takeException(), isNull);
      final key = translationLayoutFor(size.width) == TranslationLayout.phone
          ? 'mt-overlay-phone'
          : 'mt-overlay-tablet';
      final r = panel(t, key);
      final barTop = size.height - 110 - 48;
      expect(r.bottom, lessThanOrEqualTo(barTop - 24 + 0.01));
      expect(r.top, greaterThanOrEqualTo(-0.01));
      final last = find.text('긴 대사 40');
      await t.scrollUntilVisible(last, 60,
          scrollable: find.descendant(
              of: find.byKey(const Key('mt-overlay-list')),
              matching: find.byType(Scrollable)));
      await t.pump();
      final lr = t.getRect(last);
      expect(lr.bottom, lessThanOrEqualTo(barTop));
      expect(lr.top, greaterThanOrEqualTo(r.top - 0.01));
    });
  }
}
