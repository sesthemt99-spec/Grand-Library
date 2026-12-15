import 'dart:ui' show DisplayFeature, DisplayFeatureType;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../reader/page_turn.dart';
import '../reader/screen_profile.dart';

/// 소설 배경 테마
enum NovelTheme {
  light('기본', Color(0xFFFFFFFF), Color(0xFF1F1F1F)),
  sepia('미색', Color(0xFFF6EFDD), Color(0xFF3B2F22)),
  dark('다크', Color(0xFF121212), Color(0xFFD9D9D9));

  final String label;
  final Color background;
  final Color text;
  const NovelTheme(this.label, this.background, this.text);
}

/// 넘기는 방식: 세로 스크롤 / 좌우 페이지
enum NovelFlow {
  scroll('세로 스크롤'),
  paged('좌우 페이지');

  final String label;
  const NovelFlow(this.label);
}

/// 읽던 곳: 화 번호 + 그 화 안의 위치(0~1)
class NovelPosition {
  final int chapter;
  final double offset;
  const NovelPosition(this.chapter, this.offset);

  @override
  String toString() => '$chapter:${offset.toStringAsFixed(4)}';

  static NovelPosition parse(String? s) {
    if (s == null) return const NovelPosition(0, 0);
    final parts = s.split(':');
    return NovelPosition(
      int.tryParse(parts.first) ?? 0,
      parts.length > 1 ? (double.tryParse(parts[1]) ?? 0).clamp(0.0, 1.0) : 0,
    );
  }
}

/// 소설 리더 설정 (모든 소설 공통) + 책별 읽던 곳
class NovelSettings extends ChangeNotifier {
  NovelSettings._() {
    ScreenProfiles.instance.addSeeder(_seedProfiles);
  }
  static final NovelSettings instance = NovelSettings._();

  late SharedPreferences _p;

  double fontSize = 18; // 14 ~ 32
  double lineHeight = 1.7; // 1.2 ~ 2.4
  double sidePadding = 20; // 좌우 여백 8 ~ 64
  double paragraphGap = 0.6; // 문단 사이 (글자 크기 배수) 0 ~ 1.5
  double verticalPadding = 24; // 위아래 여백 8 ~ 64 (상태바 · 내비게이션 바와 별도)

  /// 화면 높이 자동 맞춤 (잘림 방지): 상태바 · 내비게이션 바 · 독 · 화면 가장자리(노치)를
  /// 빼고 남은 높이에 맞춰 쪽을 나누고, 줄 높이의 반올림 오차만큼 여유를 둬요. 기본 켬.
  bool fitToScreen = true;
  NovelTheme theme = NovelTheme.light;
  // ---- 폴더블 화면별로 따로 쓰는 값 (전면 화면 · 펼친 화면, screen_profile.dart) ----
  final _flow = Profiled<NovelFlow>('novel.flow', NovelFlow.scroll,
      encode: (v) => v.name,
      decode: (s) => NovelFlow.values.where((e) => e.name == s).firstOrNull);
  final _effect = Profiled<PageTurnEffect>(
      'novel.pageEffect', PageTurnEffect.slide,
      encode: (v) => v.name,
      decode: (s) => PageTurnEffect.parse(s, fallback: PageTurnEffect.slide));
  final _pages = Profiled<int>('novel.pagesPerTurn', 1,
      encode: (v) => '$v', decode: (s) => s == '2' ? 2 : (s == '1' ? 1 : null));

  NovelFlow get flow => _flow.value;
  set flow(NovelFlow v) => _flow.value = v;

  /// 좌우 페이지 모드 넘김 효과
  PageTurnEffect get pageEffect => _effect.value;
  set pageEffect(PageTurnEffect v) => _effect.value = v;

  /// 좌우 페이지 모드에서 한 번에 넘기는 쪽 수 (1 또는 2)
  int get pagesPerTurn => _pages.value;
  set pagesPerTurn(int v) => _pages.value = v == 2 ? 2 : 1;
  bool get twoPageTurn => pagesPerTurn == 2;

  /// 특정 화면의 값 (설정 화면 · 테스트용)
  ({NovelFlow flow, int pages, PageTurnEffect effect}) valuesFor(
          ScreenProfile p) =>
      (
        flow: _flow.valueFor(p),
        pages: _pages.valueFor(p),
        effect: _effect.valueFor(p)
      );

