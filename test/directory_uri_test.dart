import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/reader/library_screen.dart';

void main() {
  test('폴더 선택 Uri → 경로 변환 (예전 getDirectoryPath와 같은 결과)', () {
    expect(directoryUriToPath(Uri.file('/home/me/만화')), '/home/me/만화');
    expect(
      directoryUriToPath(Uri.parse('content://com.android.externalstorage.documents'
          '/tree/primary%3ADownload%2F%EB%A7%8C%ED%99%94')),
      '/storage/emulated/0/Download/만화',
    );
    expect(
      directoryUriToPath(Uri.parse(
          'content://com.android.externalstorage.documents/tree/1A2B-3C4D%3AComics')),
      '/storage/1A2B-3C4D/Comics',
    );
    expect(
      directoryUriToPath(Uri.parse(
          'content://com.android.externalstorage.documents/tree/primary%3A')),
      '/storage/emulated/0',
    );
    // 구글 드라이브 같은 다른 제공자는 경로가 없어요.
    expect(
      directoryUriToPath(Uri.parse(
          'content://com.google.android.apps.docs.storage/tree/abc')),
      isNull,
    );
  });
}
