import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/models.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/screens/bookmarks_page.dart';
import 'package:toonhub/store.dart';

void main() {
  late AppStore store;
  final lib = LibraryStore.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    await lib.load();
    store = AppStore();
    await store.load();
    store.toggleBookmark(
        'naver', '웹 작품', 'https://comic.naver.com/webtoon/list?titleId=1');
    store.updateProgress(
        'naver', 'https://comic.naver.com/webtoon/detail?titleId=1&no=3', '3화');
    lib.touch('/x/내책.cbz', pageCount: 10);
    lib.setFavorite(['/x/내책.cbz'], true);
  });

  Future<void> pump(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: BookmarksPage(
          store: store,
          onOpenWeb: (_, __) {},
          siteName: (_) => '네이버웹툰',
          siteColor: (_) => Colors.green,
        ),
      ),
    ));
    await t.pump();
  }

  testWidgets('웹 북마크와 서재 즐겨찾기를 함께, 진도와 함께 보여 준다', (t) async {
    await pump(t);
    expect(find.text('2개'), findsOneWidget);
    expect(find.text('웹 작품'), findsOneWidget);
    expect(find.text('내책'), findsOneWidget);
    expect(find.textContaining('마지막: 3화'), findsOneWidget);
    expect(find.textContaining('1/10쪽'), findsOneWidget);

    await t.tap(find.text('웹'));
    await t.pump();
    expect(find.text('1개'), findsOneWidget);
    expect(find.text('내책'), findsNothing);
  });

  testWidgets('스와이프로 해제 → 되돌리기, 서재 책 자체는 남음', (t) async {
    await pump(t);
    await t.drag(find.text('내책'), const Offset(-600, 0));
    await t.pumpAndSettle();
    expect(find.text('내책'), findsNothing);
    expect(lib['/x/내책.cbz'], isNotNull); // 서재 항목은 그대로
    expect(lib['/x/내책.cbz']!.favorite, isFalse);
    await t.tap(find.text('되돌리기'));
    await t.pumpAndSettle();
    expect(find.text('내책'), findsOneWidget);
    expect(lib['/x/내책.cbz']!.favorite, isTrue);
  });

  testWidgets('선택 해제와 상태 바꾸기, 모두 해제(확인)', (t) async {
    await pump(t);
    await t.longPress(find.text('웹 작품'));
    await t.pump();
    expect(find.text('1개 선택'), findsOneWidget);
    await t.tap(find.byTooltip('상태 바꾸기'));
    await t.pumpAndSettle();
    await t.tap(find.text('완독'));
    await t.pumpAndSettle();
    expect(store.bookmarks.single.status, ReadStatus.completed);

    await t.tap(find.byTooltip('선택한 북마크 해제'));
    await t.pumpAndSettle();
    expect(store.bookmarks, isEmpty);

    await t.tap(find.text('모두 해제'));
    await t.pumpAndSettle();
    expect(find.text('북마크 모두 해제'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, '모두 해제'));
    await t.pumpAndSettle();
    expect(lib.query(favoritesOnly: true), isEmpty);
    expect(lib.length, 1); // 책은 서재에 그대로
    expect(find.textContaining('북마크가 없어요'), findsOneWidget);
  });
}