  /// 폴더블로 처음 알아챘을 때 화면별 처음 값: 전면은 1장씩(나머지는 지금 값),
  /// 펼친 화면은 접힘선을 실제로 봤으면 좌우 페이지 + 2단 펼침 + 책장 넘기기.
  void _seedProfiles({required bool fold}) {
    _flow.seed(ScreenProfile.compact, _flow.base);
    _pages.seed(ScreenProfile.compact, 1);
    _effect.seed(ScreenProfile.compact, _effect.base);
    if (fold) {
      _flow.seed(ScreenProfile.large, NovelFlow.paged);
      _pages.seed(ScreenProfile.large, 2);
      _effect.seed(ScreenProfile.large, PageTurnEffect.flip);
    } else {
      _flow.seed(ScreenProfile.large, _flow.base);
      _pages.seed(ScreenProfile.large, _pages.base);
      _effect.seed(ScreenProfile.large, _effect.base);
    }
    _savePer();
  }

  void _savePer() {
    final p = _prefs;
    if (p == null) return;
    for (final v in [_flow, _effect, _pages]) {
      v.savePer(p);
    }
  }

  SharedPreferences? _prefs;

  /// 오른쪽 → 왼쪽으로 넘기는 책 (세로쓰기 · 일본 소설처럼). 펼침에선 오른쪽 면이 먼저.
  bool rtl = false;

  Future<void> load() async {
    await ScreenProfiles.instance.load();
    _p = await SharedPreferences.getInstance();
    _prefs = _p;
    fontSize = (_p.getDouble('novel.fontSize') ?? 18).clamp(14, 32);
    lineHeight = (_p.getDouble('novel.lineHeight') ?? 1.7).clamp(1.2, 2.4);
    sidePadding = (_p.getDouble('novel.sidePadding') ?? 20).clamp(8, 64);
    paragraphGap = (_p.getDouble('novel.paragraphGap') ?? 0.6).clamp(0, 1.5);
    verticalPadding =
        (_p.getDouble('novel.verticalPadding') ?? 24).clamp(8, 64);
    fitToScreen = _p.getBool('novel.fitToScreen') ?? true;
    theme = NovelTheme.values[
        (_p.getInt('novel.theme') ?? 0).clamp(0, NovelTheme.values.length - 1)];
    // 예전 키 = 하나로 쓰는 값(base), 화면별 값은 따로
    _flow.base = NovelFlow.values[
        (_p.getInt('novel.flow') ?? 0).clamp(0, NovelFlow.values.length - 1)];
    _effect.base = PageTurnEffect.parse(_p.getString('novel.pageEffect'));
    _pages.base = (_p.getInt('novel.pagesPerTurn') ?? 1) == 2 ? 2 : 1;
    for (final v in [_flow, _effect, _pages]) {
      v.loadPer(_p);
    }
    rtl = _p.getBool('novel.rtl') ?? false;
  }

  void update(void Function(NovelSettings s) change) {
    change(this);
    fontSize = fontSize.clamp(14, 32);
    lineHeight = lineHeight.clamp(1.2, 2.4);
    sidePadding = sidePadding.clamp(8, 64);
    paragraphGap = paragraphGap.clamp(0, 1.5);
    verticalPadding = verticalPadding.clamp(8, 64);
    _p.setDouble('novel.fontSize', fontSize);
    _p.setDouble('novel.lineHeight', lineHeight);
    _p.setDouble('novel.sidePadding', sidePadding);
    _p.setDouble('novel.paragraphGap', paragraphGap);
    _p.setDouble('novel.verticalPadding', verticalPadding);
    _p.setBool('novel.fitToScreen', fitToScreen);
    _p.setInt('novel.theme', theme.index);
    // 예전 키에는 하나로 쓰는 값을 그대로 (화면별 값은 따로 저장 → 서로 덮어쓰지 않아요)
    _p.setInt('novel.flow', _flow.base.index);
    _p.setString('novel.pageEffect', _effect.base.name);
    _p.setInt('novel.pagesPerTurn', _pages.base);
    _savePer();
    _p.setBool('novel.rtl', rtl);
    notifyListeners();
  }

