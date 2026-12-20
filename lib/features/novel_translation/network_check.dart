import 'package:flutter/services.dart';

/// Wi-Fi(또는 무제한 요금) 연결인지. 안드로이드는 앱 채널로 확인하고,
/// 확인할 수 없는 환경(PC · 테스트)은 true로 봐요.
Future<bool> isUnmeteredNetwork() async {
  try {
    return await const MethodChannel('grandlibrary/update')
            .invokeMethod<bool>('isUnmetered') ??
        true;
  } on MissingPluginException {
    return true;
  } on PlatformException {
    return true;
  }
}
