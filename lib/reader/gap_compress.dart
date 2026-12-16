import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'local_book.dart';

/// 웹툰(세로 스크롤) 컷 사이 여백 압축.
///
/// 쪽 그림을 아주 작게(가로 [sampleWidth]px) 줄여 디코드한 뒤, 한 줄 전체가 거의 한 색인
/// '빈 줄'이 길게 이어지는 구간을 찾아 [GapCompress.maxBlank](그림 폭 대비)까지만 남기고 줄여요.
/// - 쪽 위 · 아래 끝의 빈 구간은 각각 절반만 남겨, 두 쪽이 이어지는 경계도 한 번의 여백처럼
/// - 그림은 원본 그대로 쓰고 보이는 조각만 이어 붙여요 (다시 그리거나 저장하지 않음)
/// - 분석은 쪽마다 한 번 (작은 그림이라 가볍고, 결과는 기억해 둬요)
enum GapCompress {
  off('끔', 0),
  gentle('약하게', 0.30),
  strong('강하게', 0.10);

  final String label;

  /// 남길 최대 여백 (그림 폭 대비). 0 = 압축 안 함
  final double maxBlank;
  const GapCompress(this.label, this.maxBlank);

  static GapCompress parse(String? s) =>
      GapCompress.values.where((e) => e.name == s).firstOrNull ?? off;
}

/// 분석 결과: 원본 대비 남길 세로 구간들 (0~1, 위에서부터 순서대로)
@immutable
class GapLayout {
  /// 원본 높이 / 폭
  final double aspect;

  /// 남길 구간 [start, end) (0~1)
  final List<(double, double)> keep;
  const GapLayout(this.aspect, this.keep);

  /// 줄이지 않음
  factory GapLayout.full(double aspect) => GapLayout(aspect, const [(0, 1)]);

  /// 남는 높이 비율 (0~1)
  double get keptFraction =>
      keep.fold(0.0, (s, r) => s + (r.$2 - r.$1));

  bool get trimmed => keptFraction < 0.999;

  /// 원본 높이 비율 [y] 위쪽에서 잘려 나간 양 (원본 높이 비율). 스크롤 위치 보정용.
  double removedAbove(double y) {
    var removed = 0.0, last = 0.0;
    for (final (a, b) in keep) {
      if (a >= y) {
        removed += y - last;
        return removed.clamp(0, 1);
      }
      removed += a - last;
      if (y < b) return removed;
      last = b;
    }
    removed += (y - last).clamp(0, 1);
    return removed;
  }
}

/// 줄 단위 빈 줄 판정 · 압축 구간 계산 (순수 함수 · 테스트용)
///
/// [rgba]: width × height RGBA. 한 줄의 모든 화소가 그 줄 첫 화소와 [tolerance] 이내면 빈 줄.
/// [maxBlank]: 남길 최대 빈 구간 (폭 대비). [minRun]: 이보다 짧은 빈 구간(폭 대비)은 손대지 않음.
GapLayout computeGapLayout(Uint8List rgba, int width, int height,
    {required double maxBlank, double minRun = 0.04, int tolerance = 10}) {
  final aspect = width == 0 ? 1.0 : height / width;
  if (maxBlank <= 0 || width == 0 || height == 0) {
    return GapLayout.full(aspect);
  }
  bool blank(int y) {
    final o = y * width * 4;
    final r0 = rgba[o], g0 = rgba[o + 1], b0 = rgba[o + 2];
    for (var x = 1; x < width; x++) {
      final i = o + x * 4;
      if ((rgba[i] - r0).abs() > tolerance ||
          (rgba[i + 1] - g0).abs() > tolerance ||
          (rgba[i + 2] - b0).abs() > tolerance) {
        return false;
      }
    }
    return true;
  }

  final maxRows = (maxBlank * width).round();
  final minRows = (minRun * width).round().clamp(1, 1 << 30);
  final keep = <(int, int)>[];
  var cursor = 0; // 다음 남길 구간 시작
  var y = 0;
  while (y < height) {
    if (!blank(y)) {
      y++;
      continue;
    }
    final start = y;
    while (y < height && blank(y)) {
      y++;
    }
    final end = y; // [start, end) 빈 구간
    final run = end - start;
    if (run < minRows) continue;
    final edgeTop = start == 0, edgeBottom = end == height;
    // 잘라낼 구간 [cs, ce). 안쪽 여백은 가운데를 잘라 위아래로 나눠 남기고,
    // 쪽 끝 여백은 절반만 (다음 쪽 여백과 이어지면 합쳐서 한 번 분량)
    final int cs, ce;
    if (edgeTop && edgeBottom) {
      // 통째로 빈 쪽(간격용 그림) → 한 번 분량만
      cs = maxRows;
      ce = end;
    } else if (edgeTop) {
      cs = 0;
      ce = end - maxRows ~/ 2;
    } else if (edgeBottom) {
      cs = start + maxRows ~/ 2;
      ce = end;
    } else {
      cs = start + maxRows ~/ 2;
      ce = end - (maxRows - maxRows ~/ 2);
    }
    if (ce <= cs) continue;
    if (cs > cursor) keep.add((cursor, cs));
    cursor = ce;
  }
  if (cursor < height) keep.add((cursor, height));
  if (keep.isEmpty) keep.add((0, height)); // 전부 빈 쪽은 그대로
  return GapLayout(aspect, [
    for (final (a, b) in keep) (a / height, b / height),
  ]);
}

