import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gap_compress.dart';
import 'page_turn.dart';
import 'screen_profile.dart';
import 'spread.dart';
import 'tap_zones.dart';
import 'volume_keys.dart';

/// 자동 넘기기 방향: 앞장(다음 쪽) / 뒷장(이전 쪽)
enum AutoTurnDirection { forward, backward }

/// 자동 넘기기 간격 프리셋 (초)
const autoTurnPresets = <int>[2, 3, 5, 8, 10, 15, 20, 30, 60];

/// 자동 넘기기에서 다음에 갈 쪽. null이면 멈춤.
/// - 앞장: 마지막 쪽에 닿으면 반복이면 첫 쪽으로, 아니면 멈춤
/// - 뒷장: 첫 쪽에 닿으면 반복이면 마지막 쪽으로, 아니면 멈춤
int? nextAutoTurnPage({
  required int current,
  required int count,
  required AutoTurnDirection direction,
  required bool loop,
}) {
  if (count <= 1) return null;
  if (direction == AutoTurnDirection.forward) {
    if (current < count - 1) return current + 1;
    return loop ? 0 : null;
  }
  if (current > 0) return current - 1;
  return loop ? count - 1 : null;
}

/// 페이지를 넘기는 방식
enum ReadMode { paged, vertical }

/// 페이지 모드에서 넘기는 방향
enum ReadDirection { ltr, rtl }

/// 읽기 보조 기능 설정 (모든 화면이 공유).
/// 기존 AppStore와 저장 키가 겹치지 않도록 'reader.' 접두사를 씁니다.
class ReaderSettings extends ChangeNotifier {
  ReaderSettings._() {
    ScreenProfiles.instance.addSeeder(_seedProfiles);
  }
  static final ReaderSettings instance = ReaderSettings._();

  late SharedPreferences _p;

  // ----- 이미지 뷰어 -----
  ReadMode mode = ReadMode.paged;
  ReadDirection direction = ReadDirection.ltr;
  bool tapZones = true; // 화면 좌/우 탭으로 넘기기
  bool showPageNumber = true;
  double maxZoom = 4.0;

  // ----- 공통 보조 -----
  bool keepScreenOn = true;
  double nightFilter = 0.0; // 0 = 끔, 최대 0.6
  /// 야간 색온도(블루라이트 줄이기) 0 = 끔 ~ 1 = 가장 따뜻하게
  double warmth = 0.0;
  bool get warmFilter => warmth > 0;
  set warmFilter(bool v) => warmth = v ? (warmth > 0 ? warmth : 0.4) : 0;

  /// 화면 반전 (흰 바탕 ↔ 검은 바탕), 대비 0.5 ~ 1.5
  bool invert = false;
  double contrast = 1.0;

  // ----- 터치존 · 입력 -----
  Map<TapZone, TapAction> tapZoneActions = Map.of(defaultTapZones);
  bool swapZonesForRtl = true; // 오→왼 읽기에서 왼쪽/오른쪽 바꾸기
  bool webTapZones = false; // 웹 뷰어에서도 터치존 (링크·버튼 아닌 곳)
  bool wheelTurnsPages = true; // 페이지 모드에서 마우스 휠로 넘기기

  // ----- 가로 2쪽 보기 -----
  // 폴더블 화면별로 따로 쓰는 값 (전면 화면 · 펼친 화면)
  final _spread = Profiled<SpreadMode>(
      'reader.spreadMode', SpreadMode.landscape,
      encode: (v) => v.name,
      decode: (s) => SpreadMode.values.where((e) => e.name == s).firstOrNull);
  final _effect = Profiled<PageTurnEffect>(
      'reader.pageEffect', PageTurnEffect.slide,
      encode: (v) => v.name,
      decode: (s) => PageTurnEffect.parse(s, fallback: PageTurnEffect.slide));
  SpreadMode get spreadMode => _spread.value;
  set spreadMode(SpreadMode v) => _spread.value = v;
  bool coverAlone = true; // 표지(첫 쪽)는 혼자
  /// 페이지 모드 · 2쪽 보기 넘김 효과
  PageTurnEffect get pageEffect => _effect.value;
  set pageEffect(PageTurnEffect v) => _effect.value = v;

  ({SpreadMode spread, PageTurnEffect effect}) valuesFor(ScreenProfile p) =>
      (spread: _spread.valueFor(p), effect: _effect.valueFor(p));

  /// 폴더블로 처음 알아챘을 때: 전면은 한 쪽씩(2쪽 보기 끔), 펼친 화면은 2쪽 보기
  /// (꺼져 있었으면 가로 · 넓은 화면일 때) + 접힘선을 실제로 봤으면 책장 넘기기
  void _seedProfiles({required bool fold}) {
    _spread.seed(ScreenProfile.compact, SpreadMode.off);
    _effect.seed(ScreenProfile.compact, _effect.base);
    _spread.seed(ScreenProfile.large,
        _spread.base == SpreadMode.off ? SpreadMode.landscape : _spread.base);
    _effect.seed(
        ScreenProfile.large, fold ? PageTurnEffect.flip : _effect.base);
    final p = _prefs;
    if (p != null) {
      _spread.savePer(p);
      _effect.savePer(p);
    }
  }

