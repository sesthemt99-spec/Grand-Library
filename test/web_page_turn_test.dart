import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/web/web_page_turn.dart';

void main() {
  group('webBackAction (뒤로가기)', () {
    test('바로 닫기 켜짐: 기록이 있어도, 전체화면이어도 즉시 닫기', () {
      for (final immersive in [false, true]) {
        for (final canGoBack in [false, true]) {
          expect(
            webBackAction(
                closeOnBack: true, immersive: immersive, canGoBack: canGoBack),
            WebBackAction.close,
          );
        }
      }
    });
    test('바로 닫기 꺼짐: 전체화면 해제 → 사이트 뒤로 → 닫기', () {
      expect(
          webBackAction(closeOnBack: false, immersive: true, canGoBack: true),
          WebBackAction.exitImmersive);
      expect(
          webBackAction(closeOnBack: false, immersive: false, canGoBack: true),
          WebBackAction.webBack);
      expect(
          webBackAction(
              closeOnBack: false, immersive: false, canGoBack: false),
          WebBackAction.close);
    });
  });

  group('webPageTurnTarget (화면 단위 넘기기)', () {
    double? t(double top, bool fwd, {bool loop = false}) => webPageTurnTarget(
        top: top, maxTop: 3000, viewport: 1000, forward: fwd, loop: loop);

    test('앞장: 화면 높이(95%)만큼 아래로, 맨 아래는 끝까지만', () {
      expect(t(0, true), 950);
      expect(t(950, true), 1900);
      expect(t(2500, true), 3000); // 남은 만큼만
    });
    test('앞장: 맨 아래에서 멈춤 / 반복이면 맨 위로', () {
      expect(t(3000, true), isNull);
      expect(t(2999, true), isNull); // 소수점 오차 허용
      expect(t(3000, true, loop: true), 0);
    });
    test('뒷장: 위로, 맨 위에서 멈춤 / 반복이면 맨 아래로', () {
      expect(t(3000, false), 2050);
      expect(t(500, false), 0);
      expect(t(0, false), isNull);
      expect(t(1, false), isNull);
      expect(t(0, false, loop: true), 3000);
    });
    test('스크롤할 내용이 없으면 멈춤', () {
      expect(
          webPageTurnTarget(
              top: 0, maxTop: 0, viewport: 800, forward: true, loop: true),
          isNull);
    });
  });

  test('스크롤 정보 해석', () {
    final m = parseScrollMetrics('{"top":120.5,"max":4000,"vh":800}');
    expect(m?.top, 120.5);
    expect(m?.max, 4000);
    expect(m?.viewport, 800);
    expect(parseScrollMetrics({'top': 1, 'max': 2, 'vh': 3})?.viewport, 3);
    expect(parseScrollMetrics('null'), isNull);
    expect(parseScrollMetrics(null), isNull);
    expect(webScrollToJs(950), contains('top: 950.0'));
    expect(webScrollMetricsJs, contains('__toonhubScroller'));
  });
}
