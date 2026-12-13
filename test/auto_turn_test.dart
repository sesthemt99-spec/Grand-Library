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
    expect(s.backClosesViewer, isTrue); // 기본: 뒤로가기로 바로 닫기

    s.update((s) {
      s.autoTurnDirection = AutoTurnDirection.backward;
      s.autoTurnSeconds = 15;
      s.autoTurnLoop = true;
      s.backClosesViewer = false;
    });
    await s.load(); // 다시 읽어도 유지
    expect(s.autoTurnDirection, AutoTurnDirection.backward);
    expect(s.autoTurnSeconds, 15);
    expect(s.autoTurnLoop, isTrue);
    expect(s.backClosesViewer, isFalse);
    expect(autoTurnPresets, contains(15));
  });
}
