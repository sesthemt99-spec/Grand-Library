/// 만화 번역 설정 (저장 키는 모두 `manga_translation:` 아래).
/// 백업 내보내기에는 들어가지 않아요 (API 키가 백업 파일로 새지 않게).
library;

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../update/apk_installer.dart';
import 'drive_remote_adapter.dart';
import 'gemini_translator.dart';
import 'models.dart';
import 'ondemand_translator.dart';
import 'translation_log.dart';

enum TranslationSourceKind {
  none('끔'),
  localFolder('로컬 폴더'),
  driveApiKey('Drive (API 키)');

  final String label;
  const TranslationSourceKind(this.label);
}

/// 실시간 보조 번역 엔진
enum OnDemandEngine {
  none('엔진 없음'),
  gemini('Gemini API');

  final String label;
  const OnDemandEngine(this.label);
}

/// 그림 위 번역 표시 방식 (좌표가 없는 쪽은 언제나 하단 패널로)
enum TranslationOverlayMode {
  bubbles('말풍선 오버레이'),
  panel('하단 자막 패널'),
  badges('컷 번호 배지');

  final String label;
  const TranslationOverlayMode(this.label);
}

class TranslationSettings extends ChangeNotifier {
  TranslationSettings._();
  static final TranslationSettings instance = TranslationSettings._();

  static const ns = 'manga_translation:';

  SharedPreferences? _p;

  TranslationSourceKind source = TranslationSourceKind.none;

  /// 로컬 동기화 폴더 (`MangaTranslate` 또는 그 상위)
  String localPath = '';

  /// Drive `MangaTranslate` 폴더 ID
  String driveFolderId = '';
  String driveApiKey = '';

  /// 뷰어에서 번역 오버레이를 켜 둘지
  bool overlay = true;

  /// Google Drive · 동기화 폴더 연동 (끄면 원격을 부르지 않고 저장된 번역만, 폴더 · 키 설정은 그대로)
  bool remoteEnabled = true;

  /// Gemini 실시간 API 켜짐 (끄면 호출만 멈추고 키는 그대로)
  bool get geminiEnabled => engine == OnDemandEngine.gemini;

  /// 실시간 보조 번역 (기본 꺼짐)
  bool onDemand = false;

  /// 실시간 엔진 · Gemini API 키(Google AI Studio) · 모델 ID.
  /// Drive API 키와 따로 저장하고, 이 기기에만 있어요 (백업에 들어가지 않아요)
  OnDemandEngine engine = OnDemandEngine.none;
  String geminiApiKey = '';
  String geminiModel = defaultGeminiModel;

  /// 그림 위 번역 표시 방식
  TranslationOverlayMode overlayMode = TranslationOverlayMode.bubbles;

  OnDemandTranslator? _translator;
  String? _translatorKey;

  /// 지금 설정의 실시간 엔진 (설정이 같으면 같은 객체)
  OnDemandTranslator buildTranslator() {
    final k =
        '${engine.name}|$geminiApiKey|$geminiModel|${identityHashCode(debugGeminiPost)}';
    if (_translator != null && _translatorKey == k) return _translator!;
    _translatorKey = k;
    return _translator = switch (engine) {
      OnDemandEngine.gemini when geminiApiKey.isNotEmpty => GeminiTranslator(
          apiKey: geminiApiKey, model: geminiModel, post: debugGeminiPost),
      _ => const UnconfiguredTranslator(),
    };
  }

  /// 테스트에서 Gemini HTTP를 바꿔 끼우기 (null이면 실제 HTTP)
  @visibleForTesting
  static GeminiPost? debugGeminiPost;

  /// Gemini를 고르고 키가 있으면 실시간 보조 번역도 켜요 (따로 켜는 걸 잊어 버튼이 막히지 않게)
  void enableOnDemandIfReady() {
    if (engine == OnDemandEngine.gemini && geminiApiKey.isNotEmpty) {
      onDemand = true;
    }
  }

  /// 책 경로 → 시리즈/화 (수동 연결)
  final Map<String, ChapterRef> links = {};

