import 'dart:async';
import 'dart:convert';
import 'dart:ui' show DisplayFeature, DisplayFeatureType;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../novel/novel_settings.dart';
import 'reader_settings.dart';

/// 화면 형태별 글자 · 여백 프리셋.
///
/// 지금 화면을 [DisplayProfile]로 나누고, 화면마다 글자 크기 · 줄 간격 · 좌우/위아래 여백을
/// 따로 저장해요. 회전하거나 폴더블을 접고 펴면 잠깐(디바운스) 기다렸다가 새 화면의
/// 프리셋을 소설 리더 설정([NovelSettings])에 적용하고, 그 화면에서 글자 크기나 여백을
/// 바꾸면 그 화면 프리셋으로 저장해요 (다음에 같은 화면으로 오면 그대로).
enum DisplayProfile {
  /// 좁은 세로 화면 (폴더블 커버 · 일반 폰 세로)
  cover('커버 · 폰 세로', '좁은 세로 화면 (폴더블 접힘 · 일반 폰)'),

  /// 폰 가로 (좁은 높이) — 폴백
  phoneLandscape('폰 가로', '높이가 낮은 가로 화면'),

  /// 폴더블 펼친 화면 · 정사각에 가까운 중대형 화면
  unfolded('펼친 화면', '폴더블 펼침 · 정사각에 가까운 큰 화면'),

  /// 태블릿 세로
  tabletPortrait('태블릿 세로', '큰 화면 세로'),

  /// 태블릿 가로
  tabletLandscape('태블릿 가로', '큰 화면 가로');

  final String label;
  final String description;
  const DisplayProfile(this.label, this.description);

  static DisplayProfile? parse(String? s) =>
      DisplayProfile.values.where((e) => e.name == s).firstOrNull;
}

/// 큰 화면 기준 (짧은 변 dp). Material 의 '중간 폭' 경계와 같아요.
const double kLargeShortestSide = 600;

/// 정사각에 가까운 큰 화면 (긴 변 / 짧은 변) — 폴더블 펼침은 약 1.1
const double kNearSquareAspect = 1.3;

/// 지금 화면을 프로필로 나눠요.
/// - 접힘선(fold · hinge)이 보이면 펼친 화면
/// - 짧은 변 < 600dp: 세로면 커버, 가로면 폰 가로
/// - 큰 화면이 정사각에 가까우면(≤ 1.3) 펼친 화면, 아니면 태블릿 세로/가로
DisplayProfile classifyDisplay(Size size,
    [List<DisplayFeature> features = const []]) {
  if (size.isEmpty) return DisplayProfile.cover;
  final shortest = size.shortestSide, longest = size.longestSide;
  final landscape = size.width > size.height;
  final hinge = features.any((f) =>
      f.type == DisplayFeatureType.fold || f.type == DisplayFeatureType.hinge);
  if (hinge && shortest >= 480) return DisplayProfile.unfolded;
  if (shortest < kLargeShortestSide) {
    return landscape ? DisplayProfile.phoneLandscape : DisplayProfile.cover;
  }
  if (longest / shortest <= kNearSquareAspect) return DisplayProfile.unfolded;
  return landscape
      ? DisplayProfile.tabletLandscape
      : DisplayProfile.tabletPortrait;
}

/// 한 화면의 글자 · 여백 값 (소설 리더 설정과 같은 단위)
@immutable
class TypographyPreset {
  /// 본문 글자 크기 (논리 px ≈ sp, 14 ~ 32)
  final double fontSize;

  /// 줄 간격 (글자 크기 배수, 1.2 ~ 2.4)
  final double lineHeight;

  /// 좌우 여백 (8 ~ 64)
  final double horizontalMargin;

  /// 위아래 여백 (8 ~ 64, 상태바 · 내비게이션 바와 별도)
  final double verticalMargin;

  /// 이 화면이 되면 자동으로 적용 · 바꾼 값을 이 화면에 저장 (끄면 공통 설정 그대로)
  final bool autoApply;

  /// 화면 밝기(어둡게) · 블루라이트(색온도) 필터도 이 화면 값으로 (기본 끔 = 공통 필터 그대로)
  final bool filters;

  /// 어둡게 (0 = 끔 ~ 0.6) — 화면 밝기를 낮춘 효과
  final double dimming;

  /// 블루라이트 줄이기 · 색온도 (0 = 끔 ~ 1)
  final double warmth;

  const TypographyPreset({
    required this.fontSize,
    required this.lineHeight,
    required this.horizontalMargin,
    required this.verticalMargin,
    this.autoApply = true,
    this.filters = false,
    this.dimming = 0,
    this.warmth = 0,
  });

  /// 기본 글자 크기(18) 대비 배율
  static const double baseFontSize = 18;
  double get fontScale => fontSize / baseFontSize;

