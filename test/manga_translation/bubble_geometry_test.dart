import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toonhub/features/manga_translation/bubble_geometry.dart';
import 'package:toonhub/features/manga_translation/models.dart';

void main() {
  const view = Size(1000, 800);

  group('칸 (한 쪽 · 2쪽 펼침 · 오→왼 · 책장 넘기기)', () {
    test('한 쪽: 화면 전체 · 가운데', () {
      final s = slotsFor(viewport: view, spread: [4], rtl: false);
      expect(s.single.index, 4);
      expect(s.single.slot, const Rect.fromLTWH(0, 0, 1000, 800));
      expect(s.single.alignment, Alignment.center);
    });

    test('펼침 왼→오: 앞 쪽이 왼쪽(오른쪽 정렬), 다음 쪽이 오른쪽(왼쪽 정렬)', () {
      final s = slotsFor(
          viewport: view, spread: [2, 3], rtl: false, isSpreadMode: true);
      expect(s.map((e) => e.index), [2, 3]);
      expect(s[0].slot, const Rect.fromLTWH(0, 0, 500, 800));
      expect(s[0].alignment, Alignment.centerRight);
      expect(s[1].slot, const Rect.fromLTWH(500, 0, 500, 800));
      expect(s[1].alignment, Alignment.centerLeft);
    });

    test('펼침 오→왼: 앞 쪽이 오른쪽', () {
      final s = slotsFor(
          viewport: view, spread: [2, 3], rtl: true, isSpreadMode: true);
      expect(s[0].index, 3);
      expect(s[1].index, 2);
      expect(s[1].slot.left, 500);
    });

    test('책장 넘기기 표지: 왼→오는 오른쪽 절반, 오→왼은 왼쪽 절반 · 일반 펼침의 한 쪽은 전체', () {
      final a = slotsFor(
          viewport: view,
          spread: [0],
          rtl: false,
          isSpreadMode: true,
          bookScene: true,
          unit: 0);
      expect(a.single.slot.left, 500);
      final b = slotsFor(
          viewport: view,
          spread: [0],
          rtl: true,
          isSpreadMode: true,
          bookScene: true,
          unit: 0);
      expect(b.single.slot.left, 0);
      final c =
          slotsFor(viewport: view, spread: [0], rtl: false, isSpreadMode: true);
      expect(c.single.slot.width, 1000);
    });
  });

  group('그림 사각형 · 좌표 변환', () {
    test('contain + 정렬', () {
      // 세로 그림 800x1200 → 높이 800에 맞춰 폭 533.3
      final r = containRect(const Size(800, 1200),
          const Rect.fromLTWH(0, 0, 1000, 800), Alignment.center);
      expect(r.height, 800);
      expect(r.width, closeTo(533.33, 0.01));
      expect(r.left, closeTo(233.33, 0.01));
      // 펼침 왼쪽 면: 제본선(오른쪽)에 붙음
      final l = containRect(const Size(800, 1200),
          const Rect.fromLTWH(0, 0, 500, 800), Alignment.centerRight);
      expect(l.right, closeTo(500, 0.01));
    });

    test('상자 → 화면 (줌 없음 · 2배 줌 + 팬)', () {
      const img = Rect.fromLTWH(100, 0, 400, 800);
      const box = NormBox(0.25, 0.5, 0.5, 1.0); // 오른쪽 위 1/4
      expect(boxToView(box, img, Matrix4.identity()),
          const Rect.fromLTRB(300, 200, 500, 400));
      final m = Matrix4.identity()
        ..translateByDouble(-150, -50, 0, 1)
        ..scaleByDouble(2, 2, 1, 1);
      expect(boxToView(box, img, m), const Rect.fromLTRB(450, 350, 850, 750));
    });

    test('펼침 오른쪽 면의 상자는 오른쪽 절반에', () {
      final s = slotsFor(
          viewport: view, spread: [2, 3], rtl: false, isSpreadMode: true)[1];
      final img = containRect(const Size(800, 1200), s.slot, s.alignment);
      final r =
          boxToView(const NormBox(0, 0, 0.1, 0.1), img, Matrix4.identity());
      expect(r.left, closeTo(500, 0.01)); // 제본선에서 시작
      expect(r.width, closeTo(50, 0.01)); // 500 폭에 맞춰짐 (800x1200 → 500x750)
    });
  });

  group('글자 맞추기', () {
    test('넓은 말풍선은 큰 글자 · 좁은 상자는 줄여서 · 너무 작으면 폴백', () {
      final big = fitBubbleText('서둘러야 해', const Size(200, 60));
      expect(big.fallback, isFalse);
      expect(big.fontSize, 16);
      final small = fitBubbleText('조금 긴 대사를 좁은 말풍선에 넣어 봐요', const Size(90, 70));
      expect(small.fallback, isFalse);
      expect(small.fontSize, lessThan(16));
      expect(small.maxLines, greaterThan(1));
      // 세로쓰기처럼 아주 좁고 긴 상자 → 한 자씩 세로로 (v1.23.2)
      final vertical = fitBubbleText('세로로 쓴 긴 효과음 대사입니다', const Size(14, 200));
      expect(vertical.fallback, isFalse);
      expect(vertical.vertical, isTrue);
      // 너무 작으면 폴백
      expect(fitBubbleText('아주 긴 대사가 들어갈 수 없는 상자', const Size(12, 12)).fallback,
          isTrue);
      expect(fitBubbleText('', const Size(100, 100)).fallback, isTrue);
    });
  });
}