/// 쪽 그림 하나 분석 (작게 디코드 → 줄 판정). 실패하면 줄이지 않음.
Future<GapLayout?> analyzeGap(Uint8List bytes, GapCompress mode,
    {int sampleWidth = 64}) async {
  if (mode == GapCompress.off) return null;
  try {
    final buf = await ui.ImmutableBuffer.fromUint8List(bytes);
    final desc = await ui.ImageDescriptor.encoded(buf);
    final w = desc.width, h = desc.height;
    final codec = await desc.instantiateCodec(
        targetWidth: sampleWidth.clamp(8, w),
        targetHeight: (h * sampleWidth.clamp(8, w) / w).round().clamp(1, h));
    final frame = await codec.getNextFrame();
    final img = frame.image;
    final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    final sw = img.width, sh = img.height;
    img.dispose();
    codec.dispose();
    desc.dispose();
    buf.dispose();
    if (data == null) return null;
    final layout = computeGapLayout(data.buffer.asUint8List(), sw, sh,
        maxBlank: mode.maxBlank);
    return GapLayout(h / w, layout.keep);
  } catch (_) {
    return null;
  }
}

/// 세로 스크롤 쪽 하나: 분석이 끝나면 빈 구간을 줄인 조각들로, 그 전엔 원본 그대로.
/// 분석이 끝나 높이가 줄어들 때 이 쪽이 화면 위로 일부 지나가 있었다면, 줄어든 만큼
/// 스크롤 위치를 보정해 보던 곳이 튀지 않아요.
class GapTrimmedPage extends StatefulWidget {
  final BookPage page;
  final GapCompress mode;

  /// 결과 기억용 (작품 경로 + 쪽 번호)
  final String cacheKey;
  final Widget Function(BuildContext context) fallback;

  const GapTrimmedPage({
    super.key,
    required this.page,
    required this.mode,
    required this.cacheKey,
    required this.fallback,
  });

  static final Map<String, GapLayout?> _cache = {};

  @visibleForTesting
  static void debugSeed(String key, GapLayout? layout) => _cache[key] = layout;

  @visibleForTesting
  static void debugClear() => _cache.clear();

  @override
  State<GapTrimmedPage> createState() => _GapTrimmedPageState();
}

class _GapTrimmedPageState extends State<GapTrimmedPage> {
  GapLayout? _layout;

  String get _key => '${widget.cacheKey}#${widget.mode.name}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(GapTrimmedPage old) {
    super.didUpdateWidget(old);
    if (old.mode != widget.mode || old.cacheKey != widget.cacheKey) {
      _layout = null;
      _load();
    }
  }

  Future<void> _load() async {
    if (widget.mode == GapCompress.off) return;
    if (GapTrimmedPage._cache.containsKey(_key)) {
      _layout = GapTrimmedPage._cache[_key];
      return;
    }
    final key = _key;
    final pg = widget.page;
    final bytes = pg.bytes ?? await pg.file!.readAsBytes();
    final l = await analyzeGap(bytes, widget.mode);
    GapTrimmedPage._cache[key] = l;
    if (!mounted || key != _key) return;
    _apply(l);
  }

  /// 결과 반영 + 이 쪽이 화면 위로 지나가 있으면 줄어든 만큼 스크롤 보정
  void _apply(GapLayout? l) {
    if (l == null || !l.trimmed) {
      setState(() => _layout = l);
      return;
    }
    double correction = 0;
    final box = context.findRenderObject() as RenderBox?;
    final scrollable = Scrollable.maybeOf(context);
    final vp = scrollable?.context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && vp != null && vp.attached) {
      final top = box.localToGlobal(Offset.zero, ancestor: vp).dy;
      if (top < 0 && box.size.height > 0) {
        final above = (-top / box.size.height).clamp(0.0, 1.0);
        correction = l.removedAbove(above) * box.size.height;
      }
    }
    // 줄어든 뒤엔 스크롤 끝이 당겨져 위치가 먼저 잘릴 수 있어서, 바뀌기 전 위치로 계산해요
    final pos = scrollable?.position;
    final before = pos != null && pos.hasPixels ? pos.pixels : null;
    setState(() => _layout = l);
    if (correction > 0.5 && pos != null && before != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (pos.hasPixels) {
          pos.jumpTo((before - correction)
              .clamp(pos.minScrollExtent, pos.maxScrollExtent));
        }
      });
    }
  }

  ImageProvider get _provider => widget.page.file != null
      ? FileImage(widget.page.file!)
      : MemoryImage(widget.page.bytes!);

  @override
  Widget build(BuildContext context) {
    final l = _layout;
    if (widget.mode == GapCompress.off || l == null || !l.trimmed) {
      return widget.fallback(context);
    }
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      final fullH = w * l.aspect;
      final image = Image(
          image: _provider, width: w, height: fullH, fit: BoxFit.fill,
          gaplessPlayback: true);
      return Column(
        key: const ValueKey('gap-trimmed'),
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (a, b) in l.keep)
            SizedBox(
              width: w,
              height: (b - a) * fullH,
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: fullH,
                  maxHeight: fullH,
                  child: Transform.translate(
                      offset: Offset(0, -a * fullH), child: image),
                ),
              ),
            ),
        ],
      );
    });
  }
}
