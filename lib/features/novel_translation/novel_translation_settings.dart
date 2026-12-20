/// 소설 번역 설정 (저장 키는 모두 `novel_translation:` 아래).
/// Gemini API 키 · 모델 · 엔진은 만화 번역 설정([TranslationSettings])을 그대로 써요.
/// 백업 내보내기에는 들어가지 않아요.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 번역을 언제 보여 줄지
enum NovelTranslateMode {
  /// 지금 보이는 쪽(펼침이면 좌우 두 쪽) 청크를 먼저 번역해 끝나는 대로 바로 보여 줘요
  realtime('실시간 (현재 쪽 우선)'),

  /// 화 전체를 딜레이를 두고 차례로 번역하고, 화가 다 끝나면 한꺼번에 보여 줘요
  background('백그라운드 완료 후 표시');

  final String label;
  const NovelTranslateMode(this.label);
}

/// 본문에 무엇을 보여 줄지
enum NovelTranslateDisplay {
  translated('번역'),
  original('원문'),
  bilingual('병기');

  final String label;
  const NovelTranslateDisplay(this.label);
}

class NovelTranslationSettings extends ChangeNotifier {
  NovelTranslationSettings._();
  static final NovelTranslationSettings instance = NovelTranslationSettings._();

  static const ns = 'novel_translation:';

  /// 프롬프트를 바꾸면 올려요 (캐시 키에 들어가 예전 번역을 다시 쓰지 않게)
  static const promptVersion = 1;

  SharedPreferences? _p;

  /// 소설 번역 켜짐 (기본 꺼짐)
  bool enabled = false;
  NovelTranslateMode mode = NovelTranslateMode.background;
  NovelTranslateDisplay display = NovelTranslateDisplay.translated;

  /// Wi-Fi(무제한 요금 네트워크)에서만 요청
  bool wifiOnly = false;

  /// 요청 사이 기본 쉬는 시간 (무료 등급 분당 한도 보호)
  int requestDelayMs = 4000;

  /// 청크 최대 글자 수 (문단 경계를 지키되 넘으면 나눠요)
  int maxChunkChars = 1500;

  /// 연속 실패가 이만큼이면 자동 일시정지
  int failThreshold = 4;

  /// 캐시: 마지막으로 읽은 지 이만큼 지난 번역은 지워요 · 전체 용량 상한(MB)
  int cacheMaxDays = 30;
  int cacheMaxMb = 64;

  /// 고유명사 용어집 (원문 → 번역)
  final Map<String, String> glossary = {};

  /// 용어집 버전 (내용 해시) — 캐시 키에 들어가요
  String get glossaryVersion {
    if (glossary.isEmpty) return '0';
    var h = 0x811c9dc5;
    final keys = glossary.keys.toList()..sort();
    for (final k in keys) {
      for (final c in '$k=${glossary[k]};'.codeUnits) {
        h = ((h ^ c) * 0x01000193) & 0xffffffff;
      }
    }
    return h.toRadixString(16);
  }

  /// "원문 = 번역" 한 줄씩 (설정 화면 입력용)
  String get glossaryText =>
      [for (final e in glossary.entries) '${e.key} = ${e.value}'].join('\n');

  static Map<String, String> parseGlossary(String text) {
    final out = <String, String>{};
    for (final line in const LineSplitter().convert(text)) {
      final i = line.indexOf('=');
      if (i <= 0) continue;
      final k = line.substring(0, i).trim(), v = line.substring(i + 1).trim();
      if (k.isNotEmpty && v.isNotEmpty) out[k] = v;
    }
    return out;
  }

  Future<void> load() async {
    final sp = _p = await SharedPreferences.getInstance();
    enabled = sp.getBool('${ns}enabled') ?? false;
    final m = sp.getString('${ns}mode');
    mode = NovelTranslateMode.values.firstWhere((x) => x.name == m,
        orElse: () => NovelTranslateMode.background);
    final d = sp.getString('${ns}display');
    display = NovelTranslateDisplay.values.firstWhere((x) => x.name == d,
        orElse: () => NovelTranslateDisplay.translated);
    wifiOnly = sp.getBool('${ns}wifi_only') ?? false;
    requestDelayMs = (sp.getInt('${ns}delay_ms') ?? 4000).clamp(500, 60000);
    maxChunkChars = (sp.getInt('${ns}chunk_chars') ?? 1500).clamp(300, 6000);
    failThreshold = (sp.getInt('${ns}fail_threshold') ?? 4).clamp(1, 20);
    cacheMaxDays = (sp.getInt('${ns}cache_days') ?? 30).clamp(1, 3650);
    cacheMaxMb = (sp.getInt('${ns}cache_mb') ?? 64).clamp(4, 4096);
    glossary
      ..clear()
      ..addAll(parseGlossary(sp.getString('${ns}glossary') ?? ''));
    notifyListeners();
  }

  Future<void> update(void Function(NovelTranslationSettings s) change) async {
    change(this);
    notifyListeners();
    final sp = _p ??= await SharedPreferences.getInstance();
    await sp.setBool('${ns}enabled', enabled);
    await sp.setString('${ns}mode', mode.name);
    await sp.setString('${ns}display', display.name);
    await sp.setBool('${ns}wifi_only', wifiOnly);
    await sp.setInt('${ns}delay_ms', requestDelayMs);
    await sp.setInt('${ns}chunk_chars', maxChunkChars);
    await sp.setInt('${ns}fail_threshold', failThreshold);
    await sp.setInt('${ns}cache_days', cacheMaxDays);
    await sp.setInt('${ns}cache_mb', cacheMaxMb);
    await sp.setString('${ns}glossary', glossaryText);
  }

  /// 저장소 (큐 상태 · 카운터 보존용)
  Future<SharedPreferences> prefs() async =>
      _p ??= await SharedPreferences.getInstance();

  @visibleForTesting
  void debugReset() {
    enabled = false;
    mode = NovelTranslateMode.background;
    display = NovelTranslateDisplay.translated;
    wifiOnly = false;
    requestDelayMs = 4000;
    maxChunkChars = 1500;
    failThreshold = 4;
    cacheMaxDays = 30;
    cacheMaxMb = 64;
    glossary.clear();
    _p = null;
  }
}
