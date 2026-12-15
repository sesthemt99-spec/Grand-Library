import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/novel/novel_book.dart';
import 'package:toonhub/novel/novel_reader_screen.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/novel/paginate.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/screen_profile.dart';

/// (이름, 물리 크기, dpr, 위 인셋, 아래 인셋)
const screens = [
  ('폰', Size(1080, 2400), 2.75, 110.0, 130.0),
  ('폴드 전면', Size(1080, 2520), 2.625, 110.0, 126.0),
  ('폴드 펼침', Size(2184, 1968), 2.625, 100.0, 120.0),
  ('태블릿 가로', Size(2560, 1600), 2.0, 48.0, 96.0),
  ('태블릿 세로', Size(1600, 2560), 2.0, 48.0, 96.0),
];

const fold = DisplayFeature(
    bounds: Rect.fromLTWH(1092, 0, 0, 1968),
    type: DisplayFeatureType.fold,
    state: DisplayFeatureState.postureFlat);

void main() {
  final ns = NovelSettings.instance;
  var n = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    await ns.load();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
  });

  void setScreen(
      WidgetTester t, Size size, double dpr, double top, double bottom,
      {bool unfolded = false}) {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = dpr;
    t.view.padding = FakeViewPadding(top: top, bottom: bottom);
    t.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
    t.view.displayFeatures = unfolded ? const [fold] : const [];
  }

  Future<NovelReaderScreenState> open(WidgetTester t) async {
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: NovelReaderScreen(
            book:
                NovelBook(path: '/t/clip-${n++}.txt', title: 'clip', chapters: [
      NovelChapter('1화', [
        for (var i = 0; i < 160; i++)
          '$i번째 문단. ${'주인공은 천천히 길을 걸으며 오래된 기억을 떠올렸다. 😀 바람이 불었다. ' * (1 + i % 3)}'
      ]),
    ]))));
    await t.pump();
    await t.pump();
    await t.pumpAndSettle();
    return t.state(find.byType(NovelReaderScreen));
  }

  /// 좌우 페이지: 보이는 쪽의 모든 글 덩어리가 그 쪽 글 상자(ClipRect) 안에 온전히 있고,
  /// 높이가 줄 높이의 정수배(줄이 반쯤 걸리지 않음)인지
  void checkPagedLines(WidgetTester t, String why) {
    final w = t.view.physicalSize.width / t.view.devicePixelRatio;
    var checked = 0;
    for (final e in find.byType(RichText).evaluate()) {
      final txt = (e.widget as RichText).text.toPlainText();
      if (!txt.contains('문단') && !txt.contains('주인공')) continue;
      final p = e.renderObject as RenderParagraph;
      final r = p.localToGlobal(Offset.zero) & p.size;
      if (r.left < -1 || r.left > w) continue; // 옆 쪽(화면 밖)
      // 이 글이 들어 있는 글 상자 (가장 가까운 ClipRect)
      RenderObject? o = p.parent;
      while (o != null && o is! RenderClipRect) {
        o = o.parent;
      }
      final box = (o! as RenderBox);
      final b = box.localToGlobal(Offset.zero) & box.size;
      expect(r.top, greaterThanOrEqualTo(b.top - 0.01),
          reason: '$why 위: $r / $b');
      expect(r.bottom, lessThanOrEqualTo(b.bottom + 0.01),
          reason: '$why 아래 잘림: $r / $b');
      final style = (p.text as TextSpan).style!;
      // 한 줄 높이 (같은 고정 줄 높이로 한 줄만 그려 보기)
      final one = TextPainter(
          text: TextSpan(text: '가', style: style),
          textDirection: TextDirection.ltr,
          textScaler: p.textScaler,
          strutStyle: (e.widget as RichText).strutStyle)
        ..layout();
      final lh = one.height;
      one.dispose();
      final lines = p.size.height / lh;
      expect((lines - lines.round()).abs(), lessThan(0.01),
          reason: '$why 줄 높이가 고정되지 않음: ${p.size.height} / $lh');
      checked++;
    }
    expect(checked, greaterThan(0), reason: why);
  }

  for (final (name, size, dpr, top, bottom) in screens) {
    for (final two in [false, true]) {
      testWidgets('좌우 페이지 · $name · ${two ? 2 : 1}장: 위아래 줄이 온전히', (t) async {
        ns.update((s) => s
          ..flow = NovelFlow.paged
          ..pagesPerTurn = two ? 2 : 1
          ..fontSize = 19
          ..lineHeight = 1.8
          ..verticalPadding = 20);
        setScreen(t, size, dpr, top, bottom);
        final st = await open(t);
        for (var k = 0; k < 4; k++) {
          checkPagedLines(t, '$name 쪽 ${st.page}');
          // 글 상자는 상태바 아래 · 내비게이션 바 위
          final h = size.height / dpr;
          for (final e in find.byType(RichText).evaluate()) {
            final txt = (e.widget as RichText).text.toPlainText();
            if (!txt.contains('문단')) continue;
            final r = t.getRect(find.byWidget(e.widget));
            if (r.left < -1 || r.left > size.width / dpr) continue;
            expect(r.top, greaterThanOrEqualTo(top / dpr));
            expect(r.bottom, lessThanOrEqualTo(h - bottom / dpr));
          }
          st.next();
          await t.pumpAndSettle();
        }
        expect(t.takeException(), isNull); // 넘침(RenderFlex overflow) 없음
      });
    }
  }

  /// 스크롤: 보기 영역이 시스템 바 사이이고, 멈춘 상태에서 위 · 아래 경계에 걸친 줄이 없음
  void checkScroll(WidgetTester t, NovelReaderScreenState st, double top,
      double bottomInset, String why) {
    final dpr = t.view.devicePixelRatio;
    final h = t.view.physicalSize.height / dpr;
    final vp = t.getRect(find.byKey(const Key('novel-scroll-viewport')));
    expect(vp.top, closeTo(top / dpr, 0.01), reason: '$why 상태바 아래에서 시작');
    expect(vp.bottom, closeTo(h - bottomInset / dpr, 0.01),
        reason: '$why 내비게이션 바 위에서 끝');
    final ctl = t.widget<ListView>(find.byType(ListView)).controller!;
    final off = ctl.offset;
    final clipper = t
        .widget<ClipRect>(find.byKey(const Key('novel-scroll-viewport')))
        .clipper as dynamic;
    final visible = clipper == null
        ? ctl.position.viewportDimension
        : clipper.height as double;
    final lines = st.scrollLines();
    expect(lines, isNotEmpty);
    for (final (a, b) in lines) {
      expect(a < off - 0.5 && b > off + 0.5, isFalse,
          reason: '$why 위쪽 반쪽 줄 $a~$b (off $off)');
      expect(a < off + visible - 0.5 && b > off + visible + 0.5, isFalse,
          reason: '$why 아래쪽 반쪽 줄 $a~$b (보이는 끝 ${off + visible})');
    }
  }

  for (final (name, size, dpr, top, bottom) in screens) {
    testWidgets('세로 스크롤 · $name: 바 밑으로 안 비치고, 한 화면씩 넘겨도 반쪽 줄 없음', (t) async {
      ns.update((s) => s
        ..flow = NovelFlow.scroll
        ..fontSize = 19
        ..lineHeight = 1.8);
      setScreen(t, size, dpr, top, bottom);
      final st = await open(t);
      checkScroll(t, st, top, bottom, '$name 처음');
      double? prevVisibleEnd;
      for (var k = 0; k < 4; k++) {
        await t.sendKeyEvent(LogicalKeyboardKey.space);
        await t.pumpAndSettle();
        checkScroll(t, st, top, bottom, '$name ${k + 1}번째 넘김');
        final ctl = t.widget<ListView>(find.byType(ListView)).controller!;
        // 줄을 건너뛰지 않음: 새 화면 첫 줄은 앞 화면의 마지막 온전한 줄 뒤(또는 같은 곳)
        if (prevVisibleEnd != null) {
          final skipped = st.scrollLines().where(
              (l) => l.$1 > prevVisibleEnd! - 0.5 && l.$1 < ctl.offset - 0.5);
          expect(skipped, isEmpty, reason: '$name 건너뛴 줄');
        }
        final clipper = t
            .widget<ClipRect>(find.byKey(const Key('novel-scroll-viewport')))
            .clipper as dynamic;
        prevVisibleEnd = ctl.offset +
            (clipper == null
                ? ctl.position.viewportDimension
                : clipper.height as double);
      }
      // 손가락으로 아무 데나 밀어 놓아도 멈추면 줄 경계로
      await t.drag(find.byType(ListView), const Offset(0, -137));
      await t.pumpAndSettle();
      checkScroll(t, st, top, bottom, '$name 끌기 후');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp); // 조금(60px) 올리기
      await t.pumpAndSettle();
      checkScroll(t, st, top, bottom, '$name ↑ 후');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('폴더블 접고 펴기 · 1장/2장 전환에도 위아래 잘림 없음', (t) async {
    ns.update((s) => s
      ..flow = NovelFlow.paged
      ..fontSize = 20
      ..lineHeight = 1.9);
    setScreen(t, const Size(1080, 2520), 2.625, 110, 126);
    final st = await open(t);
    for (final (size, unfolded, top, bottom) in [
      (const Size(2184, 1968), true, 100.0, 120.0),
      (const Size(1080, 2520), false, 110.0, 126.0),
      (const Size(2184, 1968), true, 100.0, 120.0),
    ]) {
      setScreen(t, size, 2.625, top, bottom, unfolded: unfolded);
      await t.pumpAndSettle();
      checkPagedLines(
          t, '${ScreenProfiles.instance.active.label} 쪽 ${st.page}');
      ns.update((s) => s.pagesPerTurn = s.pagesPerTurn == 2 ? 1 : 2);
      await t.pumpAndSettle();
      checkPagedLines(t, '1장/2장 바꾼 뒤 쪽 ${st.page}');
      st.next();
      await t.pumpAndSettle();
      checkPagedLines(t, '넘긴 뒤 쪽 ${st.page}');
    }
    expect(t.takeException(), isNull);
  });

  test('쪽 나누기: 고정 줄 높이(strut)면 줄 수 × 줄 높이로 정확히', () {
    const style = TextStyle(inherit: false, fontSize: 19, height: 1.8);
    final strut = NovelSettings.strutFor(style);
    final pages = paginate(
        [for (var i = 0; i < 30; i++) '문장 $i 😀 ${'가나다라마바사 ' * (i % 7 + 1)}'],
        style: style,
        width: 300,
        height: 12 * 34.2, // 12줄 남짓
        strutStyle: strut);
    final one = TextPainter(
        text: const TextSpan(text: '가', style: style),
        textDirection: TextDirection.ltr,
        strutStyle: strut)
      ..layout();
    final lh = one.height;
    one.dispose();
    for (final pg in pages) {
      var lines = 0.0;
      for (final seg in pg) {
        final tp = TextPainter(
            text: TextSpan(text: seg.text, style: style),
            textDirection: TextDirection.ltr,
            strutStyle: strut)
          ..layout(maxWidth: 300);
        final k = tp.height / lh;
        lines += k;
        expect((k - k.round()).abs(), lessThan(1e-6));
        tp.dispose();
      }
      expect(lines * lh, lessThanOrEqualTo(12 * 34.2 + 1e-6));
    }
  });

  testWidgets('세로 스크롤 · 접고 펴도 위아래 반쪽 줄 없음', (t) async {
    // 화면별 보기를 끄면 펼친 화면도 같은 세로 스크롤로 (켜져 있으면 펼침은 책장 보기)
    ScreenProfiles.instance.setPerScreen(false);
    addTearDown(() => ScreenProfiles.instance.setPerScreen(null));
    ns.update((s) => s
      ..flow = NovelFlow.scroll
      ..fontSize = 20
      ..lineHeight = 1.9);
    setScreen(t, const Size(1080, 2520), 2.625, 110, 126);
    final st = await open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    for (final (size, unfolded, top, bottom) in [
      (const Size(2184, 1968), true, 100.0, 120.0),
      (const Size(1080, 2520), false, 110.0, 126.0),
    ]) {
      setScreen(t, size, 2.625, top, bottom, unfolded: unfolded);
      t.binding.handleMetricsChanged();
      await t.pumpAndSettle();
      checkScroll(t, st, top, bottom, unfolded ? '펼침' : '접힘');
    }
    expect(t.takeException(), isNull);
  });
}
