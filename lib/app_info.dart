/// 앱 이름 · 버전 · 제작자 · 패치노트 (사용자에게 보이는 정보).
/// [appVersion] · [appBuild]는 pubspec.yaml의 version과 같게 유지해요 (테스트가 확인).
/// 패키지 ID · 저장 키는 예전 그대로(toonhub)예요.
library;

const String appName = 'Grand Library';
const String appNameKo = '대도서관';
const String appFullName = '$appNameKo · $appName';

const String appVersion = '1.14.0';
const int appBuild = 29;
String get appVersionLabel => '$appVersion ($appBuild)';

/// 제작자
const String appAuthor = '멍때림1호';
const String appCredit = '제작: $appAuthor';

/// 패치노트 한 버전
class PatchNote {
  final String version;
  final String title;
  final List<String> items;
  const PatchNote(this.version, this.title, this.items);
}

/// 최근 주요 변경 (새 버전이 위). 새 버전을 내면 맨 위에 한 줄 더하고
/// [appVersion]과 같은 번호로 맞춰 주세요 (테스트가 확인).
const List<PatchNote> patchNotes = [
  PatchNote('1.14.0', '폴더블 · 대화면 책장 넘기기', [
    '갤럭시 Z 폴드처럼 거의 정사각형인 큰 화면은 세워 들어도 2단 펼침, 세로 접힘선 · 힌지를 비켜 가운데 여백',
    '접기 · 펼치기 · 회전 직후 넘겨도 책장 넘기기 효과가 빠지지 않아요 (다시 나눈 뒤 이어서 넘김)',
    '만화 2쪽 보기에서도 책장 넘기기가 제본선을 축으로 한 장씩 (오→왼 만화 포함)',
  ]),
  PatchNote('1.13.2', '사이트별 광고 차단 · 우회 시트 아래쪽 잘림 해결', [
    '저장 · 규칙 지우기 버튼 줄을 아래에 고정하고 내비게이션 바 · 제스처 영역 위로 여백',
    '키보드가 떠도 버튼이 키보드 위에, 내용이 길면 스크롤 · 태블릿에서는 내용만큼 넉넉히',
  ]),
  PatchNote('1.13.1', '"보안 확인 수행 중" 무한 반복 해결', [
    'PC 보기 브라우저 정보를 기기와 어긋나지 않게 (Cloudflare가 봇으로 보던 문제)',
    '보안 확인 화면 · Turnstile에는 광고 차단 · 리다이렉트 막기 · 팝업 치우기 · 알림창 막기가 끼어들지 않아요',
    '보안 확인이 반복되면 외부 브라우저(Chrome)로 바로 열기',
  ]),
  PatchNote('1.13.0', '앱 정보 · 패치노트', [
    '설정 > 서재 · 데이터 · 보안 > 앱 정보에 버전 · 제작자 · 패치노트 표시',
  ]),
  PatchNote('1.12.1', '소설 2단 펼침 아래쪽 잘림 해결', [
    '상태바 · 내비게이션 바 · 노치를 비켜 쪽을 나눠 마지막 줄이 잘리지 않아요',
    '화면 높이 자동 맞춤 (잘림 방지, 기본 켬) · 위아래 여백 설정',
    '글자 크기 · 여백 · 화면 회전이 바뀌면 쪽을 다시 나눠요',
  ]),
  PatchNote('1.12.0', 'Grand Library 이름 · 새 아이콘 · 설정 5개 그룹', [
    '앱 이름 Grand Library(대도서관), 도서관 아치 · 펼친 책 · 책갈피 리본 아이콘',
    '설정을 5개 묶음(읽기 · 뷰어 / 소설 리더 / 조작 · 입력 / 웹 · 차단 / 서재 · 데이터 · 보안)으로, 설정 찾기',
    '캐시 정리 추가 (서재 · 북마크 · 설정은 그대로)',
  ]),
  PatchNote('1.11.0', '부드러운 페이지 넘김', [
    '지금 속도에서 이어지는 스프링 애니메이션: 부드럽게 출발하고 천천히 안착',
    '연타 · 휠 연속 입력에도 덜컥거림 없이 목표 쪽까지 이어져요',
    '스와이프는 손을 뗀 속도를 그대로 이어 받아요',
  ]),
  PatchNote('1.10.0', '소설 가로 2단 펼침', [
    '넓은 가로 화면에서 2장씩 넘기기면 양쪽 두 면이 펼쳐져요 (가운데 제본선)',
    '책장 넘기기 효과: 제본선을 축으로 한 장씩, 오→왼 읽기 지원',
  ]),
  PatchNote('1.9.0', '쪽 넘김 효과 · 소설 2장씩 넘기기', [
    '없음 · 슬라이드 · 페이드 · 책장 넘기기 (E 키로 바꾸기)',
    '소설 1장 / 2장씩 넘기기 (W 키)',
  ]),
  PatchNote('1.8.0', '소설 리더', [
    '웹소설 리더 모드, 내 TXT · EPUB 파일 (한글 인코딩 자동 인식)',
  ]),
];
