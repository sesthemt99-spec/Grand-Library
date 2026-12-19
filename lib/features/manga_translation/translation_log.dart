/// 만화 번역 진단 기록: 실시간 번역 요청이 어디까지 갔는지 (버튼 → 조건 → HTTP → 응답 → 저장).
/// - `debugPrint('[MangaTranslate/…] …')`로 logcat(flutter 태그)에도 남겨요
/// - 최근 60개를 메모리에만 두고 설정 화면 · 번역 시트에서 보여 줘요
/// - API 키는 절대 기록하지 않아요 (넣기 전에 [redactKeys]로 가려요)
library;

import 'package:material_ui/material_ui.dart';

class TranslationLogEntry {
  final DateTime at;
  final String tag;
  final String message;
  final bool isError;
  const TranslationLogEntry(this.at, this.tag, this.message, this.isError);

  String get timeLabel {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  }

  @override
  String toString() => '$timeLabel [$tag] $message';
}

/// 키처럼 보이는 문자열(AIza…, 긴 토큰)을 가려요
String redactKeys(String s) => s
    .replaceAll(RegExp(r'AIza[0-9A-Za-z_\-]{10,}'), 'AIza…(가림)')
    .replaceAll(RegExp(r'([?&]key=)[^&\s]+'), r'$1…(가림)');

class TranslationLog extends ChangeNotifier {
  TranslationLog._();
  static final TranslationLog instance = TranslationLog._();

  static const max = 60;
  final List<TranslationLogEntry> _entries = [];
  List<TranslationLogEntry> get entries => List.unmodifiable(_entries);

  /// 테스트에서 debugPrint 대신 쓰기
  void Function(String line) printer = (line) => debugPrint(line);
  DateTime Function() now = DateTime.now;

  void add(String tag, String message, {bool error = false}) {
    final e = TranslationLogEntry(now(), tag, redactKeys(message), error);
    _entries.add(e);
    if (_entries.length > max) _entries.removeAt(0);
    printer('[MangaTranslate/$tag] ${e.message}');
    notifyListeners();
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }
}

/// 짧게 부르기
void mtLog(String tag, String message, {bool error = false}) =>
    TranslationLog.instance.add(tag, message, error: error);