  TypographyPreset copyWith({
    double? fontSize,
    double? lineHeight,
    double? horizontalMargin,
    double? verticalMargin,
    bool? autoApply,
    bool? filters,
    double? dimming,
    double? warmth,
  }) =>
      TypographyPreset(
        fontSize: fontSize ?? this.fontSize,
        lineHeight: lineHeight ?? this.lineHeight,
        horizontalMargin: horizontalMargin ?? this.horizontalMargin,
        verticalMargin: verticalMargin ?? this.verticalMargin,
        autoApply: autoApply ?? this.autoApply,
        filters: filters ?? this.filters,
        dimming: dimming ?? this.dimming,
        warmth: warmth ?? this.warmth,
      ).clamped();

  TypographyPreset clamped() => TypographyPreset(
        fontSize: _round(fontSize.clamp(14, 32).toDouble(), 1),
        lineHeight: _round(lineHeight.clamp(1.2, 2.4).toDouble(), 100),
        horizontalMargin: _round(horizontalMargin.clamp(8, 64).toDouble(), 1),
        verticalMargin: _round(verticalMargin.clamp(8, 64).toDouble(), 1),
        autoApply: autoApply,
        filters: filters,
        dimming: _round(dimming.clamp(0, 0.6).toDouble(), 100),
        warmth: _round(warmth.clamp(0, 1).toDouble(), 100),
      );

  static double _round(double v, int k) => (v * k).roundToDouble() / k;

  /// 값만 같은지 (autoApply 제외)
  bool sameValues(TypographyPreset o) =>
      fontSize == o.fontSize &&
      lineHeight == o.lineHeight &&
      horizontalMargin == o.horizontalMargin &&
      verticalMargin == o.verticalMargin;

  /// 필터 값만 같은지
  bool sameFilters(TypographyPreset o) =>
      dimming == o.dimming && warmth == o.warmth;

  Map<String, dynamic> toJson() => {
        'fontSize': fontSize,
        'fontScale': double.parse(fontScale.toStringAsFixed(3)),
        'lineHeight': lineHeight,
        'horizontalMargin': horizontalMargin,
        'verticalMargin': verticalMargin,
        'autoApply': autoApply,
        // v1.19: 화면별 밝기 · 색온도 (예전 백업엔 없어도 기본값으로)
        'filters': filters,
        'dimming': dimming,
        'warmth': warmth,
      };

  /// 빠지거나 이상한 값은 [fallback]으로, 범위를 벗어나면 맞춰요.
  /// fontSize 가 없고 fontScale 만 있으면 배율로 계산해요.
  static TypographyPreset fromJson(Object? j, TypographyPreset fallback) {
    if (j is! Map) return fallback;
    double? numOf(String k) {
      final v = j[k];
      return v is num && v.isFinite ? v.toDouble() : null;
    }

    final scale = numOf('fontScale');
    return TypographyPreset(
      fontSize: numOf('fontSize') ??
          (scale != null ? scale * baseFontSize : fallback.fontSize),
      lineHeight: numOf('lineHeight') ?? fallback.lineHeight,
      horizontalMargin: numOf('horizontalMargin') ?? fallback.horizontalMargin,
      verticalMargin: numOf('verticalMargin') ?? fallback.verticalMargin,
      autoApply:
          j['autoApply'] is bool ? j['autoApply'] as bool : fallback.autoApply,
      filters: j['filters'] is bool ? j['filters'] as bool : fallback.filters,
      dimming: numOf('dimming') ?? fallback.dimming,
      warmth: numOf('warmth') ?? fallback.warmth,
    ).clamped();
  }

  @override
  bool operator ==(Object other) =>
      other is TypographyPreset &&
      sameValues(other) &&
      autoApply == other.autoApply &&
      filters == other.filters &&
      sameFilters(other);

  @override
  int get hashCode => Object.hash(fontSize, lineHeight, horizontalMargin,
      verticalMargin, autoApply, filters, dimming, warmth);

  @override
  String toString() =>
      'TypographyPreset($fontSize, x$lineHeight, h$horizontalMargin, v$verticalMargin, auto: $autoApply, filters: $filters $dimming/$warmth)';
}

