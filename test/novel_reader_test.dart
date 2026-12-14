import 'dart:convert';
import 'dart:io';

import 'package:cp949_codec/cp949_codec.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/novel/novel_book.dart';
import 'package:toonhub/novel/novel_reader_screen.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/novel/paginate.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/web/novel_extract.dart';

NovelBook _book({int chapters = 3, int paras = 40}) => NovelBook(
      path: '/t/novel.txt',
      title: '테스트 소설',
      chapters: [
        for (var c = 0; c < chapters; c++)
          NovelChapter('${c + 1}화', [
            for (var i = 0; i < paras; i++)
              '${c + 1}화 $i번째 문단. 주인공은 길을 걸으며 생각했다. 바람이 불고 해가 졌다.'
          ])
      ],
    );

class _FakeSource implements NovelChapterSource {
  int loads = 0;
  @override
  bool canLoad(int dir) => dir > 0;
  @override
  Future<NovelBook?> load(int dir) async {
    loads++;
    return NovelBook(
        path: 'https://n.example.com/ep/${loads + 1}',
        title: '웹소설',
        chapters: [
          NovelChapter('${loads + 1}화', ['다음 화 본문 ${loads + 1}'])
        ]);
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    await NovelSettings.instance.load();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
  });

  Future<NovelReaderScreenState> open(WidgetTester t, NovelBook b,
      {NovelChapterSource? source,
      bool Function(NovelBook)? isMarked,
      void Function(NovelBook)? onMark}) async {
    t.view.physicalSize = const Size(420, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: NovelReaderScreen(
            book: b,
            source: source,
            isBookmarked: isMarked,
            onToggleBookmark: onMark)));
    await t.pump();
    await t.pump();
    return t.state(find.byType(NovelReaderScreen));
  }

  testWidgets('세로 스크롤: 제목 · 본문 · 끝의 다음 화 버튼', (t) async {
    final st = await open(t, _book());
    expect(find.text('1화'), findsOneWidget);
    expect(find.textContaining('1화 0번째 문단'), findsOneWidget);
    await t.scrollUntilVisible(
        find.byKey(const Key('novel-next-chapter')), 400);
    await t.ensureVisible(find.byKey(const Key('novel-next-chapter')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('novel-next-chapter')));
    await t.pumpAndSettle();
    expect(st.chapter, 1);
    expect(find.textContaining('2화 0번째 문단'), findsOneWidget);
  });

  testWidgets('가운데 탭 = 메뉴, 목차로 화 이동, 화 위치 표시', (t) async {
    final st = await open(t, _book(chapters: 5));
    await t.tapAt(const Offset(210, 400));
    await t.pump();
    expect(find.byKey(const Key('novel-chapter-position')), findsOneWidget);
    expect(find.text('1 / 5 화'), findsOneWidget);
    await t.tap(find.byKey(const Key('novel-toc')));
    await t.pumpAndSettle();
    await t.tap(find.text('4화'));
    await t.pumpAndSettle();
    expect(st.chapter, 3);
    expect(find.text('4 / 5 화'), findsOneWidget);
  });

  testWidgets('좌우 페이지: 쪽 번호, 키보드 → / ←, 화 경계 넘기', (t) async {
    NovelSettings.instance.update((s) => s.flow = NovelFlow.paged);
    final st = await open(t, _book(chapters: 2));
    final pageText = find.byKey(const Key('novel-page-number'));
    expect(pageText, findsOneWidget);
    final total =
        int.parse((t.widget<Text>(pageText).data!).split('/').last.trim());
    expect(total, greaterThan(1));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(st.page, 1);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(st.page, 0);
    // 마지막 쪽에서 한 번 더 → 다음 화 첫 쪽
    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(st.chapter, 1);
    expect(st.page, 0);
    // 첫 쪽에서 ← → 이전 화 마지막 쪽
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(st.chapter, 0);
    expect(st.page, total - 1);
    // 오른쪽 칸 탭 = 다음 쪽 (터치존 기본값)
    await t.sendKeyEvent(LogicalKeyboardKey.home);
    await t.pumpAndSettle();
    await t.tapAt(const Offset(400, 400));
    await t.pumpAndSettle();
    expect(st.page, 1);
  });

  testWidgets('글자 크기를 키우면 쪽이 늘고, 읽던 비율은 유지', (t) async {
    NovelSettings.instance.update((s) => s.flow = NovelFlow.paged);
    final st = await open(t, _book(chapters: 1, paras: 60));
    int total() => int.parse(t
        .widget<Text>(find.byKey(const Key('novel-page-number')))
        .data!
        .split('/')
        .last
        .trim());
    final before = total();
    st.next();
    st.next();
    await t.pumpAndSettle();
    final frac = st.offset;
    NovelSettings.instance.update((s) => s.fontSize = 28);
    await t.pumpAndSettle();
    expect(total(), greaterThan(before));
    expect((st.offset - frac).abs(), lessThan(0.15));
  });

  testWidgets('배경 테마 · 넘김 방식 설정 시트', (t) async {
    await open(t, _book());
    await t.tapAt(const Offset(210, 400));
    await t.pump();
    await t.tap(find.byKey(const Key('novel-settings')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('novel-theme-dark')));
    await t.pump();
    expect(NovelSettings.instance.theme, NovelTheme.dark);
    await t.tap(find.text(NovelFlow.paged.label));
    await t.pump();
    expect(NovelSettings.instance.flow, NovelFlow.paged);
    final scaffold = t.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffold.backgroundColor, NovelTheme.dark.background);
  });

  testWidgets('읽던 곳 저장 · 이어보기', (t) async {
    NovelSettings.instance.update((s) => s.flow = NovelFlow.paged);
    final st = await open(t, _book());
    await st.goChapter(2);
    await t.pumpAndSettle();
    st.next();
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox()); // 닫기 → 저장
    final pos = NovelSettings.instance.position('/t/novel.txt');
    expect(pos.chapter, 2);
    expect(pos.offset, greaterThan(0));
    final again = await open(t, _book());
    expect(again.chapter, 2);
    expect(again.page, greaterThan(0));
  });

  testWidgets('북마크 버튼 · B 키', (t) async {
    var marked = false;
    await open(t, _book(),
        isMarked: (_) => marked, onMark: (_) => marked = !marked);
    await t.sendKeyEvent(LogicalKeyboardKey.keyB);
    await t.pump();
    expect(marked, isTrue);
    await t.tapAt(const Offset(210, 400));
    await t.pump();
    expect(find.byIcon(Icons.bookmark_rounded), findsOneWidget);
    await t.tap(find.byKey(const Key('novel-bookmark')));
    await t.pump();
    expect(marked, isFalse);
  });

  testWidgets('웹소설: 마지막에서 다음 화를 웹에서 불러옴 · 원본 웹페이지 버튼', (t) async {
    final src = _FakeSource();
    final st = await open(
        t,
        NovelBook(path: 'https://n.example.com/ep/1', title: '웹소설', chapters: [
          NovelChapter('1화', ['첫 화 본문'])
        ]),
        source: src);
    await st.goChapter(1);
    await t.pumpAndSettle();
    expect(src.loads, 1);
    expect(st.book.path, 'https://n.example.com/ep/2');
    expect(find.text('다음 화 본문 2'), findsOneWidget);
    await t.tapAt(const Offset(210, 400));
    await t.pump();
    expect(find.byKey(const Key('novel-back-to-web')), findsOneWidget);
  });

  test('쪽 나누기: 글이 빠지거나 겹치지 않음', () {
    final paras = [
      for (var i = 0; i < 30; i++) List.filled(12, '문장$i 하나 둘 셋.').join(' ')
    ];
    const style = TextStyle(fontSize: 16, height: 1.6);
    final pages = paginate(paras,
        style: style, width: 300, height: 400, paragraphGap: 0.5, title: '제목');
    expect(pages.length, greaterThan(3));
    expect(pages.first.first.isTitle, isTrue);
    // 이어 붙인 조각을 합치면 원래 문단과 같아야 해요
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
  });

  group('웹소설 추출 결과 읽기', () {
    test('JSON → 페이지, 제목 줄 중복 제거, 링크 검사', () {
      final p = WebNovelPage.parse(
          jsonEncode({
            'url': 'https://n.example.com/ep/12',
            'title': '달빛 검객',
            'chapterTitle': '12화',
            'paragraphs': ['12화', '첫 문단', '  ', '둘째 문단'],
            'prev': 'https://n.example.com/ep/11',
            'next': 'javascript:go()',
            'novel': true,
          }),
          pageUrl: 'https://n.example.com/ep/12')!;
      expect(p.paragraphs, ['첫 문단', '둘째 문단']);
      expect(p.prevUrl, 'https://n.example.com/ep/11');
      expect(p.nextUrl, isNull);
      expect(p.looksLikeNovel, isTrue);
      final b = p.toBook();
      expect(b.path, 'https://n.example.com/ep/12');
      expect(b.chapters.single.title, '12화');
      expect(WebNovelPage.parse('not json', pageUrl: 'x'), isNull);
      expect(WebNovelPage.parse(null, pageUrl: 'x'), isNull);
    });

    test('WebNovelSource: 링크가 있는 쪽만, 불러오면 다음 링크로 갱신', () async {
      WebNovelPage pg(int n) => WebNovelPage(
          url: 'https://n.example.com/ep/$n',
          title: '달빛 검객',
          chapterTitle: '$n화',
          paragraphs: ['본문 $n'],
          prevUrl: n > 1 ? 'https://n.example.com/ep/${n - 1}' : null,
          nextUrl: 'https://n.example.com/ep/${n + 1}');
      final opened = <String>[];
      final src = WebNovelSource(pg(1), (u) async {
        opened.add(u);
        return pg(int.parse(u.split('/').last));
      });
      expect(src.canLoad(-1), isFalse);
      expect(src.canLoad(1), isTrue);
      expect(src.bookmarkTitle, '달빛 검객 - 1화');
      final b = await src.load(1);
      expect(b!.chapters.single.title, '2화');
      expect(src.canLoad(-1), isTrue);
      expect(opened, ['https://n.example.com/ep/2']);
    });
  });

  test('파일 열기: EUC-KR TXT · 지원하지 않는 형식', () async {
    final dir = await Directory.systemTemp.createTemp('novel');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/옛날소설.txt');
    await f.writeAsBytes(cp949.encode('제1장 시작\n옛날 옛적에\n제2장 끝\n그리고 행복하게'));
    final b = await NovelBook.open(f.path);
    expect(b.encoding, 'cp949');
    expect(b.title, '옛날소설');
    expect(b.chapters.map((c) => c.title), ['제1장 시작', '제2장 끝']);
    expect(NovelBook.isNovelPath('/a/b.EPUB'), isTrue);
    expect(NovelBook.isNovelPath('/a/b.cbz'), isFalse);
    expect(() => NovelBook.open('${dir.path}/x.pdf'), throwsUnsupportedError);
  });
}