  SharedPreferences? _prefs;
  double autoScrollSpeed = 60; // px/초 (웹 뷰어 · 세로 모드)

  // ----- 자동 넘기기 (이미지 뷰어) -----
  AutoTurnDirection autoTurnDirection = AutoTurnDirection.forward;
  int autoTurnSeconds = 5;
  bool autoTurnLoop = false; // 끝(처음)에 닿으면 반복할지

  // ----- 웹 뷰어 -----
  /// true: 뒤로가기를 누르면 페이지 기록을 되감지 않고 바로 뷰어를 닫음.
  /// false(기본, v1.16~): 웹뷰 방문 기록으로 한 페이지씩 뒤로, 더 없을 때만 닫기.
  /// (예전 기본값 true가 저장된 키 'reader.backClosesViewer'는 그대로 두고
  ///  새 키를 써서, 업데이트하면 한 번 '한 페이지씩'으로 바뀌어요)
  bool backClosesViewer = false;

  /// 볼륨 키 매핑 (기본: 둘 다 기기 음량 그대로)
  VolumeKeyAction volumeUp = VolumeKeyAction.system;
  VolumeKeyAction volumeDown = VolumeKeyAction.system;
  bool get volumeKeysOn =>
      volumeUp != VolumeKeyAction.system ||
      volumeDown != VolumeKeyAction.system;

  /// 웹툰(세로 스크롤) 컷 사이 여백 압축 (기본 끔)
  GapCompress gapCompress = GapCompress.off;

  /// 넓은 화면(태블릿 가로 · 펼친 화면)에서 서재 · 북마크를 왼쪽 목록 + 오른쪽 뷰어 2단으로
  bool splitView = false;

  // ----- 앱 잠금 -----
  String? _pinHash;
  bool get appLockEnabled => _pinHash != null;

  /// 불러왔는지 (테스트 · 다른 저장소에서 안전하게 쓰려고)
  bool get isLoaded => _prefs != null;

  Future<void> load() async {
    await ScreenProfiles.instance.load();
    _p = await SharedPreferences.getInstance();
    _prefs = _p;
    mode = ReadMode.values[_p.getInt('reader.mode') ?? 0];
    direction = ReadDirection.values[_p.getInt('reader.direction') ?? 0];
    tapZones = _p.getBool('reader.tapZones') ?? true;
    showPageNumber = _p.getBool('reader.showPageNumber') ?? true;
    maxZoom = _p.getDouble('reader.maxZoom') ?? 4.0;
    keepScreenOn = _p.getBool('reader.keepScreenOn') ?? true;
    nightFilter = _p.getDouble('reader.nightFilter') ?? 0.0;
    warmth = _p.getDouble('reader.warmth') ??
        ((_p.getBool('reader.warmFilter') ?? false) ? 0.4 : 0.0);
    invert = _p.getBool('reader.invert') ?? false;
    contrast = (_p.getDouble('reader.contrast') ?? 1.0).clamp(0.5, 1.5);
    tapZoneActions = decodeTapZones(_p.getString('reader.tapZones2'));
    swapZonesForRtl = _p.getBool('reader.swapZonesForRtl') ?? true;
    webTapZones = _p.getBool('reader.webTapZones') ?? false;
    wheelTurnsPages = _p.getBool('reader.wheelTurnsPages') ?? true;
    _spread.base = SpreadMode.values[(_p.getInt('reader.spreadMode') ?? 1)
        .clamp(0, SpreadMode.values.length - 1)];
    _spread.loadPer(_p);
    coverAlone = _p.getBool('reader.coverAlone') ?? true;
    _effect.base = PageTurnEffect.parse(_p.getString('reader.pageEffect'));
    _effect.loadPer(_p);
    autoScrollSpeed = _p.getDouble('reader.autoScrollSpeed') ?? 60;
    autoTurnDirection = AutoTurnDirection.values[
        (_p.getInt('reader.autoTurnDirection') ?? 0)
            .clamp(0, AutoTurnDirection.values.length - 1)];
    autoTurnSeconds = (_p.getInt('reader.autoTurnSeconds') ?? 5).clamp(1, 120);
    autoTurnLoop = _p.getBool('reader.autoTurnLoop') ?? false;
    backClosesViewer = _p.getBool('reader.backClosesViewer2') ?? false;
    volumeUp = VolumeKeyAction.parse(
        _p.getString('reader.volumeUp'), VolumeKeyAction.system);
    volumeDown = VolumeKeyAction.parse(
        _p.getString('reader.volumeDown'), VolumeKeyAction.system);
    gapCompress = GapCompress.parse(_p.getString('reader.gapCompress'));
    splitView = _p.getBool('reader.splitView') ?? false;
    _pinHash = _p.getString('reader.pinHash');
  }

