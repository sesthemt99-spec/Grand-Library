import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/features/manga_translation/models.dart';
import 'package:toonhub/features/manga_translation/translation_settings.dart';

import 'fakes.dart';

void main() {
  group('ChapterTranslation', () {
    test('84화 구조를 읽고 쪽 · 파일 이름으로 찾아요', () {
      final c = ChapterTranslation.fromJson(sampleChapter(), series: '다크 개더링');
      expect(c.series, '다크 개더링');
      expect(c.chapter, 84);
      expect(
          c.updatedAt!.isAtSameMomentAs(DateTime.utc(2026, 12, 19, 10, 53, 8)),
          isTrue);
      expect(c.pages, hasLength(3));
      expect(c.lineCount, 6);
      expect(c.pageAt(2)!.rawFile, '2.jpg');
      expect(c.pageByFile('3.JPG')!.page, 3);
      expect(c.pageAt(9), isNull);
      final l = c.pageAt(1)!.lines[1];
      expect(l.hasNote, isTrue);
      expect(l.note, '효과음');
      expect(c.pageAt(1)!.isOnDemand, isFalse);
    });

    test('왕복 변환이 같아요', () {
      final c = ChapterTranslation.fromJson(sampleChapter());
      final again = ChapterTranslation.fromJson(c.toJson());
      expect(again.toJson(), c.toJson());
    });

    test('ondemand 상태 · 쪽 메모', () {
      final p = PageTranslation.fromJson({
        'page': '4', // 문자열 번호도 받아요
        'status': 'ondemand',
        'note': '미확정',
        'lines': [
          {'id': 'a', 'src': 's', 'ko': 'k'}
        ],
      });
      expect(p.page, 4);
      expect(p.isOnDemand, isTrue);
      expect(p.note, '미확정');
      expect(p.lines.single.note, '');
    });

    test('chapter · pages가 없으면 FormatException', () {
      expect(() => ChapterTranslation.fromJson({'pages': []}),
          throwsFormatException);
      expect(() => ChapterTranslation.fromJson({'chapter': 1}),
          throwsFormatException);
    });
  });

  group('Glossary', () {
    test('읽기 · 규칙 · 변화 비교', () {
      final g = Glossary.fromJson(sampleGlossary());
      expect(g.series, '다크 개더링');
      expect(g.terms.first.ko, '음양사');
      expect(g.rules['sfx'], '의성어');
      expect(g.sourceChapters, [84]);
      final g2 = Glossary.fromJson(sampleGlossary(terms: [
        {'src': 'onmyoji', 'ko': '음양사'},
        {'src': 'Shikigami', 'ko': '시키가미'},
        {'src': 'Miko', 'ko': '무녀'},
      ]));
      final d = g2.diff(g);
      expect([d.added, d.changed, d.removed], [1, 1, 0]);
      expect(g.diff(g2).removed, 1);
      expect(g.diff(g).isEmpty, isTrue);
      expect(g.diff(null).added, 2);
    });
  });

  group('ChapterRef', () {
    test('Drive 상대 경로 규칙', () {
      const r = ChapterRef('다크 개더링', 84);
      expect(r.glossaryPath, '다크 개더링/meta/glossary.json');
      expect(r.outPath, '다크 개더링/84화/out/chapter_84_kr.json');
      expect(r.outPathCandidates, hasLength(1));
      expect(const ChapterRef('A', 8).outPathCandidates.last,
          'A/8화/out/chapter_08_kr.json');
      expect(ChapterRef.decode(r.encode()), r);
      expect(ChapterRef.decode('x|y'), isNull);
    });

    test('경로 · 제목으로 시리즈/화 추정', () {
      expect(
          guessChapterRef(
              '/storage/emulated/0/MangaTranslate/다크 개더링/84화/raw', '84화'),
          const ChapterRef('다크 개더링', 84));
      expect(guessChapterRef('/sdcard/다크 개더링/84화', '84화'),
          const ChapterRef('다크 개더링', 84));
      expect(guessChapterRef('/sdcard/x/다크 개더링 85화.cbz', '다크 개더링 85화'),
          const ChapterRef('다크 개더링', 85));
      expect(guessChapterRef('/sdcard/만화/아무책', '아무책'), isNull);
    });
  });

  test('RemoteStat.sameAs', () {
    final t = DateTime.utc(2026, 1, 1);
    final st = RemoteStat(modifiedTime: t, md5: 'aa');
    expect(st.sameAs(st.toJson()), isTrue);
    expect(st.sameAs(RemoteStat(modifiedTime: t, md5: 'bb').toJson()), isFalse);
    expect(
        st.sameAs(RemoteStat(
                modifiedTime: t.add(const Duration(seconds: 1)), md5: 'aa')
            .toJson()),
        isFalse);
    expect(
        RemoteStat(modifiedTime: t)
            .sameAs(RemoteStat(modifiedTime: t).toJson()),
        isTrue);
    expect(st.sameAs(null), isFalse);
  });
}
