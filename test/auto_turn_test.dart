import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/reader/reader_settings.dart';

void main() {
  group('nextAutoTurnPage', () {
    int? next(int cur, AutoTurnDirection d, {bool loop = false, int n = 5}) =>
        nextAutoTurnPage(current: cur, count: n, direction: d, loop: loop);
    const fwd = AutoTurnDirection.forward, back = AutoTurnDirection.backward;

    test('앞장: 다음 쪽, 마지막에서 멈춤/반복', () {
      expect(next(0, fwd), 1);
      expect(next(3, fwd), 4);
      expect(next(4, fwd), isNull);
      expect(next(4, fwd, loop: true), 0);
    });
    test('뒷장: 이전 쪽, 첫 쪽에서 멈춤/반복', () {
      expect(next(4, back), 3);
      expect(next(1, back), 0);
      expect(next(0, back), isNull);
      expect(next(0, back, loop: true), 4);
    });
    test('한 쪽짜리 책은 넘길 곳이 없음', () {
      expect(next(0, fwd, loop: true, n: 1), isNull);
      expect(next(0, back, loop: true, n: 0), isNull);
    });
  });

  test('자동 넘기기 · 뒤로가기 설정 저장/불러오기', () async {
    SharedPreferences.setMockInitialValues({});
    final s = ReaderSettings.instance;
    await s.load();
    expect(s.autoTurnDirection, AutoTurnDirection.forward);
    expect(s.autoTurnSeconds, 5);
    expect(s.autoTurnLoop, isFalse);
    expect(s.backClosesViewer, isFalse); // 기본: 방문 기록으로 한 페이지씩 뒤로

    s.update((s) {
      s.autoTurnDirection = AutoTurnDirection.backward;
      s.autoTurnSeconds = 15;
      s.autoTurnLoop = true;
      s.backClosesViewer = true;
    });
    await s.load(); // 다시 읽어도 유지
    expect(s.autoTurnDirection, AutoTurnDirection.backward);
    expect(s.autoTurnSeconds, 15);
    expect(s.autoTurnLoop, isTrue);
    expect(s.backClosesViewer, isTrue);
    expect(autoTurnPresets, contains(15));
  });

  test('예전 기본값(바로 닫기)이 저장돼 있어도 업데이트 후엔 한 페이지씩 뒤로', () async {
    SharedPreferences.setMockInitialValues({'reader.backClosesViewer': true});
    final s = ReaderSettings.instance;
    await s.load();
    expect(s.backClosesViewer, isFalse);
    // 예전 키는 지우지 않아요 (로컬 데이터 유지)
    final p = await SharedPreferences.getInstance();
    expect(p.getBool('reader.backClosesViewer'), isTrue);
  });
}
