import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/assist/display_filter.dart';
import 'package:toonhub/models.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/spread.dart';
import 'package:toonhub/reader/tap_zones.dart';
import 'package:toonhub/store.dart';
import 'package:toonhub/web/history_nav.dart';

void main() {
  group('터치존', () {
    test('칸 나누기', () {
      expect(tapZoneAt(0.1, 0.5), TapZone.left);
      expect(tapZoneAt(0.9, 0.1), TapZone.right);
      expect(tapZoneAt(0.5, 0.1), TapZone.top);
      expect(tapZoneAt(0.5, 0.9), TapZone.bottom);
      expect(tapZoneAt(0.5, 0.5), TapZone.center);
    });
    test('오→왼 읽기에서 좌우 바꾸기', () {
      final z = Map.of(defaultTapZones);
      expect(tapActionFor(z, TapZone.left), TapAction.prevPage);
      expect(tapActionFor(z, TapZone.left, rtl: true), TapAction.nextPage);
      expect(tapActionFor(z, TapZone.left, rtl: true, swapForRtl: false),
          TapAction.prevPage);
      expect(tapActionFor(z, TapZone.top, rtl: true), TapAction.screenUp);
    });
    test('저장 형식 왕복 · 잘못된 값 무시', () {
      final z = Map.of(defaultTapZones)..[TapZone.center] = TapAction.nextPage;
      expect(decodeTapZones(encodeTapZones(z)), z);
      expect(decodeTapZones('left:oops,bad,center:none')[TapZone.center],
          TapAction.none);
      expect(decodeTapZones(null), defaultTapZones);
    });
  });

  group('2쪽 펼침', () {
    test('표지 혼자 / 함께', () {
      expect(buildSpreads(5), [
        [0],
        [1, 2],
        [3, 4]
      ]);
      expect(buildSpreads(6), [
        [0],
        [1, 2],
        [3, 4],
        [5]
      ]);
      expect(buildSpreads(5, coverAlone: false), [
        [0, 1],
        [2, 3],
        [4]
      ]);
      expect(buildSpreads(0), isEmpty);
    });
    test('쪽 → 펼침 번호, 화면 방향', () {
      final sp = buildSpreads(7);
      expect(spreadIndexOf(sp, 0), 0);
      expect(spreadIndexOf(sp, 2), 1);
      expect(spreadIndexOf(sp, 6), 3);
      expect(useSpread(SpreadMode.landscape, width: 1200, height: 800), isTrue);
      expect(
          useSpread(SpreadMode.landscape, width: 800, height: 1200), isFalse);
      expect(useSpread(SpreadMode.always, width: 800, height: 1200), isTrue);
      expect(useSpread(SpreadMode.off, width: 1200, height: 800), isFalse);
    });
  });

  group('화면 필터', () {
    List<double> apply(List<double> m, List<double> rgb) => [
          for (var r = 0; r < 3; r++)
            (m[r * 5] * rgb[0] +
                    m[r * 5 + 1] * rgb[1] +
                    m[r * 5 + 2] * rgb[2] +
                    m[r * 5 + 4])
                .clamp(0, 255)
                .toDouble()
        ];
    test('기본값은 그대로', () {
      expect(isIdentityFilter(), isTrue);
      expect(apply(displayColorMatrix(), [10, 128, 250]), [10, 128, 250]);
    });
    test('반전: 흰색↔검은색, 회색은 밝기만 뒤집힘', () {
      final m = displayColorMatrix(invert: true);
      expect(apply(m, [255, 255, 255]), [0, 0, 0]);
      expect(apply(m, [0, 0, 0]), [255, 255, 255]);
      final g = apply(m, [100, 100, 100]);
      for (final v in g) {
        expect(v, closeTo(155, 1));
      }
    });
    test('대비: 가운데 회색은 그대로, 양끝은 벌어짐', () {
      final m = displayColorMatrix(contrast: 1.5);
      expect(apply(m, [128, 128, 128]), [128, 128, 128]);
      expect(apply(m, [200, 200, 200]).first, greaterThan(200));
      expect(apply(m, [50, 50, 50]).first, lessThan(50));
    });
    test('색온도 · 웹 CSS', () {
      expect(warmthOverlay(0).a, 0);
      expect(warmthOverlay(1).a, greaterThan(warmthOverlay(0.3).a));
      expect(webFilterCss(), 'none');
      expect(webFilterCss(invert: true, contrast: 1.2),
          'invert(1) hue-rotate(180deg) contrast(1.20)');
      expect(webFilterJs(), contains("st.textContent = ''"));
      expect(webFilterJs(invert: true), contains('invert(1)'));
    });
  });

  group('사이트 주소 규칙 · 작품 키', () {
    const r =
        SiteRules(episode: r'/series/(\d+)/ep/\d+', list: r'/series/(\d+)/?$');
    test('규칙으로 회차/목록, 작품 키', () {
      expect(r.isEpisode('https://x.com/series/7/ep/3'), isTrue);
      expect(r.isEpisode('https://x.com/series/7'), isFalse);
      expect(isEpisodeUrl('https://x.com/series/7/ep/3', rules: r), isTrue);
      expect(workKeyOf('https://x.com/series/7/ep/3', rules: r), 'x.com:7');
      expect(workKeyOf('https://x.com/series/7', rules: r), 'x.com:7');
      expect(const SiteRules().isEpisode('https://x.com/a'), isNull);
    });
    test('잘못된 규칙은 오류 표시, 적용은 무시', () {
      expect(SiteRules.validate('(abc'), isNotNull);
      expect(SiteRules.validate(r'/a/\d+'), isNull);
      expect(
          const SiteRules(episode: '(abc').isEpisode('https://x.com'), isNull);
    });
    test('기본 서비스 작품 키', () {
      expect(
          workKeyOf('https://comic.naver.com/webtoon/detail?titleId=55&no=2'),
          'naver.com:55');
      expect(workKeyOf('https://m.comic.naver.com/webtoon/list?titleId=55'),
          'naver.com:55');
      expect(workKeyOf('https://www.lezhin.com/ko/comic/abc/12'),
          'lezhin.com:abc');
      expect(workKeyOf('https://webtoon.kakao.com/viewer/my-title/999'),
          'kakao.com:my-title');
      expect(workKeyOf('https://webtoon.kakao.com/content/my-title/1'),
          'kakao.com:my-title');
      expect(workKeyOf('https://example.com/read?seriesId=9&ep=1'),
          'example.com:9');
      expect(workKeyOf('https://example.com/'), isNull);
    });
  });

  group('웹 북마크 (AppStore)', () {
    late AppStore store;
    const naver = 'naver';
    String list(int id) => 'https://comic.naver.com/webtoon/list?titleId=$id';
    String ep(int id, int n) =>
        'https://comic.naver.com/webtoon/detail?titleId=$id&no=$n';

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = AppStore();
      await store.load();
      store.toggleBookmark(naver, '작품 1', list(1));
      store.toggleBookmark(naver, '작품 2', list(2));
      store.toggleBookmark(naver, '작품 3', list(3));
    });

    test('개별 · 선택 · 전체 해제와 되돌리기 (원래 자리)', () {
      expect(store.bookmarks.map((b) => b.title), ['작품 3', '작품 2', '작품 1']);
      final one = store.removeBookmarks([list(2)]);
      expect(store.bookmarks.map((b) => b.title), ['작품 3', '작품 1']);
      store.restoreBookmarks(one);
      expect(store.bookmarks.map((b) => b.title), ['작품 3', '작품 2', '작품 1']);
      final all = store.clearBookmarks();
      expect(store.bookmarks, isEmpty);
      expect(all.length, 3);
      store.restoreBookmarks(all);
      expect(store.bookmarks.length, 3);
      // 북마크 해제가 기록 · 사이트에 영향 없음
      store.recordVisit(naver, '작품 1', list(1));
      store.removeBookmarks([list(1)]);
      expect(store.history.single.url, list(1));
    });

    test('상태 · 태그', () {
      store.setBookmarkStatus([list(1), list(2)], ReadStatus.completed);
      store.addBookmarkTags([list(1)], ['액션', ' 판타지 ']);
      store.removeBookmarkTag([list(1)], '액션');
      final b1 = store.bookmarks.firstWhere((b) => b.url == list(1));
      expect(b1.status, ReadStatus.completed);
      expect(b1.tags, ['판타지']);
    });

    test('회차를 보면 같은 작품 북마크의 마지막 본 화가 갱신', () {
      store.updateProgress(naver, ep(2, 7), '7화');
      final b2 = store.bookmarks.firstWhere((b) => b.url == list(2));
      expect(b2.lastEpisodeUrl, ep(2, 7));
      expect(b2.lastEpisodeTitle, '7화');
      expect(b2.readAt, greaterThan(0));
      expect(b2.resumeUrl, ep(2, 7));
      // 다른 작품 · 목록 화면은 그대로
      expect(store.bookmarks.firstWhere((b) => b.url == list(1)).lastEpisodeUrl,
          isNull);
      store.updateProgress(naver, list(2), '목록');
      expect(store.bookmarks.firstWhere((b) => b.url == list(2)).lastEpisodeUrl,
          ep(2, 7));
    });

    test('저장 · 다시 읽기 · 사이트 규칙', () async {
      store.setBookmarkStatus([list(3)], ReadStatus.onHold);
      store.setSiteRules('custom_x',
          const SiteRules(episode: r'/s/(\d+)/e/\d+', list: r'/s/(\d+)$'));
      final again = AppStore();
      await again.load();
      expect(again.bookmarks.firstWhere((b) => b.url == list(3)).status,
          ReadStatus.onHold);
      expect(again.rulesFor('custom_x')?.episode, r'/s/(\d+)/e/\d+');
      again.setSiteRules('custom_x', const SiteRules());
      expect(again.rulesFor('custom_x'), isNull);
    });

    test('PageEntry JSON 왕복 (예전 형식도 읽음)', () {
      const e = PageEntry(
          siteId: 's',
          title: 't',
          url: 'https://a.com',
          time: 1,
          tags: ['x'],
          status: ReadStatus.reading,
          workKey: 'a.com:1',
          lastEpisodeUrl: 'https://a.com/e',
          lastEpisodeTitle: 'E',
          readAt: 5);
      final back = PageEntry.fromJson(jsonDecode(jsonEncode(e.toJson())));
      expect(back.toJson(), e.toJson());
      final old = PageEntry.fromJson(
          {'siteId': 's', 'title': 't', 'url': 'https://a.com', 'time': 1});
      expect(old.status, ReadStatus.none);
      expect(old.tags, isEmpty);
    });
  });

  group('서재 백업 미리보기 · 깨진 경로', () {
    late LibraryStore lib;
    bool exists(String p) => !p.contains('gone');

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await ReaderSettings.instance.load();
      lib = LibraryStore.instance;
      await lib.load();
      lib.touch('/a/keep.cbz', pageCount: 10);
      lib.touch('/a/gone.cbz', pageCount: 10);
    });

    test('미리보기: 추가 · 변경 · 그대로 · 없는 파일 수', () {
      final backup = lib.exportJson(webBookmarks: [
        {'siteId': 's', 'title': 'w', 'url': 'https://a.com/1', 'time': 1},
      ]);
      // 기기 상태를 바꿔 본다: 한 권은 태그 추가(변경), 백업에 없는 새 책도 하나
      lib.setTags('/a/keep.cbz', ['완결']);
      lib.remove('/a/gone.cbz');
      final p = lib.previewImport(backup, fileExists: exists, webBookmarks: {});
      expect(p.booksAdded, 1); // gone.cbz (지금은 없음)
      expect(p.booksChanged, 1); // keep.cbz 태그가 다름
      expect(p.booksUnchanged, 0);
      expect(p.booksMissingFiles, 1);
      expect(p.webAdded, 1);
      expect(p.version, 2);
      // 미리보기는 아무것도 바꾸지 않음
      expect(lib['/a/gone.cbz'], isNull);
    });

    test('없는 파일 제외하고 가져오기, 웹 북마크 전달', () {
      final backup = lib.exportJson(webBookmarks: [
        {'siteId': 's', 'title': 'w', 'url': 'https://a.com/1', 'time': 1},
      ]);
      lib.remove('/a/gone.cbz');
      lib.remove('/a/keep.cbz');
      List<Map<String, dynamic>>? web;
      final n = lib.importJson(backup,
          skipMissingFiles: true,
          fileExists: exists,
          onWebBookmarks: (w) => web = w);
      expect(n, 1);
      expect(lib['/a/keep.cbz'], isNotNull);
      expect(lib['/a/gone.cbz'], isNull);
      expect(web?.single['url'], 'https://a.com/1');
    });

    test('깨진 경로 정리와 되돌리기', () {
      ReaderSettings.instance.saveLastPage('/a/gone.cbz', 4);
      expect(lib.missingBooks(fileExists: exists).single.path, '/a/gone.cbz');
      final gone = lib.removeMissing(fileExists: exists);
      expect(gone.single.$2, 4);
      expect(lib['/a/gone.cbz'], isNull);
      expect(lib['/a/keep.cbz'], isNotNull);
      lib.restore(gone.single.$1, gone.single.$2);
      expect(lib['/a/gone.cbz'], isNotNull);
      expect(ReaderSettings.instance.lastPage('/a/gone.cbz'), 4);
    });

    test('즐겨찾기 모두 해제는 책을 지우지 않음', () {
      lib.setFavorite(['/a/keep.cbz', '/a/gone.cbz'], true);
      final cleared = lib.clearFavorites();
      expect(cleared.length, 2);
      expect(lib.length, 2);
      expect(lib.query(favoritesOnly: true), isEmpty);
      lib.setStatus(['/a/keep.cbz'], ReadStatus.reading);
      expect(lib['/a/keep.cbz']!.status, ReadStatus.reading);
    });

    test('예전(v1) 백업도 읽음', () {
      final v1 = jsonEncode({
        'type': 'library-backup',
        'version': 1,
        'books': [
          {'path': '/a/old.zip', 'title': 'old', 'lastPage': 2}
        ],
      });
      final p = lib.previewImport(v1, fileExists: (_) => true);
      expect(p.booksAdded, 1);
      expect(p.version, 1);
      expect(lib.importJson(v1, fileExists: (_) => true), 1);
      expect(() => lib.previewImport('not json'), throwsFormatException);
    });
  });
}
