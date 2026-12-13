import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'adblock.dart';

/// 광고 차단 설정 저장소 (전역 + 도메인별)
class AdBlockStore extends ChangeNotifier {
  AdBlockStore._();
  static final AdBlockStore instance = AdBlockStore._();

  late SharedPreferences _p;
  AdBlockConfig config = const AdBlockConfig();

  static const _key = 'adblock.config';

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    final raw = _p.getString(_key);
    config = const AdBlockConfig();
    if (raw != null) {
      try {
        config = AdBlockConfig.fromJson(
            Map<String, dynamic>.from(jsonDecode(raw) as Map));
      } catch (_) {}
    }
  }

  void _save() {
    _p.setString(_key, jsonEncode(config.toJson()));
    notifyListeners();
  }

  void setEnabled(bool v) {
    config = config.copyWith(enabled: v);
    _save();
  }

  void setDialogMode(DialogMode m) {
    config = config.copyWith(dialogMode: m);
    _save();
  }

  void setLevel(BypassLevel l) {
    config = config.copyWith(level: l);
    _save();
  }

  DomainBlockSettings domain(String key) =>
      config.domains[key] ?? const DomainBlockSettings();

  void setDomain(String key, DomainBlockSettings s) {
    final m = Map.of(config.domains);
    s.isDefault ? m.remove(key) : m[key] = s;
    config = config.copyWith(domains: m);
    _save();
  }

  void removeDomain(String key) => setDomain(key, const DomainBlockSettings());

  BlockPolicy policyFor(String url, {bool bypassOnce = false}) =>
      config.policyFor(url, bypassOnce: bypassOnce);
}
