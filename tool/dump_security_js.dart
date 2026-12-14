// 개발용: 보안 확인 호환 시험용 스크립트들을 JSON으로 뽑아요.
// 사용: dart run tool/dump_security_js.dart /tmp/sec.json
//       python3 tool/security_check_js_check.py /tmp/sec.json
import 'dart:convert';
import 'dart:io';

import 'package:toonhub/web/adblock.dart';
import 'package:toonhub/web/security_check.dart';

void main(List<String> args) {
  final strong = const AdBlockConfig(level: BypassLevel.strong)
      .policyFor('https://comic.example.com/');
  final policy = BlockPolicy(strong.level, strong.blocks,
      [...strong.selectors, '.layer-popup', '.ad-wrap'], strong.reason);
  File(args.isNotEmpty ? args[0] : 'sec.json').writeAsStringSync(jsonEncode({
    'guard': dialogGuardJs(block: true),
    'page': adblockPageJs(policy),
    'cleanerAggr': popupCleanerJs(aggressive: true),
    'cleaner': popupCleanerJs(),
    'probe': securityCheckJsExpr,
  }));
}
