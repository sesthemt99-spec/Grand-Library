/// 화면 탭 영역(터치존)과 동작.
///
/// 화면을 다섯 칸으로 나눠요:
/// ┌──────┬──────────┬──────┐
/// │      │   위쪽    │      │
/// │ 왼쪽 ├──────────┤ 오른쪽│
/// │      │   가운데   │      │
/// │      ├──────────┤      │
/// │      │   아래쪽   │      │
/// └──────┴──────────┴──────┘
/// 왼쪽/오른쪽은 가로 30%, 위쪽/아래쪽은 가운데 칸의 세로 30%.
library;

enum TapZone {
  left('왼쪽'),
  right('오른쪽'),
  top('위쪽'),
  bottom('아래쪽'),
  center('가운데');

  final String label;
  const TapZone(this.label);
}

enum TapAction {
  none('아무것도 안 함'),
  nextPage('다음 쪽 (앞장)'),
  prevPage('이전 쪽 (뒷장)'),
  screenDown('한 화면 아래로'),
  screenUp('한 화면 위로'),
  toggleMenu('메뉴 보이기/숨기기');

  final String label;
  const TapAction(this.label);
}

/// 기본 배치: 양옆 = 이전/다음 쪽, 위/아래 = 한 화면 위/아래, 가운데 = 메뉴
const defaultTapZones = <TapZone, TapAction>{
  TapZone.left: TapAction.prevPage,
  TapZone.right: TapAction.nextPage,
  TapZone.top: TapAction.screenUp,
  TapZone.bottom: TapAction.screenDown,
  TapZone.center: TapAction.toggleMenu,
};

/// 화면 안 위치(0~1 비율)가 어느 칸인지
TapZone tapZoneAt(double fx, double fy,
    {double side = 0.3, double band = 0.3}) {
  if (fx < side) return TapZone.left;
  if (fx > 1 - side) return TapZone.right;
  if (fy < band) return TapZone.top;
  if (fy > 1 - band) return TapZone.bottom;
  return TapZone.center;
}

/// 칸에 정해 둔 동작. [swapForRtl]이면 오→왼 읽기에서 왼쪽/오른쪽 동작을 맞바꿔요
/// (일본 만화처럼 왼쪽을 눌러야 다음 쪽).
TapAction tapActionFor(
  Map<TapZone, TapAction> zones,
  TapZone zone, {
  bool rtl = false,
  bool swapForRtl = true,
}) {
  var z = zone;
  if (rtl && swapForRtl) {
    if (zone == TapZone.left) z = TapZone.right;
    if (zone == TapZone.right) z = TapZone.left;
  }
  return zones[z] ?? defaultTapZones[z] ?? TapAction.none;
}

String encodeTapZones(Map<TapZone, TapAction> m) =>
    [for (final e in m.entries) '${e.key.name}:${e.value.name}'].join(',');

Map<TapZone, TapAction> decodeTapZones(String? s) {
  final m = Map<TapZone, TapAction>.of(defaultTapZones);
  if (s == null || s.isEmpty) return m;
  for (final part in s.split(',')) {
    final kv = part.split(':');
    if (kv.length != 2) continue;
    final z = TapZone.values.where((z) => z.name == kv[0]).firstOrNull;
    final a = TapAction.values.where((a) => a.name == kv[1]).firstOrNull;
    if (z != null && a != null) m[z] = a;
  }
  return m;
}
