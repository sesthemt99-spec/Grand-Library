/// 번역 파일을 가져오는 곳 (읽기 전용).
///
/// - [LocalFolderAdapter]: Drive 데스크톱 · 동기화 앱이 기기에 내려 둔 `MangaTranslate` 폴더를 읽어요 (기본)
/// - [DriveApiAdapter]: "링크가 있는 모든 사용자" 공유 폴더를 API 키로 조회해요 (Drive REST v3, GET만)
///
/// 두 구현 모두 **조회 · 다운로드만** 있어요. 쓰기 · 이동 · 삭제 메서드는 인터페이스에 없어서
/// `raw/` 원본이나 `out/` 확정본을 바꿀 길이 없어요. (OAuth 로그인은 별도 PR)
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';

/// 원격 오류 종류
enum RemoteErrorCode {
  /// 연결 안 됨 · 시간 초과
  offline,

  /// 파일 · 폴더 없음
  notFound,

  /// 키가 틀렸거나 공유되지 않은 폴더 (401/403)
  unauthorized,

  /// 호출 제한 (429 · 403 rateLimitExceeded)
  rateLimited,

  /// 경로 · 응답 형식이 이상함
  invalid,

  /// 설정 안 됨
  notConfigured;

  String get message => switch (this) {
        offline => '연결할 수 없어요. 저장된 번역을 보여 줘요',
        notFound => '번역 파일을 찾지 못했어요',
        unauthorized => '폴더를 읽을 권한이 없어요 (공유 설정 · API 키 확인)',
        rateLimited => '요청이 많아 잠시 쉬어요',
        invalid => '파일 형식이 올바르지 않아요',
        notConfigured => '번역 폴더가 설정되지 않았어요',
      };
}

class RemoteFailure implements Exception {
  final RemoteErrorCode code;
  final String detail;
  const RemoteFailure(this.code, [this.detail = '']);
  @override
  String toString() =>
      'RemoteFailure(${code.name}${detail.isEmpty ? '' : ': $detail'})';
}

/// 번역 파일 원격 — 조회와 다운로드만.
/// 경로는 `MangaTranslate/` 아래 상대 경로예요 (예: `다크 개더링/84화/out/chapter_84_kr.json`).
abstract class RemoteTranslationSource {
  String get label;

  /// 파일 정보. 없으면 null, 연결 문제면 [RemoteFailure]
  Future<RemoteStat?> stat(String relPath);

  /// 파일 내용. 없거나 실패하면 [RemoteFailure]
  Future<List<int>> download(String relPath);
}

/// `..` · 절대 경로 · 빈 조각을 막고 `/` 조각으로 나눠요
List<String> safeSegments(String relPath) {
  final segs = relPath.replaceAll('\\', '/').split('/');
  if (relPath.startsWith('/') ||
      segs.any((s) => s.isEmpty || s == '.' || s == '..')) {
    throw RemoteFailure(RemoteErrorCode.invalid, '허용하지 않는 경로: $relPath');
  }
  return segs;
}

// ---------------------------------------------------------------------------
// 로컬 동기화 폴더
// ---------------------------------------------------------------------------

/// 기기에 동기화된 `MangaTranslate` 폴더를 **읽기만** 해요.
class LocalFolderAdapter implements RemoteTranslationSource {
  /// `MangaTranslate` 폴더 자체의 경로
  final String root;
  LocalFolderAdapter(this.root);

  /// 사용자가 고른 폴더 안에 `MangaTranslate`가 있으면 그 폴더를 루트로 써요
  static String resolveRoot(String picked) {
    final inner = Directory(p.join(picked, 'MangaTranslate'));
    return inner.existsSync() ? inner.path : picked;
  }

  @override
  String get label => '로컬 동기화 폴더';

  File _file(String relPath) =>
      File(p.joinAll([root, ...safeSegments(relPath)]));