  /// 실시간 번역을 바로 보낼 수 있는지 (켜짐 · Gemini · 키 · 모델)
  bool get onDemandReady => onDemandBlockReason() == null;

  /// 실시간 번역이 막힌 첫 번째 이유 (없으면 null) — 시트 · 진단 기록이 같은 문구를 써요
  String? onDemandBlockReason() {
    if (!onDemand) return '실시간 보조 번역이 꺼져 있어요';
    if (engine != OnDemandEngine.gemini) {
      return geminiApiKey.isNotEmpty
          ? 'Gemini 실시간 API가 꺼져 있어요 (보기 설정 · 설정 > 만화 번역에서 켜기, 키는 그대로)'
          : '번역 엔진이 준비되지 않았어요: 실시간 엔진을 Gemini로 정하고 API 키를 넣어 주세요 (설정 > 만화 번역)';
    }
    if (geminiApiKey.isEmpty) {
      return '번역 엔진이 준비되지 않았어요: Gemini API 키가 비어 있어요 (설정 > 만화 번역)';
    }
    if (!isValidGeminiModel(geminiModel)) {
      return '번역 엔진이 준비되지 않았어요: 모델 ID 형식이 올바르지 않아요';
    }
    return null;
  }

  /// 뷰어가 번역 세션을 만들지: 번역 폴더가 있거나, 실시간 보조 번역을 켰을 때
  bool get wantsSession => isConfigured || onDemand;

  /// 폴더 · 이름으로 화를 알아보지 못한 책도 실시간 번역은 되게: 책 경로로 정한 기기 전용 키
  ChapterRef localRefFor(String bookPath, String title) {
    var h = 0x811c9dc5;
    for (final c in bookPath.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0x7fffffff;
    }
    final name = title.trim().isEmpty ? '내 파일' : title.trim();
    return ChapterRef('로컬 · $name', h % 1000000);
  }

  bool get isConfigured => switch (source) {
        TranslationSourceKind.none => false,
        TranslationSourceKind.localFolder => localPath.isNotEmpty,
        TranslationSourceKind.driveApiKey =>
          driveFolderId.isNotEmpty && driveApiKey.isNotEmpty,
      };

