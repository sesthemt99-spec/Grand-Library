import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/reader/local_book.dart';
import 'package:toonhub/reader/reader_screen.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/spread.dart';
import 'package:toonhub/reader/tap_zones.dart';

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

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    // 테스트 화면(800x600)은 가로라서, 이 테스트는 한 쪽씩 보기로 고정
    ReaderSettings.instance.update((s) => s.spreadMode = SpreadMode.off);
    // 화면 꺼짐 방지 플러그인은 테스트에서 응답만 흉내 냅니다.
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
  });

  LocalBook book(int n) => LocalBook('/t/book.cbz', '테스트 책',
      [for (var i = 0; i < n; i++) BookPage.memory(_png)]);

  Future<void> open(WidgetTester t, int pages) async {
    await t.pumpWidget(MaterialApp(home: ReaderScreen(book: book(pages))));
    await t.pump();
  }

  testWidgets('상태 칩에 자동 넘김이 보이고, 앞장으로 넘기다 마지막 쪽에서 멈춘다', (t) async {
    ReaderSettings.instance.update((s) => s.autoTurnSeconds = 2);
    await open(t, 3);
    expect(find.text('1 / 3쪽 · 왼→오'), findsOneWidget);
    expect(find.text('자동 넘김 꺼짐'), findsOneWidget);

    await t.tap(find.text('자동 넘김 꺼짐'));
    await t.pump();
    // 시작하면 화면이 숨고 작은 표시만 남음
    expect(find.byIcon(Icons.pause_circle), findsOneWidget);

    await t.pump(const Duration(milliseconds: 2100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('2 / 3'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 2100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('3 / 3'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 2100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('마지막 쪽이라 자동 넘기기를 멈췄어요.'), findsOneWidget);
    expect(find.byIcon(Icons.pause_circle), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('뒷장 + 반복: 첫 쪽에서 마지막 쪽으로 이어진다', (t) async {
    ReaderSettings.instance.update((s) {
      s.autoTurnSeconds = 2;
      s.autoTurnDirection = AutoTurnDirection.backward;
      s.autoTurnLoop = true;
    });
    ReaderSettings.instance.saveLastPage('/t/book.cbz', 1);
    await open(t, 3);
    expect(find.text('2 / 3쪽 · 왼→오'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.keyT); // 키보드로 시작
    await t.pump();
    await t.pump(const Duration(milliseconds: 2100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('1 / 3'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 2100));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('3 / 3'), findsOneWidget); // 반복
    await t.tap(find.byIcon(Icons.pause_circle));
    await t.pump();
    expect(find.byIcon(Icons.pause_circle), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('가로 2쪽 보기: 표지 혼자, 펼침 단위로 넘기고 작품별 방향 저장', (t) async {
    ReaderSettings.instance.update((s) {
      s.spreadMode = SpreadMode.landscape; // 테스트 화면은 가로
      s.coverAlone = true;
    });
    await open(t, 5); // [0] [1,2] [3,4]
    await t.pump();
    expect(find.text('1 / 5쪽 · 왼→오'), findsOneWidget);
    expect(find.text('가로일 때 2쪽'), findsOneWidget);

    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    expect(find.text('2-3 / 5쪽 · 왼→오'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await t.pump();
    expect(find.text('4-5 / 5쪽 · 왼→오'), findsOneWidget);

    // D: 이 작품만 오→왼으로 (기본 방향은 그대로)
    await t.sendKeyEvent(LogicalKeyboardKey.keyD);
    await t.pump();
    expect(find.text('4-5 / 5쪽 · 오→왼'), findsOneWidget);
    expect(
        ReaderSettings.instance.directionFor('/t/book.cbz'), ReadDirection.rtl);
    expect(ReaderSettings.instance.direction, ReadDirection.ltr);
    // 오→왼에서는 ←가 다음, →가 이전
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    expect(find.text('2-3 / 5쪽 · 오→왼'), findsOneWidget);

    // 표지 혼자 끄기 → [0,1] [2,3] [4]
    ReaderSettings.instance.update((s) => s.coverAlone = false);
    await t.pump();
    await t.pump();
    expect(find.text('1-2 / 5쪽 · 오→왼'), findsOneWidget); // 2쪽이 든 [0,1]
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('터치존: 기본 배치와 바꾼 배치', (t) async {
    await open(t, 4); // 한 쪽씩 (setUp)
    final size = t.getSize(find.byType(ReaderScreen));
    // 오른쪽 칸 = 다음 쪽
    await t.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('2 / 4쪽 · 왼→오'), findsOneWidget);
    // 가운데 = 메뉴 숨기기 → 작은 표시만
    await t.tapAt(Offset(size.width * 0.5, size.height * 0.5));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('2 / 4'), findsOneWidget);

    // 왼쪽 칸을 '다음 쪽'으로 바꾸기
    ReaderSettings.instance
        .update((s) => s.tapZoneActions[TapZone.left] = TapAction.nextPage);
    await t.pump();
    await t.tapAt(Offset(size.width * 0.1, size.height * 0.5));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('3 / 4'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