  @override
  Future<RemoteStat?> stat(String relPath) async {
    if (!Directory(root).existsSync()) {
      throw const RemoteFailure(RemoteErrorCode.offline, '동기화 폴더가 없어요');
    }
    final f = _file(relPath);
    final st = await f.stat();
    if (st.type != FileSystemEntityType.file) return null;
    return RemoteStat(modifiedTime: st.modified.toUtc(), size: st.size);
  }

  @override
  Future<List<int>> download(String relPath) async {
    final f = _file(relPath);
    try {
      // 읽기 전용으로만 열어요
      return await f.readAsBytes();
    } on PathNotFoundException {
      throw RemoteFailure(RemoteErrorCode.notFound, relPath);
    } on FileSystemException catch (e) {
      throw RemoteFailure(RemoteErrorCode.offline, e.message);
    }
  }
}

// ---------------------------------------------------------------------------
// Drive REST v3 (API 키, 읽기 전용)
// ---------------------------------------------------------------------------

/// HTTP 응답 (테스트에서 바꿔 끼우기 쉽게 단순하게)
class DriveHttpResponse {
  final int status;
  final List<int> body;
  final Map<String, String> headers;
  const DriveHttpResponse(this.status, this.body, [this.headers = const {}]);
  String get text => utf8.decode(body, allowMalformed: true);
}

/// GET만 하는 HTTP 함수. 시그니처에 메서드 · 본문이 없어서 쓰기 요청을 만들 수 없어요.
typedef DriveHttpGet = Future<DriveHttpResponse> Function(Uri uri);

Future<DriveHttpResponse> defaultDriveGet(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 15));
    req.headers.set(HttpHeaders.acceptHeader, 'application/json, */*');
    final res = await req.close().timeout(const Duration(seconds: 30));
    final bytes = await res.fold<List<int>>(
        <int>[], (b, c) => b..addAll(c)).timeout(const Duration(seconds: 60));
    final headers = <String, String>{};
    res.headers.forEach((k, v) => headers[k.toLowerCase()] = v.join(','));
    return DriveHttpResponse(res.statusCode, bytes, headers);
  } on TimeoutException {
    throw const RemoteFailure(RemoteErrorCode.offline, '시간 초과');
  } on SocketException catch (e) {
    throw RemoteFailure(RemoteErrorCode.offline, e.message);
  } on HandshakeException catch (e) {
    throw RemoteFailure(RemoteErrorCode.offline, e.message);
  } on HttpException catch (e) {
    throw RemoteFailure(RemoteErrorCode.offline, e.message);
  } finally {
    client.close(force: true);
  }
}

/// Drive 폴더 주소(…/folders/<id>) 또는 ID에서 ID만 뽑아요
String? parseDriveFolderId(String input) {
  final s = input.trim();
  if (s.isEmpty) return null;
  final m = RegExp(r'/folders/([A-Za-z0-9_-]{10,})').firstMatch(s) ??
      RegExp(r'[?&]id=([A-Za-z0-9_-]{10,})').firstMatch(s);
  if (m != null) return m.group(1);
  return RegExp(r'^[A-Za-z0-9_-]{10,}$').hasMatch(s) ? s : null;
}

class _DriveItem {
  final String id;
  final bool isFolder;
  final RemoteStat stat;
  const _DriveItem(this.id, this.isFolder, this.stat);
}

/// API 키로 공유 폴더를 읽어요. 쓰는 API(update · delete · create · move)는 부르지 않아요.
class DriveApiAdapter implements RemoteTranslationSource {
  final String apiKey;

  /// `MangaTranslate` 폴더 ID
  final String rootFolderId;
  final DriveHttpGet get;
  final Uri base;

  DriveApiAdapter({
    required this.apiKey,
    required this.rootFolderId,
    DriveHttpGet? get,
    Uri? base,
  })  : get = get ?? defaultDriveGet,
        base = base ?? Uri.parse('https://www.googleapis.com/drive/v3/');

  @override
  String get label => 'Google Drive (API 키)';

  /// 폴더 경로 → ID (앱이 켜져 있는 동안만 기억)
  final Map<String, _DriveItem> _resolved = {};