  /// 줄 높이를 '글자 크기 × 줄 간격'으로 딱 고정 (글꼴 · 대체 글꼴 · 이모지가 섞여도 같은 줄 높이).
  /// 쪽을 나눌 때와 화면에 그릴 때 똑같이 써서 줄이 어긋나 반쯤 잘리지 않게 해요.
  static StrutStyle strutFor(TextStyle s) => StrutStyle(
        fontSize: s.fontSize,
        height: s.height,
        forceStrutHeight: true,
      );

  /// 본문 글자 모양. inherit: false — 화면에 그릴 때와 쪽을 나눌 때(TextPainter)
  /// 똑같은 모양으로 재야 줄 높이가 어긋나지 않아요 (화면의 기본 글자 모양이 섞이지 않게).
  TextStyle textStyle() => TextStyle(
        inherit: false,
        fontSize: fontSize,
        height: lineHeight,
        color: theme.text,
        letterSpacing: 0.1,
      );

  // ----- 읽던 곳 (파일 경로 또는 웹 주소별) -----
  NovelPosition position(String key) =>
      NovelPosition.parse(_p.getString('novel.pos.$key'));

  void savePosition(String key, NovelPosition pos) =>
      _p.setString('novel.pos.$key', pos.toString());
}

/// 펼침(양쪽 두 면)으로 보일 만큼 넓은 화면인지: 좌우 페이지 + 2장씩 넘기기이고,
/// - 가로가 [novelSpreadMinWidth] 이상이며 가로 ≥ 세로 × 0.85 (태블릿 가로 · PC 창 ·
///   갤럭시 Z 폴드처럼 거의 정사각형인 안쪽 화면을 세워 들어도), 또는
/// - 화면 가운데에 세로 접힘선 · 힌지가 있으면(폴더블을 펼친 상태) 가로 600 이상에서
/// 아니면 한 쪽씩 (폰 · 태블릿 세로).
const double novelSpreadMinWidth = 700;
const double novelSpreadMinAspect = 0.85;

bool useNovelSpread({
  required NovelFlow flow,
  required bool twoPage,
  required double width,
  required double height,
  bool verticalHinge = false,
}) {
  if (flow != NovelFlow.paged || !twoPage) return false;
  if (verticalHinge && width >= 600) return true;
  return width >= novelSpreadMinWidth && width >= height * novelSpreadMinAspect;
}

/// 화면의 세로 접힘선 · 힌지 (폴더블을 펼쳤을 때 가운데 세로선). 없으면 null.
/// 돌려주는 값은 그 너비(물리적 틈, 접힘선만 있으면 0).
double? verticalHingeWidth(List<DisplayFeature> features, Size screen) {
  for (final f in features) {
    if (f.type != DisplayFeatureType.fold &&
        f.type != DisplayFeatureType.hinge) {
      continue;
    }
    final b = f.bounds;
    // 세로로 길게(화면 높이 대부분) 지나가는 선
    if (b.height >= screen.height * 0.8 && b.width <= screen.width * 0.2) {
      return b.width;
    }
  }
  return null;
}

/// 소설 쪽(한 면)의 글 상자 여백 계산. [safe]는 시스템이 가린 곳(상태바 · 내비게이션 바 ·
/// 독 · 노치). [fit]이 켜져 있으면 그만큼 비켜서 글이 가려지거나 잘리지 않게 해요.
/// [pageNumber]는 아래쪽 쪽 번호 자리.
({double top, double bottom, double left, double right, double numberBottom})
    novelPageInsets({
  required EdgeInsets safe,
  required bool fit,
  required double vertical,
  required double side,
  double pageNumber = 22,
}) {
  final s = fit ? safe : EdgeInsets.zero;
  return (
    top: s.top + vertical,
    bottom: s.bottom + vertical + pageNumber,
    left: s.left + side,
    right: s.right + side,
    numberBottom: s.bottom + 8,
  );
}

/// 쪽을 나눌 때 남겨 둘 여유: 줄 높이를 소수점까지 더하며 생기는 반올림 오차 ·
/// 글꼴마다 다른 줄 위아래 여백 때문에 마지막 줄이 1~2px 넘치지 않게.
/// 자동 맞춤이 켜져 있으면 줄 높이의 1/4(최소 4px), 꺼져 있으면 2px.
double novelFitReserve({required bool fit, required double lineHeightPx}) =>
    fit ? (lineHeightPx * 0.25).clamp(4.0, 16.0) : 2.0;