  Future<void> load() async {
    final sp = _p = await SharedPreferences.getInstance();
    final s = sp.getString('${ns}source');
    source = TranslationSourceKind.values.firstWhere((e) => e.name == s,
        orElse: () => TranslationSourceKind.none);
    localPath = sp.getString('${ns}local_path') ?? '';
    driveFolderId = sp.getString('${ns}drive_folder_id') ?? '';
    driveApiKey = sp.getString('${ns}drive_api_key') ?? '';
    overlay = sp.getBool('${ns}overlay') ?? true;
    remoteEnabled = sp.getBool('${ns}remote_enabled') ?? true;
    onDemand = sp.getBool('${ns}ondemand') ?? false;
    final e = sp.getString('${ns}engine');
    engine = OnDemandEngine.values
        .firstWhere((x) => x.name == e, orElse: () => OnDemandEngine.none);
    geminiApiKey = cleanApiKey(sp.getString('${ns}gemini_api_key') ?? '');
    final m = (sp.getString('${ns}gemini_model') ?? '').trim();
    geminiModel = isValidGeminiModel(m) ? m : defaultGeminiModel;
    final om = sp.getString('${ns}overlay_mode');
    overlayMode = TranslationOverlayMode.values.firstWhere((x) => x.name == om,
        orElse: () => TranslationOverlayMode.bubbles);
    links.clear();
    try {
      final m = jsonDecode(sp.getString('${ns}links') ?? '{}');
      if (m is Map) {
        for (final e in m.entries) {
          final r = ChapterRef.decode('${e.value}');
          if (r != null) links['${e.key}'] = r;
        }
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> update(void Function(TranslationSettings s) change) async {
    change(this);
    geminiApiKey = cleanApiKey(geminiApiKey);
    geminiModel = geminiModel.trim();
    mtLog('settings',
        '저장 · 엔진=${engine.name} · 키=${geminiApiKey.isEmpty ? '없음' : '${geminiApiKey.length}자'} · 모델=$geminiModel · 실시간=${onDemand ? '켬' : '끔'}');
    notifyListeners();
    final sp = _p ??= await SharedPreferences.getInstance();
    await sp.setString('${ns}source', source.name);
    await sp.setString('${ns}local_path', localPath);
    await sp.setString('${ns}drive_folder_id', driveFolderId);
    await sp.setString('${ns}drive_api_key', driveApiKey);
    await sp.setBool('${ns}overlay', overlay);
    await sp.setBool('${ns}remote_enabled', remoteEnabled);
    await sp.setBool('${ns}ondemand', onDemand);
    await sp.setString('${ns}engine', engine.name);
    await sp.setString('${ns}gemini_api_key', geminiApiKey);
    await sp.setString('${ns}gemini_model', geminiModel);
    await sp.setString('${ns}overlay_mode', overlayMode.name);
    await sp.setString('${ns}links',
        jsonEncode({for (final e in links.entries) e.key: e.value.encode()}));
  }

  /// 지금 설정으로 만든 원격 (읽기 전용)
  RemoteTranslationSource buildSource() => switch (source) {
        TranslationSourceKind.localFolder when localPath.isNotEmpty =>
          LocalFolderAdapter(LocalFolderAdapter.resolveRoot(localPath)),
        TranslationSourceKind.driveApiKey
            when driveFolderId.isNotEmpty && driveApiKey.isNotEmpty =>
          DriveApiAdapter(apiKey: driveApiKey, rootFolderId: driveFolderId),
        _ => const UnconfiguredSource(),
      };

  /// 책 → 시리즈/화: 수동 연결이 먼저, 없으면 경로 · 이름으로 추정
  ChapterRef? refFor(String bookPath, String title) =>
      links[bookPath] ?? guessChapterRef(bookPath, title);

  /// 테스트용
  @visibleForTesting
  void debugReset() {
    source = TranslationSourceKind.none;
    localPath = driveFolderId = driveApiKey = '';
    overlay = true;
    remoteEnabled = true;
    onDemand = false;
    engine = OnDemandEngine.none;
    geminiApiKey = '';
    geminiModel = defaultGeminiModel;
    overlayMode = TranslationOverlayMode.bubbles;
    _translator = null;
    _translatorKey = null;
    debugGeminiPost = null;
    links.clear();
    _p = null;
  }
}

final _chapterRe = RegExp(r'^\s*(\d{1,4})\s*화\s*$');
final _titleRe = RegExp(r'^(.+?)[\s_\-]*(\d{1,4})\s*화\s*$');

/// `…/<시리즈>/<N화>[/raw]` 또는 `<시리즈> N화(.zip)`에서 시리즈 · 화를 추정해요
ChapterRef? guessChapterRef(String bookPath, String title) {
  final segs = p
      .split(bookPath.replaceAll('\\', '/'))
      .where((s) => s.isNotEmpty && s != '/')
      .toList();
  if (segs.isNotEmpty && segs.last.toLowerCase() == 'raw') segs.removeLast();
  if (segs.length >= 2) {
    final last = p.basenameWithoutExtension(segs.last);
    final m = _chapterRe.firstMatch(last);
    if (m != null)
      return ChapterRef(segs[segs.length - 2], int.parse(m.group(1)!));
  }
  final m = _titleRe.firstMatch(title.trim());
  if (m != null) {
    final series = m.group(1)!.trim();
    if (series.isNotEmpty) return ChapterRef(series, int.parse(m.group(2)!));
  }
  return null;
}

/// 번역 캐시 폴더를 정하는 함수 (테스트에서 바꿔 끼워요)
Future<String> Function() translationCacheRoot = defaultTranslationCacheRoot;

/// 앱 전용 저장 폴더 (지워지지 않는 files/ 아래). 안드로이드가 아니면 임시 폴더 아래.
Future<String> defaultTranslationCacheRoot() async {
  final cache = await ApkInstaller.cacheDir();
  if (cache != null) {
    return p.join(p.dirname(cache), 'files', 'manga_translation');
  }
  return p.join(
      Directory.systemTemp.path, 'grand_library', 'manga_translation');
}