  static String _q(String s) =>
      s.replaceAll('\\', '\\\\').replaceAll("'", "\\'");

  Future<DriveHttpResponse> _get(Uri uri) async {
    final res = await get(uri);
    if (res.status == 200) return res;
    final body = res.text;
    if (res.status == 404) throw const RemoteFailure(RemoteErrorCode.notFound);
    if (res.status == 429 ||
        (res.status == 403 &&
            (body.contains('rateLimitExceeded') ||
                body.contains('userRateLimitExceeded')))) {
      throw RemoteFailure(RemoteErrorCode.rateLimited, 'HTTP ${res.status}');
    }
    if (res.status == 400 || res.status == 401 || res.status == 403) {
      throw RemoteFailure(RemoteErrorCode.unauthorized, 'HTTP ${res.status}');
    }
    throw RemoteFailure(RemoteErrorCode.offline, 'HTTP ${res.status}');
  }

  Future<_DriveItem?> _child(String parentId, String name) async {
    final uri = base.resolve('files').replace(queryParameters: {
      'q':
          "'${_q(parentId)}' in parents and name = '${_q(name)}' and trashed = false",
      'fields': 'files(id,name,mimeType,modifiedTime,md5Checksum,size)',
      'pageSize': '10',
      'supportsAllDrives': 'true',
      'includeItemsFromAllDrives': 'true',
      'key': apiKey,
    });
    final res = await _get(uri);
    final Object? data;
    try {
      data = jsonDecode(res.text);
    } on FormatException {
      throw const RemoteFailure(RemoteErrorCode.invalid, 'files 응답');
    }
    final files = data is Map ? data['files'] : null;
    if (files is! List || files.isEmpty) return null;
    final f = (files.first as Map).cast<String, dynamic>();
    return _DriveItem(
      f['id'] as String,
      f['mimeType'] == 'application/vnd.google-apps.folder',
      RemoteStat(
        modifiedTime: DateTime.tryParse('${f['modifiedTime'] ?? ''}')?.toUtc(),
        md5: f['md5Checksum'] as String?,
        size: int.tryParse('${f['size'] ?? ''}'),
      ),
    );
  }

  /// 중간 폴더 ID는 기억하고, 마지막 파일은 매번 새로 조회해요 (modifiedTime 비교용)
  Future<_DriveItem?> _resolve(String relPath) async {
    final segs = safeSegments(relPath);
    var parent = rootFolderId;
    final walked = <String>[];
    for (var i = 0; i < segs.length; i++) {
      walked.add(segs[i]);
      final key = walked.join('/');
      final last = i == segs.length - 1;
      var item = last ? null : _resolved[key];
      item ??= await _child(parent, segs[i]);
      if (item == null) return null;
      if (!last) {
        if (!item.isFolder) return null;
        _resolved[key] = item;
      }
      parent = item.id;
      if (last) return item;
    }
    return null;
  }

  @override
  Future<RemoteStat?> stat(String relPath) async {
    final item = await _resolve(relPath);
    if (item == null || item.isFolder) return null;
    return item.stat;
  }

  @override
  Future<List<int>> download(String relPath) async {
    final item = await _resolve(relPath);
    if (item == null || item.isFolder) {
      throw RemoteFailure(RemoteErrorCode.notFound, relPath);
    }
    final uri = base.resolve('files/${Uri.encodeComponent(item.id)}').replace(
        queryParameters: {
          'alt': 'media',
          'supportsAllDrives': 'true',
          'key': apiKey
        });
    return (await _get(uri)).body;
  }
}

/// 설정이 비었을 때
class UnconfiguredSource implements RemoteTranslationSource {
  const UnconfiguredSource();
  @override
  String get label => '설정 안 됨';
  @override
  Future<RemoteStat?> stat(String relPath) async =>
      throw const RemoteFailure(RemoteErrorCode.notConfigured);
  @override
  Future<List<int>> download(String relPath) async =>
      throw const RemoteFailure(RemoteErrorCode.notConfigured);
}
