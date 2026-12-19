import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/assist/viewer_sheet.dart';
import 'package:toonhub/features/manga_translation/manga_translation.dart';

import 'fakes.dart';

/// 만화 번역 시트도 보기 설정 시트와 같은 아래 여백 · 높이 규칙 (v1.21.2)
void main() {
  late Directory tmp;
  late FakeSource src;
  final settings = TranslationSettings.instance;
  const ref = ChapterRef('다크 개더링', 84);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings.debugReset();
    tmp = Directory.systemTemp.createTempSync('mt_inset');
    // 확정본은 1~2쪽뿐 → 32 · 33쪽은 실시간 번역 버튼과 이유 줄이 보여요
    src = FakeSource()
      ..putJson(
          ref.outPath, sampleChapter(pages: 2), DateTime.utc(2026, 12, 19));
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

  void setScreen(WidgetTester t, Size size, double navBar) {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.view.viewPadding = FakeViewPadding(bottom: navBar);
    t.view.padding = FakeViewPadding(bottom: navBar);
    addTearDown(t.view.reset);
  }

  Future<void> open(WidgetTester t, TranslationSession s,
      {SheetBottomBar? bar}) async {
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => bar == null
                  ? showTranslationBottomSheet(ctx,
                      session: s,
                      pages: const [VisiblePage(31), VisiblePage(32)],
                      loadImage: (_) async => Uint8List.fromList([1]))
                  : showTranslationBottomSheet(ctx,
                      session: s,
                      pages: const [VisiblePage(31), VisiblePage(32)],
                      loadImage: (_) async => Uint8List.fromList([1]),
                      bottomBar: bar),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('열기'));
    await t.pumpAndSettle();
  }

  double listBottom(WidgetTester t) =>
      (t.widget<ListView>(find.byKey(const Key('mt-sheet'))).padding
              as EdgeInsets)
          .bottom;

  testWidgets('하단 바 표시: 24 + 바 높이 + viewPadding.bottom', (t) async {
    setScreen(t, const Size(412, 915), 48);
    await open(t, await session(t),
        bar: const SheetBottomBar(height: 110, visible: true));
    expect(listBottom(t), 24 + 110 + 48);
  });

  testWidgets('하단 바 숨김: 24 + viewPadding.bottom (빈 공간 없음)', (t) async {
    setScreen(t, const Size(412, 915), 48);
    await open(t, await session(t),
        bar: const SheetBottomBar(height: 110, visible: false));
    expect(listBottom(t), 24 + 48);
  });

  testWidgets('바 정보 없이 열면 시스템 영역만', (t) async {
    setScreen(t, const Size(412, 915), 30);
    await open(t, await session(t));
    expect(listBottom(t), 24 + 30);
  });

  for (final (name, size) in [
    ('가로 폰', const Size(915, 412)),
    ('접힌 폴더블', const Size(360, 560)),
    ('태블릿', const Size(1280, 800)),
  ]) {
    testWidgets('$name: 높이 85% 안에서 스크롤해 마지막 줄 "번역 엔진: …"까지 보여요', (t) async {
      setScreen(t, size, 48);
      final s = await session(t);
      await t.runAsync(() => settings.update((x) => x.onDemand = true));
      await open(t, s, bar: const SheetBottomBar(height: 110, visible: true));
      expect(t.takeException(), isNull); // 넘침 없음
      // 시트는 화면 높이의 85%를 넘지 않아요
      expect(t.getSize(find.byKey(const Key('mt-sheet'))).height,
          lessThanOrEqualTo(size.height * viewerSheetMaxHeightFactor));
      final last = find.byKey(const Key('mt-ondemand-reason-32'));
      await t.scrollUntilVisible(last, 120,
          scrollable: find.descendant(
              of: find.byKey(const Key('mt-sheet')),
              matching: find.byType(Scrollable)));
      await t.pumpAndSettle();
      expect(find.textContaining('번역 엔진이 준비되지 않았어요'), findsWidgets);
      final rect = t.getRect(last);
      expect(rect.bottom, lessThanOrEqualTo(size.height - 48)); // 시스템 영역 위
      expect(rect.top, greaterThanOrEqualTo(0));
    });
  }

  test('공용 규칙: 보기 설정 시트와 같은 계산', () {
    expect(viewerSheetBaseBottom, 24);
    expect(viewerSheetMaxHeightFactor, 0.85);
    expect(
        sheetBottomInset(
            viewPaddingBottom: 48,
            bottomBarHeight: 110,
            bottomBarVisible: true),
        158);
  });
}
