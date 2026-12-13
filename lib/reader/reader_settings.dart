import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  bool warmFilter = false; // 블루라이트 줄이기(주황빛)
  double autoScrollSpeed = 60; // px/초 (웹 뷰어 · 세로 모드)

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
    warmFilter = _p.getBool('reader.warmFilter') ?? false;
    autoScrollSpeed = _p.getDouble('reader.autoScrollSpeed') ?? 60;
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
    _p.setBool('reader.warmFilter', warmFilter);
    _p.setDouble('reader.autoScrollSpeed', autoScrollSpeed);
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
