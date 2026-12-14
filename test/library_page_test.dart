import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/reader/library_screen.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/reader_settings.dart';

void main() {
  testWidgets('추천 태그 칩을 누르면 검색창과 목록에 바로 반영되고, 보기·정렬 전환이 보인다',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    final lib = LibraryStore.instance;
    await lib.load();
    lib.touch('/x/원피스.cbz', pageCount: 3);
    lib.touch('/x/진격.cbz', pageCount: 3);
    lib.addTags(['/x/원피스.cbz'], ['모험']);
    lib.addTags(['/x/진격.cbz'], ['액션']);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: LibraryPage())));
    await tester.pump();

    // 한눈에 보이는 컨트롤
    expect(find.text('2권'), findsOneWidget);
    expect(find.text('기본'), findsOneWidget);
    expect(find.text('간략'), findsOneWidget);
    expect(find.text('최근'), findsOneWidget);

    // 추천 칩 '모험' → 검색창에 tag:모험, 목록 1권
    await tester.tap(find.widgetWithText(ActionChip, '모험'));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'tag:모험 ');
    expect(find.text('1권'), findsOneWidget);
    expect(find.text('원피스'), findsOneWidget);
    expect(find.text('진격'), findsNothing);

    // 적용된 칩의 x → 검색 해제
    await tester.tap(find.byTooltip('검색에서 빼기').first);
    await tester.pump();
    expect(field.controller!.text, '');
    expect(find.text('2권'), findsOneWidget);

    // 간략 보기로 전환
    await tester.tap(find.text('간략'));
    await tester.pump();
    expect(lib.compact, isTrue);

    // 길게 눌러 선택 모드
    await tester.longPress(find.text('원피스'));
    await tester.pump();
    expect(find.text('1권 선택'), findsOneWidget);
  });

  testWidgets('소설(TXT · EPUB)도 서재에서 함께: 화 단위 진도 · 소설 아이콘 · 태그 검색',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    final lib = LibraryStore.instance;
    await lib.load();
    final dir = Directory.systemTemp.createTempSync('lib-novel');
    addTearDown(() => dir.deleteSync(recursive: true));
    final txt = '${dir.path}/달빛 검객.txt';
    File(txt).writeAsStringSync('1화\n본문\n2화\n본문');
    lib.touch(txt, pageCount: 12);
    ReaderSettings.instance.saveLastPage(txt, 2);
    lib.addTags([txt], ['무협']);
    lib.touch('/x/원피스.cbz', pageCount: 3);

    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LibraryPage())));
    await tester.pump();
    await tester.pump();

    expect(find.text('달빛 검객'), findsOneWidget);
    expect(find.textContaining('3 / 12화 · 25%'), findsOneWidget);
    expect(find.byIcon(Icons.auto_stories_outlined), findsOneWidget);

    await tester.tap(find.widgetWithText(ActionChip, '무협'));
    await tester.pump();
    expect(find.text('1권'), findsOneWidget);
    expect(find.text('원피스'), findsNothing);
  });
}
