import 'dart:math';

import '../models.dart';

/// "오늘 뭐 볼까?" 뽑기 대상 하나 (웹 북마크 또는 서재 책)
class PickCandidate {
  final String id;
  final String title;
  final List<String> tags;
  final ReadStatus status;

  /// 다 읽었는지 (완독 상태 · 진행률 100%)
  final bool finished;
  final bool isWeb;

  /// 미리보기 한 줄 (사이트 · 진도 등)
  final String detail;
  const PickCandidate({
    required this.id,
    required this.title,
    this.tags = const [],
    this.status = ReadStatus.none,
    this.finished = false,
    required this.isWeb,
    this.detail = '',
  });
}

enum PickSource { all, web, local }

/// 뽑기 조건 (기본: 읽는 중 · 보류, 안 끝난 작품, 웹 + 서재)
class PickFilter {
  final Set<ReadStatus> statuses;
  final bool unfinishedOnly;
  final String? tag;
  final PickSource source;
  const PickFilter({
    this.statuses = const {ReadStatus.reading, ReadStatus.onHold},
    this.unfinishedOnly = true,
    this.tag,
    this.source = PickSource.all,
  });

  PickFilter copyWith({
    Set<ReadStatus>? statuses,
    bool? unfinishedOnly,
    String? tag,
    bool clearTag = false,
    PickSource? source,
  }) =>
      PickFilter(
        statuses: statuses ?? this.statuses,
        unfinishedOnly: unfinishedOnly ?? this.unfinishedOnly,
        tag: clearTag ? null : (tag ?? this.tag),
        source: source ?? this.source,
      );

  /// 상태 조건이 비어 있으면 상태는 보지 않아요
  bool matches(PickCandidate c) =>
      (statuses.isEmpty || statuses.contains(c.status)) &&
      (!unfinishedOnly || !c.finished) &&
      (tag == null || c.tags.contains(tag)) &&
      switch (source) {
        PickSource.all => true,
        PickSource.web => c.isWeb,
        PickSource.local => !c.isWeb,
      };
}

/// 조건에 맞는 것 중 하나를 무작위로. [avoid](방금 뽑은 것)는 다른 후보가 있으면 피해요.
PickCandidate? pickRandom(List<PickCandidate> all, PickFilter f,
    {Random? random, String? avoid}) {
  final pool = all.where(f.matches).toList();
  if (pool.isEmpty) return null;
  final others = pool.where((c) => c.id != avoid).toList();
  final from = others.isNotEmpty ? others : pool;
  return from[(random ?? Random()).nextInt(from.length)];
}
