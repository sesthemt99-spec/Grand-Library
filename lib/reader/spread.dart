/// 가로 2쪽 펼침 보기 계산.
library;

/// 펼침 방식
enum SpreadMode {
  off('한 쪽씩'),
  landscape('가로일 때 2쪽'),
  always('항상 2쪽');

  final String label;
  const SpreadMode(this.label);
}

/// 쪽 묶음 만들기. 결과의 각 항목은 1쪽 또는 2쪽 (읽는 순서대로).
/// [coverAlone]이면 첫 쪽(표지)은 혼자, 그다음부터 [1,2], [3,4] …
/// 마지막에 한 쪽이 남으면 혼자 보여요.
List<List<int>> buildSpreads(int count, {bool coverAlone = true}) {
  final out = <List<int>>[];
  var i = 0;
  if (coverAlone && count > 0) {
    out.add([0]);
    i = 1;
  }
  for (; i < count; i += 2) {
    out.add(i + 1 < count ? [i, i + 1] : [i]);
  }
  return out;
}

/// 쪽 번호가 들어 있는 묶음 번호
int spreadIndexOf(List<List<int>> spreads, int page) {
  for (var s = 0; s < spreads.length; s++) {
    if (spreads[s].contains(page)) return s;
  }
  return spreads.isEmpty ? 0 : spreads.length - 1;
}

/// 지금 화면에서 2쪽 보기를 쓸지
bool useSpread(SpreadMode mode,
        {required double width, required double height}) =>
    switch (mode) {
      SpreadMode.off => false,
      SpreadMode.always => true,
      SpreadMode.landscape => width > height,
    };
