import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/models.dart';

void main() {
  test('기본 서비스 목록에 중복 id가 없다', () {
    final ids = builtInSites.map((s) => s.id).toSet();
    expect(ids.length, builtInSites.length);
  });
}
