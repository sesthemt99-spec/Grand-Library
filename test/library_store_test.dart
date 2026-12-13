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
}
