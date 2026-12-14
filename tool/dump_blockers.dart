// 개발용: 웹뷰 차단 규칙(정규식)을 한 줄에 하나씩 뽑아요. 안드로이드 플러그인처럼
// Java Pattern.matches()로 시험할 때 사용 (tool/BlockerCheck.java).
// 사용: dart run tool/dump_blockers.dart /tmp/blockers.txt
import 'dart:io';

import 'package:toonhub/web/adblock.dart';

void main(List<String> args) {
  // 보안 확인 주소와 겹칠 만한 키워드 · 도메인까지 일부러 넣어 시험해요
  final p = const AdBlockConfig(level: BypassLevel.strong)
      .policyFor('https://comic.example.com/');
  final policy = BlockPolicy(p.level, [
    ...p.blocks,
    'cloudflare', 'challenge', 'cdn-cgi', 'captcha', 'turnstile',
    'cloudflare.com', 'google.com', 'gstatic.com',
  ], p.selectors, p.reason);
  File(args.isNotEmpty ? args[0] : 'blockers.txt')
      .writeAsStringSync(contentBlockerFilters(policy).join('\n'));
}
