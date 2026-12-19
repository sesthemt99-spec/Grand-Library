import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:toonhub/features/manga_translation/models.dart';
import 'package:toonhub/features/manga_translation/ondemand_translator.dart';

import 'fakes.dart';

void main() {
  late Directory tmp;
  const ref = ChapterRef('다크 개더링', 84);
  final img = Uint8List.fromList([1, 2, 3]);
  Future<Uint8List?> load() async => img;

  setUp(() async => tmp = await Directory.systemTemp.createTemp('mt_od'));
  tearDown(() => tmp.delete(recursive: true));

  Matcher code(OnDemandErrorCode c) =>
      throwsA(isA<OnDemandFailure>().having((e) => e.code, 'code', c));

  test('기본은 꺼짐: 엔진을 부르지 않아요', () async {
    final tr = FakeTranslator();
    final s = OnDemandService(
        cacheRoot: tmp.path, translator: tr, isEnabled: () => false);
    expect(s.canRequest, isFalse);
    await expectLater(s.request(ref: ref, page: 3, loadImage: load),
        code(OnDemandErrorCode.disabled));
    expect(tr.calls, 0);
  });

  test('엔진 미설정', () async {
    final s = OnDemandService(
        cacheRoot: tmp.path,
        translator: const UnconfiguredTranslator(),
        isEnabled: () => true);
    expect(const UnconfiguredTranslator().label, '엔진 미설정');
    await expectLater(s.request(ref: ref, page: 3, loadImage: load),
        code(OnDemandErrorCode.engineNotConfigured));
    expect(s.calls, 0);
    expect(Directory(p.join(tmp.path, 'ondemand_cache')).existsSync(), isFalse);
  });

  test('1장 번역 → ondemand_cache/<시리즈>_<화>_p<쪽>.json, 다시 부르지 않아요', () async {
    final tr = FakeTranslator();
    final s = OnDemandService(
        cacheRoot: tmp.path,
        translator: tr,
        isEnabled: () => true,
        now: () => DateTime.utc(2026, 12, 19));
    final r =
        await s.request(ref: ref, page: 3, loadImage: load, rawFile: '3.jpg');
    expect(r.status, statusOnDemand); // 엔진이 translated라고 해도 실시간으로 표시
    expect(r.isOnDemand, isTrue);
    expect(r.note, contains('미확정'));
    expect(r.rawFile, '3.jpg');
    expect(r.lines.single.note, '추정');
    final f = File(p.join(tmp.path, 'ondemand_cache', '다크_개더링_84_p3.json'));
    expect(f.existsSync(), isTrue);
    expect(jsonDecode(f.readAsStringSync())['status'], 'ondemand');
    expect(File('${f.path}.tmp').existsSync(), isFalse);

    final again = await s.request(ref: ref, page: 3, loadImage: load);
    expect(again.lines.single.ko, '안녕 3');
    expect(tr.calls, 1);

    // 앱을 다시 켜도(새 서비스) 캐시를 써요 · 꺼져 있어도 저장본은 보여 줘요
    final s2 = OnDemandService(
        cacheRoot: tmp.path, translator: tr, isEnabled: () => false);
    expect((await s2.cached(ref, 3))!.isOnDemand, isTrue);
    expect((await s2.request(ref: ref, page: 3, loadImage: load)).page, 3);
    expect(tr.calls, 1);
  });

  test('같은 쪽은 한 번만 · 다른 쪽은 끝날 때까지 막아요 (한 번에 1장)', () async {
    final tr = FakeTranslator()..delay = const Duration(milliseconds: 30);
    final s = OnDemandService(
        cacheRoot: tmp.path, translator: tr, isEnabled: () => true);
    final a = s.request(ref: ref, page: 5, loadImage: load);
    final b = s.request(ref: ref, page: 5, loadImage: load);
    await expectLater(s.request(ref: ref, page: 6, loadImage: load),
        code(OnDemandErrorCode.busy));
    final rs = await Future.wait([a, b]);
    expect(rs.map((r) => r.page), [5, 5]);
    expect(tr.calls, 1);
    // 끝나면 다음 쪽 가능
    expect((await s.request(ref: ref, page: 6, loadImage: load)).page, 6);
    expect(tr.calls, 2);
  });

  test('그림 없음 · 엔진 실패는 캐시를 만들지 않아요', () async {
    final tr = FakeTranslator();
    final s = OnDemandService(
        cacheRoot: tmp.path, translator: tr, isEnabled: () => true);
    await expectLater(s.request(ref: ref, page: 1, loadImage: () async => null),
        code(OnDemandErrorCode.noImage));
    tr.fail = true;
    await expectLater(s.request(ref: ref, page: 1, loadImage: load),
        code(OnDemandErrorCode.engineFailed));
    expect(await s.cached(ref, 1), isNull);
    tr.fail = false;
    await s.request(ref: ref, page: 1, loadImage: load);
    expect(tr.calls, 2);
  });

  test('이 화의 캐시만 지우기', () async {
    final s = OnDemandService(
        cacheRoot: tmp.path,
        translator: FakeTranslator(),
        isEnabled: () => true);
    await s.request(ref: ref, page: 1, loadImage: load);
    await s.request(
        ref: const ChapterRef('다크 개더링', 85), page: 1, loadImage: load);
    expect(await s.clear(ref), 1);
    expect(await s.cached(ref, 1), isNull);
    expect(await s.cached(const ChapterRef('다크 개더링', 85), 1), isNotNull);
  });
}