/// 화면별 기본 프리셋 (실사용 기준)
/// - 커버(좁은 세로 ~360-420dp): 한 줄에 글자가 충분히 들어가게 조금 작은 글자 · 촘촘한 여백
/// - 폰 가로: 높이가 낮아 위아래는 줄이고 좌우를 넓혀 줄 길이를 줄여요
/// - 펼친 화면 · 태블릿: 읽기 편한 큰 글자와 넉넉한 여백 (줄이 너무 길지 않게)
const Map<DisplayProfile, TypographyPreset> defaultTypographyPresets = {
  DisplayProfile.cover: TypographyPreset(
      fontSize: 17, lineHeight: 1.65, horizontalMargin: 16, verticalMargin: 16),
  DisplayProfile.phoneLandscape: TypographyPreset(
      fontSize: 18, lineHeight: 1.6, horizontalMargin: 40, verticalMargin: 10),
  DisplayProfile.unfolded: TypographyPreset(
      fontSize: 19, lineHeight: 1.75, horizontalMargin: 32, verticalMargin: 24),
  DisplayProfile.tabletPortrait: TypographyPreset(
      fontSize: 20, lineHeight: 1.8, horizontalMargin: 48, verticalMargin: 32),
  DisplayProfile.tabletLandscape: TypographyPreset(
      fontSize: 20, lineHeight: 1.75, horizontalMargin: 56, verticalMargin: 28),
};

class DisplayPresets extends ChangeNotifier {
  DisplayPresets._();
  static final DisplayPresets instance = DisplayPresets._();

  static const storeKey = 'display.typographyPresets';

  /// 회전 · 접기/펴기 중 크기가 몇 번 바뀌어도 마지막 상태만 적용
  static Duration debounce = const Duration(milliseconds: 250);

  SharedPreferences? _p;
  final Map<DisplayProfile, TypographyPreset> _presets = {};

  /// 저장된(사용자가 정했거나 처음 적용한) 프로필 — 예전 설정 이어받기용
  final Set<DisplayProfile> _stored = {};

  /// 예전 버전에서 소설 글자 크기 등을 바꿔 쓰던 기기 → 처음 본 화면은 그 값을 이어받아요
  bool _legacy = false;

  /// 지금 화면 (아직 모르면 null)
  DisplayProfile? active;
  Timer? _timer;
  DisplayProfile? _pending;
  bool _applying = false;
  bool _listening = false;

  NovelSettings get _novel => NovelSettings.instance;
  ReaderSettings get _reader => ReaderSettings.instance;

  TypographyPreset presetFor(DisplayProfile p) =>
      _presets[p] ?? defaultTypographyPresets[p]!;

  TypographyPreset? get activePreset =>
      active == null ? null : presetFor(active!);

