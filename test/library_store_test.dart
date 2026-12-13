import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/reader_settings.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    await LibraryStore.instance.load();
  });

  test('태그 검색: tag:포함 -tag:제외 + 제목', () {
    final lib = LibraryStore.instance;
    lib.touch('/a/원피스.cbz', pageCount: 10);
    lib.touch('/a/진격.cbz', pageCount: 10);
    lib.touch('/a/원펀맨.zip', pageCount: 10);
    lib.setTags('/a/원피스.cbz', ['모험', 'Shonen Jump']);
    lib.setTags('/a/진격.cbz', ['액션', '완결']);
    lib.setTags('/a/원펀맨.zip', ['액션', 'shonen jump']);

    expect(lib['/a/원피스.cbz']!.tags, ['shonen_jump', '모험']);
    expect(lib.query(search: 'tag:액션').length, 2);
    expect(lib.query(search: 'tag:액션 -tag:완결').single.title, '원펀맨');
    expect(lib.query(search: '원 tag:shonen_jump').length, 2);
    expect(lib.query(search: 'tag:없는태그'), isEmpty);
    expect(lib.suggestTags('tag:sho'), ['shonen_jump']);
    expect(lib.allTags.first.key, 'shonen_jump'); // 2권으로 가장 많음
  });

  test('즐겨찾기 필터와 백업 왕복', () {
    final lib = LibraryStore.instance;
    lib.touch('/b/책1.zip', pageCount: 5);
    lib.touch('/b/책2.zip', pageCount: 5);
    lib.toggleFavorite('/b/책2.zip');
    ReaderSettings.instance.saveLastPage('/b/책2.zip', 3);
    expect(lib.query(favoritesOnly: true).single.path, '/b/책2.zip');

    final json = lib.exportJson();
    lib.remove('/b/책2.zip');
    expect(lib['/b/책2.zip'], isNull);
    expect(lib.importJson(json), greaterThanOrEqualTo(2));
    expect(lib['/b/책2.zip']!.favorite, isTrue);
    expect(ReaderSettings.instance.lastPage('/b/책2.zip'), 3);
    expect(() => lib.importJson('{"x":1}'), throwsFormatException);
  });

  test('여러 권 태그 일괄 추가 · 빼기 · 이름 바꾸기 · 지우기', () {
    final lib = LibraryStore.instance;
    for (final p in ['/c/1.zip', '/c/2.zip', '/c/3.zip']) {
      lib.touch(p, pageCount: 1);
    }
    lib.addTags(['/c/1.zip', '/c/2.zip'], ['액션', ' 판타지 ']);
    expect(lib.tagCounts(['/c/1.zip', '/c/2.zip', '/c/3.zip']),
        {'액션': 2, '판타지': 2});
    lib.removeTagFrom(['/c/1.zip'], '액션');
    expect(lib['/c/1.zip']!.tags, ['판타지']);
    lib.toggleFavoriteTag('판타지');
    lib.renameTag('판타지', 'Fantasy');
    expect(lib['/c/2.zip']!.tags, ['fantasy', '액션']);
    expect(lib.favoriteTags, contains('fantasy'));
    lib.deleteTag('fantasy');
    expect(lib.allTags.map((e) => e.key), ['액션']);
    expect(lib.favoriteTags, isNot(contains('fantasy')));
    lib.setFavorite(['/c/1.zip', '/c/3.zip'], true);
    expect(lib.query(favoritesOnly: true).length, 2);
    lib.setSort(LibrarySort.title);
    expect(lib.sort, LibrarySort.title);
  });

  test('추천 칩을 누르면 검색어에 바로 반영', () {
    // 입력 중인 단어를 태그로 완성
    expect(LibraryQuery.applyTag('원피스 판', '판타지'), '원피스 tag:판타지 ');
    expect(LibraryQuery.applyTag('tag:액', '액션'), 'tag:액션 ');
    // 띄어쓴 뒤에는 뒤에 붙이기
    expect(LibraryQuery.applyTag('원피스 ', '판타지'), '원피스 tag:판타지 ');
    expect(LibraryQuery.applyTag('', '완결'), 'tag:완결 ');
    // 관계없는 단어는 남겨 둠
    expect(LibraryQuery.applyTag('원피스', '액션'), '원피스 tag:액션 ');
    // 같은 태그는 두 번 넣지 않음, 반대 부호는 바꿈
    expect(LibraryQuery.applyTag('tag:액션 ', '액션'), 'tag:액션 ');
    expect(LibraryQuery.applyTag('tag:공포 ', '공포', exclude: true),
        '-tag:공포 ');
    // 칩의 x
    expect(LibraryQuery.removeTag('원피스 tag:액션 -tag:공포', '액션'),
        '원피스 -tag:공포 ');
    expect(LibraryQuery.removeTag('tag:액션', '액션'), '');
  });
}

