import 'package:material_ui/material_ui.dart';

import '../../../assist/viewer_sheet.dart';

import '../manga_translation.dart';

export 'bubble_overlay.dart';
export 'ondemand_badge.dart';

/// 지금 화면에 보이는 쪽 (0부터) + 원본 파일 이름
class VisiblePage {
  final int index;
  final String? fileName;
  const VisiblePage(this.index, [this.fileName]);
}

/// 그림 위 번역 패널. 번역 파일에 말풍선 좌표가 없어서 말풍선 위에 겹치지 않고 패널로 보여 줘요.
/// - 폰: 아래쪽 패널 (메뉴가 보이면 그 위로)
/// - 태블릿: 아래쪽 가운데, 최대 폭 560
/// - 넓은 화면(840dp 이상, PC): 오른쪽 세로 패널 폭 360
/// 패널 밖은 터치가 그대로 그림으로 가요.
class TranslationOverlay extends StatefulWidget {
  final TranslationSession session;
  final List<VisiblePage> pages;

  /// 뷰어 아래쪽에 떠 있는 것: 메뉴가 보이면 하단 컨트롤 바, 숨기면 작은 쪽 표시(28-29 / 41).
  /// 높이는 시스템 하단 영역을 뺀 값 — 시스템 영역(viewPadding.bottom)은 여기서 더해요.
  final SheetBottomBar bottomBar;

  /// 위 앱 바 높이 (넓은 화면 패널용)
  final double topInset;

  /// 말풍선 오버레이용: 보이는 쪽들이 놓인 칸과 그림 크기 (비어 있으면 패널로)
  final List<PageSlot> slots;

  /// 핀치 줌 · 팬 행렬 (InteractiveViewer)
  final Matrix4? transform;

  /// 쪽을 넘기는 도중이면 false → 말풍선을 잠시 숨겨요
  final bool stable;

  /// 번역이 없는 쪽에 "실시간 번역" 버튼을 보여 줄 때 (실시간 보조 번역이 켜져 있을 때만)
  final void Function(VisiblePage page)? onRequestOnDemand;

  const TranslationOverlay({
    super.key,
    required this.session,
    required this.pages,
    this.bottomBar = SheetBottomBar.none,
    this.topInset = 0,
    this.slots = const [],
    this.transform,
    this.stable = true,
    this.onRequestOnDemand,
  });

  @override
  State<TranslationOverlay> createState() => _TranslationOverlayState();
}

class _TranslationOverlayState extends State<TranslationOverlay> {
  TranslationSession get session => widget.session;
  List<VisiblePage> get pages => widget.pages;

  @override
  void initState() {
    super.initState();
    _preload();
  }

  @override
  void didUpdateWidget(TranslationOverlay old) {
    super.didUpdateWidget(old);
    _preload();
  }