  bool isCustomized(DisplayProfile p) =>
      _presets[p] != null && _presets[p] != defaultTypographyPresets[p];

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    _presets.clear();
    _stored.clear();
    _timer?.cancel();
    _pending = null;
    active = null;
    final raw = _p!.getString(storeKey);
    _readJson(raw == null ? null : _decode(raw));
    _legacy = raw == null &&
        (_p!.containsKey('novel.fontSize') ||
            _p!.containsKey('novel.sidePadding'));
    if (!_listening) {
      _novel.addListener(_onNovelChanged);
      _reader.addListener(_onReaderChanged);
      _listening = true;
    }
  }

  static Object? _decode(String s) {
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  void _readJson(Object? j) {
    if (j is! Map) return;
    for (final p in DisplayProfile.values) {
      if (j.containsKey(p.name)) {
        _presets[p] =
            TypographyPreset.fromJson(j[p.name], defaultTypographyPresets[p]!);
        _stored.add(p);
      }
    }
  }

  /// 백업용 (화면별 프리셋 전부)
  Map<String, dynamic> toJson() => {
        for (final p in DisplayProfile.values) p.name: presetFor(p).toJson(),
      };

  /// 백업에서 복원 (있는 화면만). 지금 화면에 자동 적용이면 바로 반영.
  int importJson(Object? j) {
    if (j is! Map) return 0;
    var n = 0;
    for (final p in DisplayProfile.values) {
      if (!j.containsKey(p.name)) continue;
      _presets[p] =
          TypographyPreset.fromJson(j[p.name], defaultTypographyPresets[p]!);
      _stored.add(p);
      n++;
    }
    if (n > 0) {
      _legacy = false;
      _save();
      _applyActive();
      notifyListeners();
    }
    return n;
  }

  void _save() => _p?.setString(
      storeKey,
      jsonEncode(toJson()
        ..removeWhere((k, _) => !_stored.contains(DisplayProfile.parse(k)))));

  void setPreset(DisplayProfile p, TypographyPreset v) {
    _presets[p] = v.clamped();
    _stored.add(p);
    _save();
    if (p == active) _applyActive();
    notifyListeners();
  }

  void update(
          DisplayProfile p, TypographyPreset Function(TypographyPreset) f) =>
      setPreset(p, f(presetFor(p)));

  /// 기본값으로 (자동 적용도 켬)
  void reset(DisplayProfile p) => setPreset(p, defaultTypographyPresets[p]!);

  void resetAll() {
    for (final p in DisplayProfile.values) {
      _presets[p] = defaultTypographyPresets[p]!;
      _stored.add(p);
    }
    _save();
    _applyActive();
    notifyListeners();
  }

  /// 화면 크기 · 접힘선을 알려 주세요 (빌드 중에 불러도 돼요).
  /// 처음 한 번은 다음 프레임에 바로, 그 뒤 바뀜은 [debounce] 뒤 마지막 상태로 적용.
  void observe(Size size, [List<DisplayFeature> features = const []]) {
    if (size.isEmpty) return;
    final p = classifyDisplay(size, features);
    if (p == (_pending ?? active)) {
      // 바뀌었다가 다시 원래대로 돌아왔으면 예약 취소
      if (_pending != null && p == active) {
        _timer?.cancel();
        _pending = null;
      }
      return;
    }
    _pending = p;
    _timer?.cancel();
    if (active == null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _commit());
      SchedulerBinding.instance.scheduleFrame();
    } else {
      _timer = Timer(debounce, _commit);
    }
  }

  void _commit() {
    final p = _pending;
    _pending = null;
    _timer = null;
    if (p == null || p == active) return;
    active = p;
    if (_legacy && !_stored.contains(p)) {
      // 업데이트 전 쓰던 글자 · 여백은 처음 본 화면에 그대로 이어서
      _legacy = false;
      _presets[p] = _fromNovel(presetFor(p));
      _stored.add(p);
      _save();
    }
    _applyActive();
    notifyListeners();
  }

  TypographyPreset _fromNovel(TypographyPreset base) => base.copyWith(
        fontSize: _novel.fontSize,
        lineHeight: _novel.lineHeight,
        horizontalMargin: _novel.sidePadding,
        verticalMargin: _novel.verticalPadding,
      );

  /// 지금 화면 프리셋을 소설 리더 설정(과, 켜 두었으면 밝기 · 색온도 필터)에 (자동 적용일 때만)
  void _applyActive() {
    final pr = activePreset;
    if (pr == null || !pr.autoApply) return;
    _applying = true;
    try {
      if (!_fromNovel(pr).sameValues(pr)) {
        _novel.update((s) => s
          ..fontSize = pr.fontSize
          ..lineHeight = pr.lineHeight
          ..sidePadding = pr.horizontalMargin
          ..verticalPadding = pr.verticalMargin);
      }
      if (pr.filters && _reader.isLoaded && !_fromReader(pr).sameFilters(pr)) {
        _reader.update((s) => s
          ..nightFilter = pr.dimming
          ..warmth = pr.warmth);
      }
    } finally {
      _applying = false;
    }
  }

  TypographyPreset _fromReader(TypographyPreset base) =>
      base.copyWith(dimming: _reader.nightFilter, warmth: _reader.warmth);

  /// 화면별 필터를 켠 화면에서 어둡게 · 색온도를 바꾸면 그 화면 프리셋에 저장
  void _onReaderChanged() {
    if (_applying) return;
    final p = active, pr = activePreset;
    if (p == null || pr == null || !pr.autoApply || !pr.filters) return;
    final now = _fromReader(pr);
    if (now.sameFilters(pr)) return;
    _presets[p] = now;
    _stored.add(p);
    _save();
    notifyListeners();
  }

  /// 이 화면에서 밝기 · 색온도도 따로 쓰기 켜기/끄기. 켤 때는 지금 필터 값으로 시작해요.
  void setFilters(DisplayProfile p, bool on) {
    final cur = presetFor(p);
    setPreset(
        p,
        on && _reader.isLoaded
            ? _fromReader(cur).copyWith(filters: true)
            : cur.copyWith(filters: on));
  }

  /// 사용자가 리더 · 설정에서 글자 크기 · 여백을 바꾸면 지금 화면 프리셋으로 저장
  void _onNovelChanged() {
    if (_applying) return;
    final p = active, pr = activePreset;
    if (p == null || pr == null || !pr.autoApply) return;
    final now = _fromNovel(pr);
    if (now.sameValues(pr)) return;
    _presets[p] = now;
    _stored.add(p);
    _save();
    notifyListeners();
  }

  @visibleForTesting
  void debugReset() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
    active = null;
    _presets.clear();
    _stored.clear();
    _legacy = false;
  }
}

/// 앱 전체에서 화면 형태를 지켜보는 위젯 (MaterialApp.builder 에 끼워요).
/// 회전 · 접기/펴기 · 창 크기 변화로 MediaQuery 가 바뀌면 [DisplayPresets.observe].
class DisplayProfileObserver extends StatelessWidget {
  final Widget child;
  const DisplayProfileObserver({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    DisplayPresets.instance.observe(
        MediaQuery.sizeOf(context), MediaQuery.displayFeaturesOf(context));
    return child;
  }
}
