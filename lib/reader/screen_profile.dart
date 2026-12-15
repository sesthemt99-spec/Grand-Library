import 'dart:ui' show DisplayFeature, DisplayFeatureType;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 화면 종류 (폴더블: 전면 화면 · 펼친 화면)
enum ScreenProfile {
  compact('전면 화면 (접힘)', '폰 · 접은 폴더블'),
  large('펼친 화면 (대화면)', '펼친 폴더블 · 태블릿');

  final String label;
  final String hint;
  const ScreenProfile(this.label, this.hint);

  static ScreenProfile? parse(String? s) =>
      values.where((e) => e.name == s).firstOrNull;
}

/// 화면 짧은 변이 600dp 이상이면 대화면 (안드로이드 '중간 너비' 기준과 같아요).
/// 갤럭시 Z 폴드 전면 ≈ 411dp → 전면, 안쪽 ≈ 750dp 이상 → 펼친 화면.
const double largeScreenMinShortestSide = 600;

ScreenProfile profileForSize(Size size) =>
    size.shortestSide >= largeScreenMinShortestSide
        ? ScreenProfile.large
        : ScreenProfile.compact;

bool _hasFold(List<DisplayFeature> features) => features.any((f) =>
    f.type == DisplayFeatureType.fold || f.type == DisplayFeatureType.hinge);

/// 폴더블 화면별 보기 설정 관리.
///
/// - 지금 화면([active])은 뷰어 · 설정 화면이 그릴 때마다 [observe]로 알려 줘요.
/// - 두 종류 화면을 모두 봤거나(접고 펼침) 접힘선 · 힌지를 보면 폴더블로 보고,
///   그때부터 화면별 값을 따로 써요([perScreen]). 보통 폰 · 태블릿은 예전처럼 하나의 설정.
/// - 설정 > 읽기 · 뷰어에서 직접 켜고 끌 수도 있어요.
/// - 처음 폴더블로 알아챌 때 각 설정이 화면별 처음 값을 채워요([addSeeder]):
///   전면은 1장씩, 펼친 화면은 2단 펼침 + 책장 넘기기 (접힘선을 실제로 봤을 때만).
class ScreenProfiles {
  ScreenProfiles._();
  static final ScreenProfiles instance = ScreenProfiles._();

  SharedPreferences? _p;
  ScreenProfile active = ScreenProfile.compact;
  final Set<ScreenProfile> _seen = {};
  bool _foldSeen = false;
  bool _squareLarge = false; // 거의 정사각형인 큰 화면을 봄 (폴드 안쪽 화면 모양)
  bool _seeded = false;
  bool? _manual; // 사용자가 직접 켬/끔 (null = 자동)

  final List<void Function({required bool fold})> _seeders = [];
  final List<VoidCallback> _onChange = [];

  /// 각 설정이 '화면별 처음 값 채우기'를 등록해요
  void addSeeder(void Function({required bool fold}) seed) =>
      _seeders.add(seed);

  /// 화면별 켜기/끄기 등 바뀌었을 때 알림 (설정 화면 새로 그리기)
  void addListener(VoidCallback f) => _onChange.add(f);
  void removeListener(VoidCallback f) => _onChange.remove(f);

  Future<void> load() async {
    final p = _p = await SharedPreferences.getInstance();
    _seen
      ..clear()
      ..addAll([
        for (final s in ScreenProfile.values)
          if (p.getBool('screen.seen.${s.name}') ?? false) s
      ]);
    _foldSeen = p.getBool('screen.foldSeen') ?? false;
    _squareLarge = p.getBool('screen.squareLarge') ?? false;
    _seeded = p.getBool('screen.seeded') ?? false;
    _manual = p.getBool('screen.perScreen');
    active = ScreenProfile.compact;
  }

  /// 폴더블로 보이는지 (두 화면을 모두 봤거나 접힘선 · 힌지를 봄)
  bool get foldable => _foldSeen || _seen.length == ScreenProfile.values.length;

  /// 화면별로 설정을 따로 쓰는지
  bool get perScreen => _manual ?? foldable;
  bool get manual => _manual != null;

  /// 지금 화면 알려 주기 (그리는 중에 불러도 돼요: 알림 없이 값만 바꿔요)
  void observe(Size size, [List<DisplayFeature> features = const []]) {
    if (size.isEmpty) return;
    active = profileForSize(size);
    var changed = false;
    if (_seen.add(active)) {
      _p?.setBool('screen.seen.${active.name}', true);
      changed = true;
    }
    final ratio = size.width / size.height;
    if (active == ScreenProfile.large &&
        !_squareLarge &&
        ratio >= 0.8 &&
        ratio <= 1.25) {
      _squareLarge = true;
      _p?.setBool('screen.squareLarge', true);
      changed = true;
    }
    if (!_foldSeen && _hasFold(features)) {
      _foldSeen = true;
      _p?.setBool('screen.foldSeen', true);
      changed = true;
    }
    if (changed && perScreen) _seed();
  }

  /// 화면별 설정 직접 켜기/끄기 (null = 자동)
  void setPerScreen(bool? on) {
    _manual = on;
    if (on == null) {
      _p?.remove('screen.perScreen');
    } else {
      _p?.setBool('screen.perScreen', on);
    }
    if (perScreen) _seed();
    for (final f in List.of(_onChange)) {
      f();
    }
  }

  void _seed() {
    if (_seeded) return;
    _seeded = true;
    _p?.setBool('screen.seeded', true);
    // 펼친 화면 처음 값(2단 펼침 + 책장 넘기기)은 진짜 폴더블로 보일 때만:
    // 접힘선 · 힌지를 봤거나, 두 화면을 봤고 큰 화면이 폴드 안쪽처럼 거의 정사각형일 때.
    // (태블릿 화면 분할로 작은 창을 본 것뿐이면 큰 화면은 지금 값 그대로)
    final fold = _foldSeen ||
        (_seen.length == ScreenProfile.values.length && _squareLarge);
    for (final s in _seeders) {
      s(fold: fold);
    }
  }
}

/// 화면별로 따로 쓰는 설정 값 하나. 화면별이 꺼져 있으면 [base] 하나만 써요.
/// 저장: 예전 키(base)는 그대로, 화면별 값은 '키.compact' · '키.large' (문자열).
class Profiled<T> {
  final String key;
  final String Function(T) encode;
  final T? Function(String) decode;
  T base;
  final Map<ScreenProfile, T> per = {};

  Profiled(this.key, this.base, {required this.encode, required this.decode});

  ScreenProfiles get _sp => ScreenProfiles.instance;

  T get value => _sp.perScreen ? (per[_sp.active] ?? base) : base;
  set value(T v) {
    if (_sp.perScreen) {
      per[_sp.active] = v;
    } else {
      base = v;
    }
  }

  /// 특정 화면의 값 (설정 화면 · 테스트용)
  T valueFor(ScreenProfile p) => per[p] ?? base;

  /// 아직 화면별 값이 없으면 채우기
  void seed(ScreenProfile p, T v) => per.putIfAbsent(p, () => v);

  void loadPer(SharedPreferences prefs) {
    per.clear();
    for (final p in ScreenProfile.values) {
      final s = prefs.getString('$key.${p.name}');
      final v = s == null ? null : decode(s);
      if (v != null) per[p] = v;
    }
  }

  void savePer(SharedPreferences prefs) {
    for (final e in per.entries) {
      prefs.setString('$key.${e.key.name}', encode(e.value));
    }
  }
}