  /// 보이는 쪽의 실시간 번역 캐시만 읽어 둬요 (엔진은 부르지 않음)
  void _preload() {
    for (final v in pages) {
      if (session.canAskOnDemand(v.index, fileName: v.fileName)) {
        session.preloadOnDemand(v.index);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([session, session.settings]),
        builder: (context, _) {
          if (!session.overlayOn) return const SizedBox.shrink();
          final mode = session.settings.overlayMode;
          final bubbles = <BubblePage>[];
          final panel = <PageTranslation>[];
          // 번역이 하나도 없는 쪽: 실시간 보조 번역이 켜져 있으면 바로 누를 버튼
          final ask = <VisiblePage>[];
          for (final v in pages) {
            final pt = session.pageFor(v.index, fileName: v.fileName);
            if (pt == null) {
              if (widget.onRequestOnDemand != null &&
                  session.settings.onDemand &&
                  session.canAskOnDemand(v.index, fileName: v.fileName)) {
                ask.add(v);
              }
              continue;
            }
            final slot =
                widget.slots.where((s) => s.index == v.index).firstOrNull;
            final size = slot?.imageSize;
            final placeable = mode != TranslationOverlayMode.panel &&
                pt.hasBoxes &&
                slot != null &&
                size != null &&
                widget.transform != null;
            if (!placeable) {
              panel.add(pt); // 좌표 없음 · 검출 실패 · 패널 모드 → 하단 패널
              continue;
            }
            if (widget.stable) {
              bubbles.add(
                  BubblePage(pt, containRect(size, slot.slot, slot.alignment)));
            }
            if (mode == TranslationOverlayMode.badges) {
              panel.add(pt); // 배지 번호와 같은 순서로 패널에도
            } else {
              final rest = [
                for (final l in pt.lines)
                  if (l.box == null) l
              ];
              if (rest.isNotEmpty) panel.add(pt.copyWith(lines: rest));
            }
          }
          if (bubbles.isEmpty && panel.isEmpty && ask.isEmpty) {
            return const SizedBox.shrink();
          }
          final numbered = mode == TranslationOverlayMode.badges;
          return Stack(children: [
            if (bubbles.isNotEmpty)
              Positioned.fill(
                child: BubbleLayer(
                  key: const Key('mt-bubble-layer'),
                  pages: bubbles,
                  transform: widget.transform!,
                  mode: mode,
                ),
              ),
            if (panel.isNotEmpty || ask.isNotEmpty)
              Positioned.fill(
                  child: _panelLayout(panel, numbered: numbered, ask: ask)),
          ]);
        },
      );

  Widget _panelLayout(List<PageTranslation> shown,
          {bool numbered = false, List<VisiblePage> ask = const []}) =>
      LayoutBuilder(builder: (context, c) {
        final layout = translationLayoutFor(c.maxWidth);
        // 아래 = 24 + 떠 있는 바(보일 때) + 시스템 하단 영역 — 보기 설정 · 번역 시트와 같은 계산
        final bottom = viewerBottomGap(context, widget.bottomBar);
        final body = _Panel(
          pages: shown,
          multi: pages.length > 1,
          numbered: numbered,
          ask: ask,
          requesting: session.requesting,
          onAsk: widget.onRequestOnDemand,
        );
        switch (layout) {
          case TranslationLayout.wide:
            final h = overlayMaxHeight(
                available: c.maxHeight,
                topInset: widget.topInset,
                bottomInset: bottom,
                factor: 1);
            return Align(
              alignment: Alignment.bottomRight,
              child: Padding(
                padding: EdgeInsets.fromLTRB(0, 0, 8, bottom),
                child: SizedBox(
                  key: const Key('mt-overlay-wide'),
                  width: 360,
                  height: h,
                  child: body,
                ),
              ),
            );
          case TranslationLayout.tablet:
          case TranslationLayout.phone:
            final tablet = layout == TranslationLayout.tablet;
            return Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.fromLTRB(8, 0, 8, bottom),
                child: ConstrainedBox(
                  key: Key(tablet ? 'mt-overlay-tablet' : 'mt-overlay-phone'),
                  constraints: BoxConstraints(
                    maxWidth: tablet ? 560 : double.infinity,
                    // 화면 비율 한도와, 위 · 아래를 비키고 남은 높이 중 작은 쪽
                    maxHeight: overlayMaxHeight(
                        available: c.maxHeight,
                        topInset: widget.topInset,
                        bottomInset: bottom,
                        factor: tablet ? 0.3 : 0.35),
                  ),
                  child: body,
                ),
              ),
            );
        }
      });
}

class _Panel extends StatelessWidget {
  final List<PageTranslation> pages;
  final bool multi;

  /// 컷 번호 배지 모드: 줄 앞에 배지와 같은 번호
  final bool numbered;
  final List<VisiblePage> ask;
  final Set<int> requesting;
  final void Function(VisiblePage)? onAsk;
  const _Panel({
    required this.pages,
    required this.multi,
    this.numbered = false,
    this.ask = const [],
    this.requesting = const {},
    this.onAsk,
  });

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        // 긴 대사는 패널 안에서 스크롤
        child: ListView(
          key: const Key('mt-overlay-list'),
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          children: [
            for (final pt in pages) ...[
              PageHeader(pt, showPageNumber: multi),
              for (final (i, l) in pt.lines.indexed)
                numbered && l.box != null
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 4, right: 6),
                              child: Text('${_boxNumber(pt, i)}',
                                  key: Key(
                                      'mt-panel-num-${pt.page}-${_boxNumber(pt, i)}'),
                                  style: const TextStyle(
                                      color: Color(0xFF8BD5A8),
                                      fontWeight: FontWeight.w700)),
                            ),
                            Expanded(child: LineTile(l)),
                          ])
                    : LineTile(l),
              if (multi && pt != pages.last)
                const Divider(color: Colors.white24),
            ],
            for (final v in ask)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: requesting.contains(v.index)
                    ? Row(children: [
                        const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white70)),
                        const SizedBox(width: 8),
                        Text('${v.index + 1}쪽 번역 중…',
                            style: const TextStyle(color: Colors.white70)),
                      ])
                    : OutlinedButton.icon(
                        key: Key('mt-overlay-ask-${v.index}'),
                        style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white38),
                            visualDensity: VisualDensity.compact),
                        onPressed: onAsk == null ? null : () => onAsk!(v),
                        icon: const Icon(Icons.bolt, size: 16),
                        label: Text('${v.index + 1}쪽 실시간 번역 (1장)'),
                      ),
              ),
          ],
        ),
      );
}

/// [i]번째 줄의 배지 번호 (좌표가 있는 줄만 세요 — BubbleLayer와 같은 규칙)
int _boxNumber(PageTranslation pt, int i) {
  var n = 0;
  for (var k = 0; k <= i; k++) {
    if (pt.lines[k].box != null) n++;
  }
  return n;
}