  void update(void Function(ReaderSettings s) change) {
    change(this);
    _p.setInt('reader.mode', mode.index);
    _p.setInt('reader.direction', direction.index);
    _p.setBool('reader.tapZones', tapZones);
    _p.setBool('reader.showPageNumber', showPageNumber);
    _p.setDouble('reader.maxZoom', maxZoom);
    _p.setBool('reader.keepScreenOn', keepScreenOn);
    _p.setDouble('reader.nightFilter', nightFilter);
    _p.setDouble('reader.warmth', warmth);
    _p.setBool('reader.invert', invert);
    _p.setDouble('reader.contrast', contrast);
    _p.setString('reader.tapZones2', encodeTapZones(tapZoneActions));
    _p.setBool('reader.swapZonesForRtl', swapZonesForRtl);
    _p.setBool('reader.webTapZones', webTapZones);
    _p.setBool('reader.wheelTurnsPages', wheelTurnsPages);
    _p.setInt('reader.spreadMode', _spread.base.index);
    _spread.savePer(_p);
    _p.setBool('reader.coverAlone', coverAlone);
    _p.setString('reader.pageEffect', _effect.base.name);
    _effect.savePer(_p);
    _p.setDouble('reader.autoScrollSpeed', autoScrollSpeed);
    _p.setInt('reader.autoTurnDirection', autoTurnDirection.index);
    _p.setInt('reader.autoTurnSeconds', autoTurnSeconds);
    _p.setBool('reader.autoTurnLoop', autoTurnLoop);
    _p.setBool('reader.backClosesViewer2', backClosesViewer);
    _p.setString('reader.volumeUp', volumeUp.name);
    _p.setString('reader.volumeDown', volumeDown.name);
    _p.setString('reader.gapCompress', gapCompress.name);
    _p.setBool('reader.splitView', splitView);
    notifyListeners();
  }

  // ----- 작품별 읽기 방향 (없으면 기본 방향) -----
  ReadDirection directionFor(String bookPath) {
    final v = _p.getInt('reader.dir.$bookPath');
    return v == null ? direction : ReadDirection.values[v.clamp(0, 1)];
  }

  bool hasBookDirection(String bookPath) =>
      _p.containsKey('reader.dir.$bookPath');

  void setBookDirection(String bookPath, ReadDirection? d) {
    d == null
        ? _p.remove('reader.dir.$bookPath')
        : _p.setInt('reader.dir.$bookPath', d.index);
    notifyListeners();
  }

  // ----- 작품별 2쪽 짝 밀기 (표지 · 스캔 순서로 짝이 어긋날 때 한 쪽 밀기) -----
  bool spreadShift(String bookPath) =>
      _p.getBool('reader.spreadShift.$bookPath') ?? false;

  void toggleSpreadShift(String bookPath) {
    final v = !spreadShift(bookPath);
    v
        ? _p.setBool('reader.spreadShift.$bookPath', true)
        : _p.remove('reader.spreadShift.$bookPath');
    notifyListeners();
  }

  /// 이 작품의 실제 '표지 혼자' 여부 (공통 설정 ⊕ 작품별 한 쪽 밀기)
  bool coverAloneFor(String bookPath) =>
      coverAlone != spreadShift(bookPath);

  // ----- 로컬 책 이어보기 (파일 경로 → 마지막 페이지) -----
  int lastPage(String bookPath) => _p.getInt('reader.page.$bookPath') ?? 0;
  void saveLastPage(String bookPath, int page) =>
      _p.setInt('reader.page.$bookPath', page);

  List<String> get recentBooks =>
      _p.getStringList('reader.recentBooks') ?? const [];
  void addRecentBook(String path) {
    final list = [path, ...recentBooks.where((p) => p != path)].take(50);
    _p.setStringList('reader.recentBooks', list.toList());
    notifyListeners();
  }

  void removeRecentBook(String path) {
    _p.setStringList(
        'reader.recentBooks', recentBooks.where((p) => p != path).toList());
    _p.remove('reader.page.$path');
    notifyListeners();
  }

  // ----- PIN (원문은 저장하지 않고 salt + SHA-256 해시만 저장) -----
  String _hash(String pin) {
    var salt = _p.getString('reader.pinSalt');
    if (salt == null) {
      salt = DateTime.now().microsecondsSinceEpoch.toString();
      _p.setString('reader.pinSalt', salt);
    }
    return sha256.convert(utf8.encode('$salt:$pin')).toString();
  }

  void setPin(String? pin) {
    if (pin == null) {
      _pinHash = null;
      _p.remove('reader.pinHash');
    } else {
      _pinHash = _hash(pin);
      _p.setString('reader.pinHash', _pinHash!);
    }
    notifyListeners();
  }

  bool checkPin(String pin) => _pinHash != null && _hash(pin) == _pinHash;
}
