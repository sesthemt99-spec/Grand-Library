import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/reader/local_book.dart';
import 'package:toonhub/reader/reader_screen.dart';
import 'package:toonhub/reader/reader_settings.dart';

/// v1.20.0+48 핫픽스: 쪽이 0개인 책(그림을 못 읽은 폴더)을 열면
/// initState의 clamp(0, -1)이 ArgumentError를 내 릴리스에서 회색 화면만 보이던 문제
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
  });

  for (final mode in ReadMode.values) {
    testWidgets('빈 폴더 ($mode, 저장된 쪽 7): 예외 없이 안내 화면', (t) async {
      ReaderSettings.instance.update((s) => s.mode = mode);
      final dir = Directory.systemTemp.createTempSync('empty_book');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/readme.txt').writeAsStringSync('그림 아님');
      ReaderSettings.instance.saveLastPage(dir.path, 7);
      final book = await t.runAsync(() => LocalBook.open(dir.path));
      expect(book!.pages, isEmpty);
      expect(book.isFolder, isTrue);

      await t.pumpWidget(MaterialApp(home: ReaderScreen(book: book)));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('reader-empty')), findsOneWidget);
      expect(find.textContaining('읽을 수 있는 그림을 찾지 못했어요'), findsOneWidget);
      expect(find.textContaining('ZIP · CBZ'), findsOneWidget);

      // 닫을 때(dispose)도 예외 없음
      await t.pumpWidget(const SizedBox());
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('쪽 없는 압축 파일은 짧은 안내', (t) async {
    await t.pumpWidget(MaterialApp(
        home: ReaderScreen(book: LocalBook('/t/empty.cbz', '빈 압축', const []))));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('이미지가 없어요.'), findsOneWidget);
    expect(find.textContaining('ZIP · CBZ'), findsNothing);
  });
}
