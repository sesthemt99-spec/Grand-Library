import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/models.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/display_presets.dart';
import 'package:toonhub/reader/library_screen.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/random_pick.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/series.dart';
import 'package:toonhub/screens/bookmarks_page.dart';
import 'package:toonhub/screens/home_screen.dart';
import 'package:toonhub/screens/random_pick_dialog.dart';
import 'package:toonhub/screens/settings_screen.dart';
import 'package:toonhub/screens/split_view.dart';
import 'package:toonhub/store.dart';
import 'package:toonhub/web/adblock_store.dart';
import 'package:toonhub/web/bookmark_updates.dart';

BookMeta book(String path, String title,
        {int pages = 10,
        int readAt = 0,
        ReadStatus status = ReadStatus.none}) =>
    BookMeta(
        path: path,
        title: title,
        pageCount: pages,
        lastReadAt: readAt,
        status: status,
        addedAt: 1);

void main() {
  final lib = LibraryStore.instance;
  final rs = ReaderSettings.instance;
  late AppStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await rs.load();
    await lib.load();
    await NovelSettings.instance.load();
    await AdBlockStore.instance.load();
    store = AppStore();
    await store.load();
    await BookmarkUpdates.instance.load();
  });

  group('시리즈 이름 · 번호', () {
    test('권 · 화 · vol · 제n권 · 범위 · 확장자', () {
      expect(splitSeriesTitle('원피스 1권'), (name: '원피스', number: 1));
      expect(splitSeriesTitle('원피스 12권 (완결)').number, 12);
      expect(splitSeriesTitle('[원피스] 제3권'), (name: '원피스', number: 3));
      expect(splitSeriesTitle('Berserk vol.2'), (name: 'Berserk', number: 2));
      expect(splitSeriesTitle('Berserk v03'), (name: 'Berserk', number: 3));
      expect(splitSeriesTitle('나 혼자 001~050화'), (name: '나 혼자', number: 1));
      expect(splitSeriesTitle('나 혼자_051-100화.zip'), (name: '나 혼자', number: 51));
      expect(splitSeriesTitle('001화'), (name: '', number: 1));
      expect(splitSeriesTitle('단편 모음').number, isNull);
    });

    test('같은 이름끼리 · 번호뿐이면 같은 폴더끼리 · 2권 이상만 묶기', () {
      final books = [
        book('/m/원피스 2권.cbz', '원피스 2권'),
        book('/m/단편.cbz', '단편'),
        book('/m/원피스 1권.cbz', '원피스 1권'),
        book('/m/원피스  10권.cbz', '원피스  10권'),
        book('/w/나혼자/001화.zip', '001화'),
        book('/w/나혼자/002화.zip', '002화'),
        book('/w/다른/001화.zip', '001화'),
        book('/m/혼자 1권.cbz', '혼자 1권'),
      ];
      final g = groupSeries(books);
      expect(g.length, 5); // 원피스, 단편, 나혼자, 다른/001, 혼자 1권
      final one = g.first.series!;
      expect(one.title, '원피스');
      expect([for (final b in one.books) b.title],
          ['원피스 1권', '원피스 2권', '원피스  10권']); // 번호 순 (10 > 2)
      expect(g[1].book!.title, '단편');
      final folder = g[2].series!;
      expect(folder.title, '나혼자');
      expect(folder.books.length, 2);
      expect(g[3].book!.path, '/w/다른/001화.zip');
      expect(g[4].book!.title, '혼자 1권');
      // 푼 묶음은 낱권으로
      final un = groupSeries(books, ungrouped: {one.key});
      expect(un.where((e) => e.series != null).length, 1);
      expect(un.length, 7);
    });

    test('전체 진행률 · 다음 이어볼 권', () {
      final pages = <String, int>{};
      int last(String p) => pages[p] ?? 0;
      final a = book('/s/a 1권', 'a 1권', readAt: 10),
          b = book('/s/a 2권', 'a 2권', readAt: 20),
          c = book('/s/a 3권', 'a 3권');
      final g = SeriesGroup('k', 'a', [a, b, c]);
      // 아무것도 안 읽음 → 첫 권
      expect(
          SeriesGroup('k', 'a', [book('/1', 'x 1'), book('/2', 'x 2')])
              .next(last)
              .path,
          '/1');
      pages['/s/a 1권'] = 9; // 1권 완독
      pages['/s/a 2권'] = 4; // 2권 50% (가장 최근)
      expect(g.next(last), b);
      expect(g.progress(last), closeTo((1 + 0.5 + 0) / 3, 1e-9));
      expect(g.finishedCount(last), 1);
      pages['/s/a 2권'] = 9; // 2권도 완독 → 다음은 3권
      expect(g.next(last), c);
      c.status = ReadStatus.completed;
      expect(g.next(last), c); // 다 읽었으면 마지막 권
      expect(g.progress(last), 1);
    });

    test('같은 시리즈 앞/뒤 권 (볼륨 키 · 이전/다음 권)', () {
      lib.restore(book('/s/b 1권', 'b 1권'), 0);
      lib.restore(book('/s/b 2권', 'b 2권'), 0);
      lib.restore(book('/s/b 3권', 'b 3권'), 0);
      lib.restore(book('/s/c', 'c'), 0);
      expect(seriesNeighbor(lib, '/s/b 2권', 1), '/s/b 3권');
      expect(seriesNeighbor(lib, '/s/b 2권', -1), '/s/b 1권');
      expect(seriesNeighbor(lib, '/s/b 3권', 1), isNull);
      expect(seriesNeighbor(lib, '/s/c', 1), isNull);
    });
  });

  group('서재 시리즈 카드', () {
    testWidgets('묶기 켜면 한 카드 · 진행률 · 이어볼 권 · 펼치기 · 묶음 풀기', (t) async {
      t.view.physicalSize = const Size(800, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      lib.restore(book('/s/검 1권.cbz', '검 1권', readAt: 5), 9);
      lib.restore(book('/s/검 2권.cbz', '검 2권', readAt: 9), 2);
      lib.restore(book('/s/검 3권.cbz', '검 3권'), 0);
      lib.restore(book('/s/혼자.cbz', '혼자'), 0);
      await t
          .pumpWidget(const MaterialApp(home: Scaffold(body: LibraryPage())));
      await t.pump();
      expect(find.text('검 1권'), findsOneWidget); // 묶기 꺼짐 (기본)
      await t.tap(find.byKey(const Key('library-group-series')));
      await t.pumpAndSettle();
      expect(lib.groupSeries, isTrue);
      const key = 'n:검';
      expect(find.byKey(const ValueKey('series-$key')), findsOneWidget);
      expect(find.text('검 1권'), findsNothing); // 접혀 있음
      expect(find.text('혼자'), findsOneWidget);
      // 1권 완독(100%), 2권 3/10(30%), 3권 0 → 평균 43%
      expect(find.text('3권 · 1권 완독 · 전체 43%'), findsOneWidget);
      expect(find.text('이어보기 · 2'), findsOneWidget); // 최근 읽던 2권
      // 펼치기
      await t.tap(find.byTooltip('권 · 화 펼치기'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('series-child-/s/검 3권.cbz')),
          findsOneWidget);
      // 묶음 풀기 → 낱권, 되돌리기
      await t.tap(find.byKey(const ValueKey('series-menu-$key')));
      await t.pumpAndSettle();
      await t.tap(find.text('이 시리즈 묶음 풀기'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('series-$key')), findsNothing);
      expect(lib.ungroupedSeries, {key});
      await lib.load(); // 저장됨
      expect(lib.ungroupedSeries, {key});
      expect(lib.groupSeries, isTrue);
      lib.regroupSeries(key);
      expect(lib.ungroupedSeries, isEmpty);
    });
  });

  group('오늘 뭐 볼까?', () {
    final cands = [
      const PickCandidate(
          id: 'w:a',
          title: '웹 읽는중',
          status: ReadStatus.reading,
          isWeb: true,
          tags: ['액션']),
      const PickCandidate(
          id: 'l:b', title: '파일 보류', status: ReadStatus.onHold, isWeb: false),
      const PickCandidate(
          id: 'l:c',
          title: '완독',
          status: ReadStatus.reading,
          isWeb: false,
          finished: true),
      const PickCandidate(
          id: 'w:d', title: '하차', status: ReadStatus.dropped, isWeb: true),
    ];

    test('기본: 읽는 중 · 보류 중 안 끝난 것만', () {
      final seen = <String>{};
      for (var i = 0; i < 50; i++) {
        seen.add(pickRandom(cands, const PickFilter(), random: Random(i))!.id);
      }
      expect(seen, {'w:a', 'l:b'});
      expect(
          pickRandom(cands, const PickFilter(unfinishedOnly: false),
                  random: Random(1))!
              .id,
          isNot('w:d'));
      expect(pickRandom(cands, const PickFilter(tag: '액션'))!.id, 'w:a');
      expect(pickRandom(cands, const PickFilter(source: PickSource.local))!.id,
          'l:b');
      expect(pickRandom(cands, const PickFilter(tag: '없음')), isNull);
      // 다시 뽑기는 방금 것을 피해요 (다른 후보가 있으면)
      for (var i = 0; i < 20; i++) {
        expect(
            pickRandom(cands, const PickFilter(),
                    random: Random(i), avoid: 'w:a')!
                .id,
            'l:b');
      }
    });

    testWidgets('북마크 화면 버튼 → 미리보기 · 다시 뽑기 · 열기', (t) async {
      store.toggleBookmark('naver', '읽는 웹툰', 'https://x.test/list?id=1');
      store.setBookmarkStatus(['https://x.test/list?id=1'], ReadStatus.reading);
      lib.restore(book('/p/보류책.cbz', '보류책', status: ReadStatus.onHold), 0);
      lib.setFavorite(['/p/보류책.cbz'], true);
      PageEntry? opened;
      t.view.physicalSize = const Size(900, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: BookmarksPage(
            store: store,
            onOpenWeb: (e, _) => opened = e,
            siteName: (_) => '사이트',
            siteColor: (_) => Colors.green,
          ),
        ),
      ));
      await t.pump();
      await t.tap(find.byKey(const Key('bookmarks-random')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('random-pick-dialog')), findsOneWidget);
      expect(find.text('조건에 맞는 작품 2개'), findsOneWidget);
      // 웹만
      await t.tap(find.descendant(
          of: find.byKey(const Key('random-pick-dialog')),
          matching: find.text('웹')));
      await t.pumpAndSettle();
      expect(find.text('조건에 맞는 작품 1개'), findsOneWidget);
      expect(find.byKey(const Key('random-pick-title')), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const Key('random-pick-title'))).data,
          '읽는 웹툰');
      await t.tap(find.byKey(const Key('random-reroll')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('random-open')));
      await t.pumpAndSettle();
      expect(opened?.title, '읽는 웹툰');
      expect(find.byKey(const Key('random-pick-dialog')), findsNothing);
    });

    testWidgets('조건에 맞는 게 없으면 안내 · 열기 꺼짐', (t) async {
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      showRandomPick(ctx, candidates: const [], onOpen: (_) {});
      await t.pumpAndSettle();
      expect(find.textContaining('조건에 맞는 작품이 없어요'), findsOneWidget);
      expect(
          t
              .widget<FilledButton>(find.byKey(const Key('random-open')))
              .onPressed,
          isNull);
    });
  });

  group('웹 북마크 새 회차 확인 (수동)', () {
    const listPage = '''
<html><body>
<a href="/webtoon/detail?titleId=1&no=3">3화</a>
<a href="/webtoon/detail?titleId=1&amp;no=2">2화</a>
<a href="/webtoon/detail?titleId=1&no=1">1화</a>
<a href="https://ads.other.test/x?no=9">광고</a>
<a href="/notice">공지</a>
<a href="javascript:void(0)">메뉴</a>
</body></html>''';
    final base = Uri.parse('https://comic.test/webtoon/list?titleId=1');

    test('회차 링크 지문: 같은 사이트 회차 링크만, 새 화가 생기면 달라져요', () {
      final a = episodeSignature(listPage, base);
      expect(a, startsWith('3:'));
      final more = listPage.replaceFirst(
          '<a href="/webtoon/detail?titleId=1&no=3">',
          '<a href="/webtoon/detail?titleId=1&no=4">4화</a><a href="/webtoon/detail?titleId=1&no=3">');
      expect(episodeSignature(more, base), startsWith('4:'));
      expect(episodeSignature(more, base), isNot(a));
      // 순서만 바뀌면 그대로 (같은 회차 묶음)
      final reordered = listPage
          .replaceFirst('no=3">3화', 'no=TMP">')
          .replaceFirst('no=1">1화', 'no=3">3화')
          .replaceFirst('no=TMP">', 'no=1">1화');
      expect(episodeSignature(reordered, base), a);
      // 스크립트로만 그리는 페이지 → 판단 못 함
      expect(episodeSignature('<div id="app"></div>', base), isNull);
    });

    testWidgets('처음은 기준만 · 바뀌면 N · 오류는 조용히 · 열면 N 지움', (t) async {
      final up = BookmarkUpdates.instance;
      store.toggleBookmark('s', '작품 A', 'https://comic.test/a/list');
      store.toggleBookmark('s', '작품 B', 'https://comic.test/b/list');
      store.toggleBookmark('s', '작품 C', 'https://comic.test/c/list');
      var round = 0;
      final calls = <String>[];
      up.fetcher = (u) async {
        calls.add(u.path);
        if (u.path.startsWith('/c')) throw Exception('offline');
        if (u.path.startsWith('/b')) return '<div id="app"></div>';
        return round == 0
            ? listPage
            : listPage.replaceFirst('<a href="/notice">',
                '<a href="/webtoon/detail?titleId=1&no=4">4화</a><a href="/notice">');
      };
      addTearDown(() => up.fetcher = defaultPageFetch);
      final r1 = await t.runAsync(() => up.checkAll(store.bookmarks));
      expect(r1!.newCount, 0); // 기준만
      expect(r1.unknown, 1);
      expect(r1.failed, 1);
      expect(up.isNew('https://comic.test/a/list'), isFalse);
      round = 1;
      final r2 = await t.runAsync(() => up.checkAll(store.bookmarks));
      expect(r2!.newCount, 1);
      expect(r2.message, contains('새 회차 1개'));
      expect(up.isNew('https://comic.test/a/list'), isTrue);
      expect(calls.length, 6); // 누를 때만 · 한 번씩
      // 화면: N 배지 · 버튼에 개수
      t.view.physicalSize = const Size(900, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      String? openedUrl;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: BookmarksPage(
            store: store,
            onOpenWeb: (e, url) => openedUrl = url,
            siteName: (_) => '사이트',
            siteColor: (_) => Colors.green,
          ),
        ),
      ));
      await t.pump();
      expect(
          find.byKey(const ValueKey('bookmark-new-https://comic.test/a/list')),
          findsOneWidget);
      expect(find.text('새 회차 1'), findsOneWidget);
      await t.tap(find.text('작품 A'));
      await t.pump();
      expect(openedUrl, 'https://comic.test/a/list');
      expect(up.isNew('https://comic.test/a/list'), isFalse);
      expect(
          find.byKey(const ValueKey('bookmark-new-https://comic.test/a/list')),
          findsNothing);
      // 저장 · 정리
      await up.load();
      expect(up.newCount, 0);
      up.prune(['https://comic.test/b/list']);
    });
  });

  group('넓은 화면 2단 보기', () {
    test('펼친 화면 · 태블릿 가로에서만', () {
      expect(splitViewAvailable(const Size(1280, 800)), isTrue);
      expect(splitViewAvailable(const Size(832, 750)), isTrue);
      expect(splitViewAvailable(const Size(800, 1280)), isFalse);
      expect(splitViewAvailable(const Size(412, 915)), isFalse);
      expect(splitViewAvailable(const Size(915, 412)), isFalse); // 폰 가로
      expect(splitListWidth(1280), closeTo(420, 0.01));
      expect(splitListWidth(800), 300);
    });

    testWidgets('켜면 왼쪽 목록 + 오른쪽 칸, 목록에서 연 화면은 오른쪽에 · 뒤로가기로 닫힘', (t) async {
      t.view.physicalSize = const Size(1280, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      store.toggleBookmark('naver', '분할 작품', 'https://x.test/list');
      await t.pumpWidget(MaterialApp(home: HomeScreen(store: store)));
      await t.pump();
      await t.tap(find.text('북마크').last);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('split-detail')), findsNothing); // 기본 끔
      await t.tap(find.byKey(const Key('home-split-toggle')));
      await t.pumpAndSettle();
      expect(rs.splitView, isTrue);
      expect(find.byKey(const Key('split-detail')), findsOneWidget);
      expect(find.byKey(const Key('split-placeholder')), findsOneWidget);
      // 목록은 왼쪽 420, 칸은 그 오른쪽
      final pane = t.getRect(find.byKey(const Key('split-detail')));
      expect(pane.width, greaterThan(500));
      // 오른쪽 칸에 화면 열기 (칸 크기가 화면 크기로 보임)
      late Size seen;
      final ctx = t.element(find.text('분할 작품'));
      SplitDetailScope.push(ctx, MaterialPageRoute<void>(builder: (c) {
        seen = MediaQuery.sizeOf(c);
        return const Scaffold(body: Text('오른쪽 뷰어'));
      }));
      await t.pumpAndSettle();
      expect(find.text('오른쪽 뷰어'), findsOneWidget);
      expect(find.text('분할 작품'), findsOneWidget); // 목록은 그대로
      expect(seen.width, closeTo(pane.width, 0.01));
      // 기기 뒤로가기 → 오른쪽 칸만 닫힘
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('오른쪽 뷰어'), findsNothing);
      expect(find.byKey(const Key('split-placeholder')), findsOneWidget);
      // 좁은 화면(세로)에서는 2단 아님
      t.view.physicalSize = const Size(800, 1280);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('split-detail')), findsNothing);
      expect(find.byKey(const Key('home-split-toggle')), findsNothing);
    });
  });

  group('설정 5개 그룹 안에 새 항목', () {
    testWidgets('검색으로 찾기: 볼륨 키(③) · 여백 압축/2단(①) · 시리즈(⑤)', (t) async {
      t.view.physicalSize = const Size(900, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await DisplayPresets.instance.load();
      await t.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
      await t.pump();
      for (final id in ['reader', 'novel', 'input', 'web', 'data']) {
        expect(find.byKey(Key('settings-section-$id')), findsOneWidget);
      }
      Future<void> search(String q) async {
        await t.enterText(find.byKey(const Key('settings-search')), q);
        await t.pumpAndSettle();
      }

      await search('볼륨');
      expect(find.byKey(const Key('settings-volume-switch')), findsOneWidget);
      await t.tap(find.byKey(const Key('settings-volume-switch')));
      await t.pumpAndSettle();
      expect(rs.volumeKeysOn, isTrue);
      expect(find.byKey(const Key('settings-volume-up')), findsOneWidget);
      await t.tap(find.text('위 = 이전 화/권 · 아래 = 다음 화/권'));
      await t.pumpAndSettle();
      expect(rs.volumeDown.name, 'nextChapter');

      await search('여백 압축');
      expect(find.byKey(const Key('settings-gap-compress')), findsOneWidget);
      await t.tap(find.text('강하게'));
      await t.pumpAndSettle();
      expect(rs.gapCompress.name, 'strong');

      await search('2단');
      await t.tap(find.byKey(const Key('settings-split-view')));
      await t.pumpAndSettle();
      expect(rs.splitView, isTrue);

      await search('시리즈');
      await t.tap(find.byKey(const Key('settings-group-series')));
      await t.pumpAndSettle();
      expect(lib.groupSeries, isTrue);
      expect(t.takeException(), isNull);
    });

    test('백업: 예전 형식 그대로 · 화면별 필터 프리셋도 함께', () async {
      await DisplayPresets.instance.load();
      DisplayPresets.instance.update(DisplayProfile.unfolded,
          (p) => p.copyWith(filters: true, warmth: 0.6));
      final json =
          lib.exportJson(displayPresets: DisplayPresets.instance.toJson());
      expect(json, contains('"warmth": 0.6'));
      await DisplayPresets.instance.load();
      SharedPreferences.setMockInitialValues({});
      await rs.load();
      await DisplayPresets.instance.load();
      lib.importJson(json,
          onDisplayPresets: DisplayPresets.instance.importJson);
      final p = DisplayPresets.instance.presetFor(DisplayProfile.unfolded);
      expect(p.filters, isTrue);
      expect(p.warmth, 0.6);
    });
  });
}
