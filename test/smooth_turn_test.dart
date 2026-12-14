import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/novel/novel_book.dart';
import 'package:toonhub/novel/novel_reader_screen.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/local_book.dart';
import 'package:toonhub/reader/page_turn.dart';
import 'package:toonhub/reader/reader_screen.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/spread.dart';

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

/// 한 프레임(16ms)씩 넘기며 PageView 위치를 모아요
Future<List<double>> sample(WidgetTester t, int frames) async {
  final out = <double>[];
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 16));
    out.add(t.widget<PageView>(find.byType(PageView)).controller!.page!);
  }
  return out;
}

List<double> deltas(List<double> xs) =>
    [for (var i = 1; i < xs.length; i++) xs[i] - xs[i - 1]];

void main() {
  final rs = ReaderSettings.instance;
  final ns = NovelSettings.instance;
  var n = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await rs.load();
    await ns.load();
    rs.update((s) => s.spreadMode = SpreadMode.off);
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
  });

  Future<void> openImages(WidgetTester t, int pages) async {
    t.view.physicalSize = const Size(1200, 1600); // 세로 태블릿
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: ReaderScreen(
            book: LocalBook('/t/smooth-${n++}.cbz', '부드럽게',
                [for (var i = 0; i < pages; i++) BookPage.memory(_png)]))));
    await t.pump();
  }

  double pos(WidgetTester t) =>
      t.widget<PageView>(find.byType(PageView)).controller!.page!;

  group('스프링', () {
    for (final e
        in PageTurnEffect.values.where((e) => e != PageTurnEffect.none)) {
      test('${e.label}: 처음엔 천천히 붙고, 넘치지 않고, 안착 시간에 거의 도착', () {
        final sim = ScrollSpringSimulation(e.spring, 0, 1000, 0);
        final settle = e.duration.inMicroseconds / 1e6;
        expect(sim.dx(0), 0); // 정지 상태에서 부드럽게 출발 (속도 0)
        var prevV = 0.0;
        var peaked = false;
        for (var i = 1; i <= 100; i++) {
          final tt = settle * i / 100;
          final x = sim.x(tt);
          expect(x, lessThanOrEqualTo(1000.0001)); // 튀어 넘지 않음
          final v = sim.dx(tt);
          if (v < prevV) peaked = true;
          if (peaked)
            expect(v, lessThanOrEqualTo(prevV + 1e-6)); // 한 번 꺾이면 계속 감속
          prevV = v;
        }
        expect(sim.x(settle), greaterThan(990)); // 안착 시간에 99% 넘게
        // 가장 빠른 순간은 앞쪽 1/3 안: 시작은 부드럽고 뒤는 길게 감속
        var maxV = 0.0, maxAt = 0.0;
        for (var i = 1; i <= 100; i++) {
          final v = sim.dx(settle * i / 100);
          if (v > maxV) {
            maxV = v;
            maxAt = i / 100;
          }
        }
        expect(maxAt, lessThan(0.34));
      });
    }

    test('손 뗀 뒤 스프링은 버튼 넘김보다 조금 빠르게 안착', () {
      for (final e in PageTurnEffect.values) {
        expect(
            e.dragSpring.stiffness, greaterThanOrEqualTo(e.spring.stiffness));
      }
    });

    test('손 뗀 순간 착지 쪽 예측 (PageView와 같은 규칙)', () {
      expect(predictLanding(1.3, 500), 2);
      expect(predictLanding(1.3, 0), 1);
      expect(predictLanding(1.7, 0), 2);
      expect(predictLanding(1.7, -500), 1);
    });
  });

  group('이미지 뷰어', () {
    for (final e in [
      PageTurnEffect.slide,
      PageTurnEffect.fade,
      PageTurnEffect.flip
    ]) {
      testWidgets('${e.label}: 한 번 넘김은 부드럽게 출발 → 길게 감속하며 안착', (t) async {
        rs.update((s) => s.pageEffect = e);
        await openImages(t, 10);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        final xs = await sample(t, 40);
        final d = deltas([0, ...xs]);
        expect(xs.last, closeTo(1, 0.002));
        // 뒤로 가는 프레임 없음
        expect(d.every((v) => v >= -1e-6), isTrue);
        // 첫 프레임은 가장 빠른 프레임보다 훨씬 작게 (덜컥 출발하지 않음)
        final maxD = d.reduce((a, b) => a > b ? a : b);
        expect(d.first, lessThan(maxD * 0.75));
        // 마지막 구간은 계속 줄어드는 걸음 (딱 끊기지 않고 안착, 0.25px 맞춤 정도만 허용)
        final peak = d.indexOf(maxD);
        for (var i = peak + 1; i < d.length; i++) {
          expect(d[i], lessThanOrEqualTo(d[i - 1] + 0.0003), reason: 'frame $i');
        }
      });
    }

    testWidgets('연타: 다시 눌러도 속도가 끊기거나 튀지 않고 목표까지 이어짐', (t) async {
      rs.update((s) => s.pageEffect = PageTurnEffect.slide);
      await openImages(t, 12);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      final a = await sample(t, 6);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      final b = await sample(t, 6);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      final c = await sample(t, 50);
      final xs = [...a, ...b, ...c];
      final d = deltas(xs);
      expect(xs.last, closeTo(3, 0.002));
      expect(d.every((v) => v >= -1e-6), isTrue); // 멈칫 뒤로 가지 않음
      // 다시 누른 바로 그 프레임: 직전 걸음과 비교해 갑자기 멈추거나(×0.5 미만) 튀지(×3 초과) 않음
      for (final i in [a.length - 1, a.length + b.length - 1]) {
        final before = d[i - 1], after = d[i];
        expect(after, greaterThan(before * 0.5), reason: 'frame $i');
        expect(after, lessThan(before * 3 + 0.02), reason: 'frame $i');
      }
    });

    testWidgets('반대로 연타: 방향이 바뀌어도 순간 이동 없이 꺾여 돌아옴', (t) async {
      rs.update((s) => s.pageEffect = PageTurnEffect.flip);
      await openImages(t, 10);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      final a = await sample(t, 8);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      final b = await sample(t, 60);
      final d = deltas([...a, ...b]);
      expect(b.last, closeTo(0, 0.002));
      // 한 프레임에 0.12쪽 넘게 확 움직이는 일 없음
      expect(d.every((v) => v.abs() < 0.12), isTrue);
    });

    testWidgets('휠 연속: 0.15초 간격 3번 → 중간에 멈추지 않고 3쪽까지 이어짐', (t) async {
      rs.update((s) => s.pageEffect = PageTurnEffect.slide);
      await openImages(t, 10);
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await t.sendEventToBinding(pointer.hover(const Offset(600, 800)));
      final xs = <double>[];
      for (var i = 0; i < 3; i++) {
        await t.sendEventToBinding(pointer.scroll(const Offset(0, 100),
            timeStamp: Duration(milliseconds: 1000 + 150 * i)));
        xs.addAll(await sample(t, 9)); // ≈ 0.15초
      }
      xs.addAll(await sample(t, 50));
      expect(xs.last, closeTo(3, 0.002));
      final d = deltas(xs);
      // 3쪽 가까이 가기 전까지는 매 프레임 앞으로 움직임 (멈칫 없음)
      for (var i = 0; i < d.length; i++) {
        if (xs[i] < 2.9) expect(d[i], greaterThan(0.0005), reason: 'frame $i');
      }
    });

    testWidgets('스와이프: 손 뗀 뒤 첫 걸음이 손가락 속도와 이어짐', (t) async {
      rs.update((s) => s.pageEffect = PageTurnEffect.slide);
      await openImages(t, 10);
      final g = await t.startGesture(const Offset(1000, 800));
      await g.moveBy(const Offset(-40, 0)); // 끌기 시작 (터치 여유 지나기)
      await t.pump(const Duration(milliseconds: 16));
      final xs = <double>[];
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(-30, 0),
            timeStamp: Duration(milliseconds: 16 * (i + 2)));
        await t.pump(const Duration(milliseconds: 16));
        xs.add(pos(t));
      }
      final fingerStep = xs.last - xs[xs.length - 2]; // 손가락 한 프레임 = 30px
      await g.up(timeStamp: const Duration(milliseconds: 16 * 12));
      final after = await sample(t, 60);
      expect(after.last, closeTo(1, 0.002));
      final firstStep = after.first - xs.last;
      expect(firstStep, greaterThan(fingerStep * 0.4));
      expect(firstStep, lessThan(fingerStep * 2.0));
      expect(deltas([xs.last, ...after]).every((v) => v >= -1e-6), isTrue);
    });
  });

  group('소설 리더', () {
    NovelBook book(String path) =>
        NovelBook(path: path, title: '부드럽게', chapters: [
          NovelChapter('1화', [
            for (var i = 0; i < 200; i++)
              '$i번째 문단. 주인공은 천천히 길을 걸으며 오래된 기억을 떠올렸다. 바람이 불었다.'
          ]),
        ]);

    Future<NovelReaderScreenState> open(WidgetTester t, Size size) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          home: NovelReaderScreen(book: book('/t/smooth-${n++}.txt'))));
      await t.pump();
      await t.pump();
      return t.state(find.byType(NovelReaderScreen));
    }

    testWidgets('2장씩 · 스와이프: 멈췄다 다시 가지 않고 한 번에 두 쪽', (t) async {
      ns.update((s) => s
        ..flow = NovelFlow.paged
        ..pagesPerTurn = 2
        ..pageEffect = PageTurnEffect.slide);
      final st = await open(t, const Size(800, 1200));
      final g = await t.startGesture(const Offset(700, 600));
      for (var i = 0; i < 8; i++) {
        await g.moveBy(const Offset(-50, 0),
            timeStamp: Duration(milliseconds: 16 * (i + 1)));
        await t.pump(const Duration(milliseconds: 16));
      }
      await g.up(timeStamp: const Duration(milliseconds: 16 * 9));
      final xs = await sample(t, 70);
      expect(xs.last, closeTo(2, 0.002));
      expect(st.page, 2);
      final d = deltas(xs);
      for (var i = 0; i < d.length; i++) {
        if (xs[i] < 1.95) {
          expect(d[i], greaterThan(0.0005), reason: '멈칫한 프레임 $i (${xs[i]})');
        }
      }
    });

    for (final e
        in PageTurnEffect.values.where((e) => e != PageTurnEffect.none)) {
      testWidgets('펼침 · ${e.label}: 연타가 한 흐름으로 이어지고 부드럽게 안착', (t) async {
        ns.update((s) => s
          ..flow = NovelFlow.paged
          ..pagesPerTurn = 2
          ..pageEffect = e);
        final st = await open(t, const Size(1280, 800));
        expect(st.spread, isTrue);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        final a = await sample(t, 5);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        final b = await sample(t, 60);
        final xs = [...a, ...b];
        expect(xs.last, closeTo(2, 0.002));
        expect(st.page, 4);
        final d = deltas(xs);
        // 뒤로 가지 않고, 두 펼침을 가는 빠른 구간도 한 프레임 0.3펼침 아래 (순간 이동 없음)
        for (var k = 0; k < d.length; k++) {
          expect(d[k], greaterThanOrEqualTo(-1e-6), reason: 'frame $k');
          expect(d[k], lessThan(0.3), reason: 'frame $k');
        }
        final i = a.length - 1;
        expect(d[i], greaterThan(d[i - 1] * 0.5));
      });
    }
  });
}
