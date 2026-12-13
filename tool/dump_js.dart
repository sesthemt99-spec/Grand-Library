// 개발용: 광고 차단 페이지 스크립트를 파일로 뽑아 실제 브라우저에서 시험할 때 사용
import 'dart:io';

import 'package:toonhub/web/adblock.dart';

void main(List<String> args) {
  final strong = const AdBlockConfig(level: BypassLevel.strong)
      .policyFor('https://comic.example.com/');
  File(args.isNotEmpty ? args[0] : 'cleaner.js')
      .writeAsStringSync(popupCleanerJs(aggressive: args.contains('--aggr')));
  if (args.length > 2) {
    File(args[2]).writeAsStringSync(popupCleanerJs(aggressive: true));
  }
  if (args.length > 3) {
    File(args[3]).writeAsStringSync(dialogGuardJs(block: true));
  }
  File(args.length > 1 ? args[1] : 'page.js')
      .writeAsStringSync(adblockPageJs(strong));
}
