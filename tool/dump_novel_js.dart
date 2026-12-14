// 개발용: 웹소설 본문 추출 스크립트를 파일로 뽑아 실제 브라우저에서 시험할 때 사용
// 사용: dart run tool/dump_novel_js.dart /tmp/novel.js
//       python3 tool/novel_extract_check.py /tmp/novel.js
import 'dart:io';

import 'package:toonhub/web/novel_extract.dart';

void main(List<String> args) => File(args.isNotEmpty ? args[0] : 'novel.js')
    .writeAsStringSync(webNovelExtractJs);
