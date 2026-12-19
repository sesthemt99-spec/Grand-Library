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
import 'models.dart';

enum TranslationSourceKind {
  none('끔'),
  localFolder('로컬 폴더'),
  driveApiKey('Drive (API 키)');

  final String label;
  const TranslationSourceKind(this.label);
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

  /// 실시간 보조 번역 (기본 꺼짐)
  bool onDemand = false;

  /// 책 경로 → 시리즈/화 (수동 연결)
  final Map<String, ChapterRef> links = {};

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
    onDemand = sp.getBool('${ns}ondemand') ?? false;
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
    notifyListeners();
    final sp = _p ??= await SharedPreferences.getInstance();
    await sp.setString('${ns}source', source.name);
    await sp.setString('${ns}local_path', localPath);
    await sp.setString('${ns}drive_folder_id', driveFolderId);
    await sp.setString('${ns}drive_api_key', driveApiKey);
    await sp.setBool('${ns}overlay', overlay);
    await sp.setBool('${ns}ondemand', onDemand);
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
    onDemand = false;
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
