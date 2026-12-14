import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'page_turn.dart';
import 'spread.dart';
import 'tap_zones.dart';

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
  ReaderSettings._();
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
  SpreadMode spreadMode = SpreadMode.landscape;
  bool coverAlone = true; // 표지(첫 쪽)는 혼자
  PageTurnEffect pageEffect = PageTurnEffect.slide; // 페이지 모드 · 2쪽 보기 넘김 효과
  double autoScrollSpeed = 60; // px/초 (웹 뷰어 · 세로 모드)

  // ----- 자동 넘기기 (이미지 뷰어) -----
  AutoTurnDirection autoTurnDirection = AutoTurnDirection.forward;
  int autoTurnSeconds = 5;
  bool autoTurnLoop = false; // 끝(처음)에 닿으면 반복할지

  // ----- 웹 뷰어 -----
  /// true(기본): 뒤로가기를 누르면 페이지 기록을 되감지 않고 바로 뷰어를 닫음
  bool backClosesViewer = true;

  // ----- 앱 잠금 -----
  String? _pinHash;
  bool get appLockEnabled => _pinHash != null;

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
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
    spreadMode = SpreadMode.values[(_p.getInt('reader.spreadMode') ?? 1)
        .clamp(0, SpreadMode.values.length - 1)];
    coverAlone = _p.getBool('reader.coverAlone') ?? true;
    pageEffect = PageTurnEffect.parse(_p.getString('reader.pageEffect'));
    autoScrollSpeed = _p.getDouble('reader.autoScrollSpeed') ?? 60;
    autoTurnDirection = AutoTurnDirection.values[
        (_p.getInt('reader.autoTurnDirection') ?? 0)
            .clamp(0, AutoTurnDirection.values.length - 1)];
    autoTurnSeconds = (_p.getInt('reader.autoTurnSeconds') ?? 5).clamp(1, 120);
    autoTurnLoop = _p.getBool('reader.autoTurnLoop') ?? false;
    backClosesViewer = _p.getBool('reader.backClosesViewer') ?? true;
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
    _p.setInt('reader.spreadMode', spreadMode.index);
    _p.setBool('reader.coverAlone', coverAlone);
    _p.setString('reader.pageEffect', pageEffect.name);
    _p.setDouble('reader.autoScrollSpeed', autoScrollSpeed);
    _p.setInt('reader.autoTurnDirection', autoTurnDirection.index);
    _p.setInt('reader.autoTurnSeconds', autoTurnSeconds);
    _p.setBool('reader.autoTurnLoop', autoTurnLoop);
    _p.setBool('reader.backClosesViewer', backClosesViewer);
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
