import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/novel/novel_book.dart';
import 'package:toonhub/novel/novel_reader_screen.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/novel/paginate.dart';
import 'package:toonhub/reader/reader_settings.dart';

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

  /// 화면에 그려진 소설 글자 중 가장 아래 줄의 바닥 (전역 좌표)
  double lowestText(WidgetTester t) {
    var max = 0.0;
    for (final e in find.byType(RichText).evaluate()) {
      final box = e.renderObject as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) continue;
      final r = box.localToGlobal(Offset.zero) & box.size;
      final txt = (e.widget as RichText).text.toPlainText();
      if (!txt.contains('문단')) continue; // 본문만
      if (r.left < 0 || r.left >= t.view.physicalSize.width) continue; // 옆 쪽 제외
      if (r.bottom > max) max = r.bottom;
    }
    return max;
  }

  Future<NovelReaderScreenState> open(WidgetTester t, Size size,
      {double top = 24,
      double bottom = 48,
      double left = 0,
      double right = 0}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    final pad =
        FakeViewPadding(top: top, bottom: bottom, left: left, right: right);
    t.view.padding = pad;
    t.view.viewPadding = pad;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: NovelReaderScreen(
            book: NovelBook(path: '/t/fit-${n++}.txt', title: 'fit', chapters: [
      NovelChapter('1화', [
        for (var i = 0; i < 120; i++)
          '$i번째 문단. 주인공은 천천히 길을 걸으며 오래된 기억을 떠올렸다. '
              '${i.isEven ? '바람이 불었고 하늘은 맑았다. 멀리서 종소리가 들렸다.' : '짧은 줄.'}'
      ])
    ]))));
    await t.pump();
    await t.pump();
    return t.state(find.byType(NovelReaderScreen));
  }

  for (final (name, size, two) in [
    ('태블릿 가로 2단 펼침', const Size(1280, 800), true),
    ('태블릿 세로 한 쪽', const Size(800, 1280), false),
    ('폰 세로 한 쪽', const Size(390, 844), false),
  ]) {
    for (final (fs, lh) in [(18.0, 1.7), (24.0, 2.0), (15.0, 1.3)]) {
      testWidgets('$name · 글자 $fs · 줄 간격 $lh: 마지막 줄이 안 잘림', (t) async {
        ns.update((s) => s
          ..flow = NovelFlow.paged
          ..pagesPerTurn = two ? 2 : 1
          ..fontSize = fs
          ..lineHeight = lh);
        final st = await open(t, size);
        expect(st.spread, two);
        final safeBottom = size.height - 48; // 내비게이션 바 위
        for (var i = 0; i < 6; i++) {
          final low = lowestText(t);
          expect(low, lessThanOrEqualTo(safeBottom),
              reason: '쪽 ${st.page}: 글자 바닥 $low > 보이는 끝 $safeBottom');
          st.next();
          await t.pumpAndSettle();
        }
      });
    }
  }

  double numberTop(WidgetTester t) =>
      t.getTopLeft(find.byKey(const Key('novel-page-number'))).dy;

  Future<void> checkPages(
      WidgetTester t, NovelReaderScreenState st, double safeBottom,
      {int pages = 5}) async {
    for (var i = 0; i < pages; i++) {
      final low = lowestText(t);
      expect(low, lessThanOrEqualTo(safeBottom),
          reason: '쪽 ${st.page}: 글자 바닥 $low > 보이는 끝 $safeBottom');
      expect(low, lessThanOrEqualTo(numberTop(t)),
          reason: '쪽 ${st.page}: 글이 쪽 번호와 겹침');
      st.next();
      await t.pumpAndSettle();
    }
  }

  testWidgets('화면 회전 · 글자 크기 · 위아래 여백을 바꿔도 다시 맞춰 안 잘림', (t) async {
    ns.update((s) => s
      ..flow = NovelFlow.paged
      ..pagesPerTurn = 2);
    final st = await open(t, const Size(1280, 800));
    await checkPages(t, st, 800 - 48, pages: 2);
    // 세로로 돌림
    t.view.physicalSize = const Size(800, 1280);
    await t.pumpAndSettle();
    expect(st.spread, isFalse);
    await checkPages(t, st, 1280 - 48, pages: 2);
    // 글자 · 여백 바꾸기
    ns.update((s) => s
      ..fontSize = 26
      ..lineHeight = 2.2
      ..verticalPadding = 48);
    await t.pumpAndSettle();
    await checkPages(t, st, 1280 - 48, pages: 2);
    // 다시 가로
    t.view.physicalSize = const Size(1280, 800);
    await t.pumpAndSettle();
    expect(st.spread, isTrue);
    await checkPages(t, st, 800 - 48, pages: 2);
  });

  testWidgets('메뉴를 띄워도 쪽 나눔이 그대로 (쪽 수 · 위치 유지)', (t) async {
    ns.update((s) => s
      ..flow = NovelFlow.paged
      ..pagesPerTurn = 2);
    final st = await open(t, const Size(1280, 800));
    st.next();
    await t.pumpAndSettle();
    final label =
        t.widget<Text>(find.byKey(const Key('novel-page-number'))).data;
    await t.tapAt(const Offset(640, 400)); // 가운데 = 메뉴
    await t.pumpAndSettle();
    expect(find.byKey(const Key('novel-chapter-position')), findsOneWidget);
    expect(
        t.widget<Text>(find.byKey(const Key('novel-page-number'))).data, label);
    expect(st.page, 2);
  });

  testWidgets('가로 폰의 노치(왼쪽 가장자리)도 비켜서 글이 가려지지 않음', (t) async {
    ns.update((s) => s
      ..flow = NovelFlow.paged
      ..pagesPerTurn = 2);
    final st =
        await open(t, const Size(900, 420), top: 0, bottom: 21, left: 44);
    expect(st.spread, isTrue);
    for (final e in find.byType(RichText).evaluate()) {
      final box = e.renderObject as RenderBox;
      final txt = (e.widget as RichText).text.toPlainText();
      if (!txt.contains('문단')) continue;
      final x = box.localToGlobal(Offset.zero).dx;
      if (x < 0 || x > 900) continue;
      expect(x, greaterThanOrEqualTo(44), reason: '노치 밑 글자');
    }
    await checkPages(t, st, 420 - 21, pages: 3);
  });

  testWidgets('자동 맞춤을 끄면 화면 끝까지 채우되 화면 밖으로는 안 나감', (t) async {
    ns.update((s) => s
      ..flow = NovelFlow.paged
      ..pagesPerTurn = 1
      ..fitToScreen = false);
    final st = await open(t, const Size(800, 1280));
    for (var i = 0; i < 3; i++) {
      expect(lowestText(t), lessThanOrEqualTo(1280));
      st.next();
      await t.pumpAndSettle();
    }
  });

  testWidgets('설정: 자동 맞춤 스위치 · 위아래 여백 저장 (기본은 켬)', (t) async {
    expect(ns.fitToScreen, isTrue);
    ns.update((s) => s.flow = NovelFlow.paged);
    final st = await open(t, const Size(800, 1280));
    st.showSettings();
    await t.pumpAndSettle();
    final sw = find.byKey(const Key('novel-fit-to-screen'));
    await t.ensureVisible(sw);
    await t.tap(sw);
    await t.pump();
    expect(ns.fitToScreen, isFalse);
    ns.update((s) => s.verticalPadding = 40);
    await ns.load();
    expect(ns.fitToScreen, isFalse);
    expect(ns.verticalPadding, 40);
  });

  test('여백 계산: 시스템 바 · 노치를 더하고, 자동 맞춤을 끄면 빼지 않음', () {
    const safe = EdgeInsets.fromLTRB(30, 24, 10, 48);
    final on = novelPageInsets(safe: safe, fit: true, vertical: 20, side: 16);
    expect(on.top, 44);
    expect(on.bottom, 48 + 20 + 22);
    expect(on.left, 46);
    expect(on.right, 26);
    expect(on.numberBottom, 56);
    final off = novelPageInsets(safe: safe, fit: false, vertical: 20, side: 16);
    expect(off.top, 20);
    expect(off.left, 16);
    expect(novelFitReserve(fit: true, lineHeightPx: 30), 7.5);
    expect(novelFitReserve(fit: true, lineHeightPx: 8), 4);
    expect(novelFitReserve(fit: false, lineHeightPx: 30), 2);
  });

  testWidgets('쪽 나누기: 어떤 쪽도 정해진 높이를 넘지 않고, 글이 빠지지 않음', (t) async {
    for (final (w, h, fs, lh) in [
      (300.0, 400.0, 16.0, 1.6),
      (520.0, 610.0, 18.0, 1.7),
      (260.0, 333.0, 22.0, 2.1),
      (610.0, 700.0, 15.0, 1.25),
    ]) {
      final style = TextStyle(inherit: false, fontSize: fs, height: lh);
      final paras = [
        for (var i = 0; i < 40; i++)
          List.filled(1 + (i * 7) % 23, '문장$i 하나 둘 셋 넷.').join(' ')
      ];
      final pages = paginate(paras,
          style: style,
          width: w,
          height: h,
          paragraphGap: 0.6,
          title: '제목',
          titleStyle: style.copyWith(fontSize: fs * 1.3),
          titleGap: fs * 1.2);
      for (final (pi, pg) in pages.indexed) {
        var used = 0.0;
        for (final (k, seg) in pg.indexed) {
          final tp = TextPainter(
              text: TextSpan(
                  text: seg.text,
                  style:
                      seg.isTitle ? style.copyWith(fontSize: fs * 1.3) : style),
              textDirection: TextDirection.ltr)
            ..layout(maxWidth: w);
          used += tp.height +
              (seg.isTitle
                  ? fs * 1.2
                  : (k == 0 || seg.continued ? 0 : fs * 0.6));
          tp.dispose();
        }
        expect(used, lessThanOrEqualTo(h + 0.01),
            reason: '$w×$h 글자 $fs 쪽 $pi: $used');
      }
      // 글이 빠지지 않음
      final rebuilt = <String>[];
      for (final seg in pages.expand((p) => p).where((s) => !s.isTitle)) {
        if (seg.continued) {
          rebuilt[rebuilt.length - 1] = '${rebuilt.last} ${seg.text}';
        } else {
          rebuilt.add(seg.text);
        }
      }
      expect(rebuilt.map((s) => s.replaceAll(' ', '')).toList(),
          paras.map((s) => s.replaceAll(' ', '')).toList());
    }
  });
}
