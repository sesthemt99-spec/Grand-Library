import 'package:material_ui/material_ui.dart';

import '../web/adblock.dart';
import '../web/adblock_store.dart';

/// 사이트(도메인)별 광고 차단 · 우회 규칙 편집기.
/// [urlOrDomain]: 서비스 주소나 지금 보는 페이지 주소, 또는 도메인
Future<void> showAdblockRulesSheet(BuildContext context, String urlOrDomain,
    {String? title}) {
  final key = AdBlockConfig.domainKey(urlOrDomain);
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => AdblockRulesEditor(
          domainKey: key,
          title: title,
          sampleUrl: urlOrDomain.contains('://') ? urlOrDomain : null,
          scrollController: scroll,
        ),
      ),
    ),
  );
}

class AdblockRulesEditor extends StatefulWidget {
  final String domainKey;
  final String? title;
  final String? sampleUrl;
  final ScrollController? scrollController;

  const AdblockRulesEditor({
    super.key,
    required this.domainKey,
    this.title,
    this.sampleUrl,
    this.scrollController,
  });

  @override
  State<AdblockRulesEditor> createState() => _AdblockRulesEditorState();
}

/// 켜기/끄기: 전역 따름 · 이 사이트 켬 · 이 사이트 예외
enum _OnOff { global, on, off }

/// 우회 강도: 전역 따름 · 끄기 · 기본 · 강화
enum _Preset { global, off, basic, strong }

class _AdblockRulesEditorState extends State<AdblockRulesEditor> {
  final store = AdBlockStore.instance;
  late final DomainBlockSettings _orig = store.domain(widget.domainKey);
  late _OnOff _onOff = switch (_orig.enabled) {
    null => _OnOff.global,
    true => _OnOff.on,
    false => _OnOff.off,
  };
  late _Preset _preset = switch (_orig.level) {
    null => _Preset.global,
    BypassLevel.off => _Preset.off,
    BypassLevel.basic => _Preset.basic,
    BypassLevel.strong => _Preset.strong,
  };
  late final _blocks =
      TextEditingController(text: _orig.extraBlocks.join('\n'));
  late final _selectors =
      TextEditingController(text: _orig.hideSelectors.join('\n'));
  late final _allow = TextEditingController(text: _orig.allowPaths.join('\n'));
  late final _test = TextEditingController(
      text: widget.sampleUrl ?? 'https://${widget.domainKey}/');

  @override
  void dispose() {
    _blocks.dispose();
    _selectors.dispose();
    _allow.dispose();
    _test.dispose();
    super.dispose();
  }

  DomainBlockSettings get _draft => DomainBlockSettings(
        enabled: switch (_onOff) {
          _OnOff.global => null,
          _OnOff.on => true,
          _OnOff.off => false,
        },
        level: switch (_preset) {
          _Preset.global => null,
          _Preset.off => BypassLevel.off,
          _Preset.basic => BypassLevel.basic,
          _Preset.strong => BypassLevel.strong,
        },
        extraBlocks: parseLines(_blocks.text),
        hideSelectors: parseLines(_selectors.text),
        allowPaths: parseLines(_allow.text),
      );

  /// 지금 고친 내용(저장 전)으로 시험
  String _testResult() {
    final url = _test.text.trim();
    if (url.isEmpty) return '';
    final cfg = store.config
        .copyWith(domains: {...store.config.domains, widget.domainKey: _draft});
    final pageKey = AdBlockConfig.domainKey(url);
    // 이 사이트의 페이지로 열었을 때의 규칙 / 이 주소를 요청했을 때 막히는지
    final pagePolicy = cfg.policyFor(
        pageKey == widget.domainKey ? url : 'https://${widget.domainKey}/');
    final asPage = cfg.policyFor(url);
    final reason = blockReason(url, pagePolicy);
    final lines = <String>[
      if (pageKey == widget.domainKey)
        '이 페이지에서: ${asPage.level.label} 단계 (${asPage.reason})',
      reason == null ? '이 주소 요청: 허용' : '이 주소 요청: 차단 (일치: $reason)',
      '숨기는 선택자 ${pagePolicy.selectors.length}개 적용',
    ];
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final g = store.config;
    InputDecoration box(String label, String hint) => InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
          isDense: true,
          alignLabelWithHint: true,
        );
    return ListenableBuilder(
      listenable: Listenable.merge([_blocks, _selectors, _allow, _test]),
      builder: (context, _) => ListView(
        controller: widget.scrollController,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text('${widget.title ?? widget.domainKey} 광고 차단 · 우회',
              style: text.titleMedium),
          Text(
              '도메인 ${widget.domainKey} (하위 도메인 포함) · '
              '전역: ${g.enabled ? g.level.label : '꺼짐'}',
              style: text.bodySmall),
          const SizedBox(height: 14),
          Text('이 사이트에서 광고 차단', style: text.labelLarge),
          const SizedBox(height: 6),
          SegmentedButton<_OnOff>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _OnOff.global, label: Text('전역 따름')),
              ButtonSegment(value: _OnOff.on, label: Text('켬')),
              ButtonSegment(value: _OnOff.off, label: Text('예외 (끔)')),
            ],
            selected: {_onOff},
            onSelectionChanged: (v) => setState(() => _onOff = v.first),
          ),
          const SizedBox(height: 14),
          Text('우회 강도 프리셋', style: text.labelLarge),
          const SizedBox(height: 6),
          SegmentedButton<_Preset>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _Preset.global, label: Text('전역')),
              ButtonSegment(value: _Preset.off, label: Text('끄기')),
              ButtonSegment(value: _Preset.basic, label: Text('기본')),
              ButtonSegment(value: _Preset.strong, label: Text('강화')),
            ],
            selected: {_preset},
            onSelectionChanged: (v) => setState(() => _preset = v.first),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              switch (_preset) {
                _Preset.global => '전역 단계(${g.level.label})를 따라요.',
                _Preset.off => '이 사이트에서는 아무것도 막지 않아요.',
                _Preset.basic =>
                  '광고·트래커 주소, 광고 자리, 누르지 않은 새 창, 저절로 열리는 앱 링크를 막아요.',
                _Preset.strong =>
                  '기본 + 열리자마자 다른 사이트로 넘기는 리다이렉트 막기, 광고 페이지에서 바로 되돌아오기, '
                      '다른 사이트 새 창은 묻기, 광고 차단 안내 막 숨기기.',
              },
              style: text.bodySmall,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _blocks,
            minLines: 2,
            maxLines: 6,
            decoration: box('더 막을 도메인 · 키워드 (한 줄에 하나)',
                'ads.example.com\npopunder\n# 점이 있으면 도메인, 없으면 주소 키워드(3자 이상)'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _selectors,
            minLines: 2,
            maxLines: 6,
            decoration: box('숨길 CSS 선택자 (한 줄에 하나)',
                '.top-banner\n#floating-ad\ndiv[data-sponsor]'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _allow,
            minLines: 1,
            maxLines: 4,
            decoration: box('차단하지 않을 경로 (앞부분 일치, 한 줄에 하나)', '/login\n/payment'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _test,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: '시험해 볼 주소 (페이지 또는 광고 주소)',
              prefixIcon: Icon(Icons.science_outlined),
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_testResult(), style: TextStyle(color: cs.primary)),
          ),
          const SizedBox(height: 16),
          Row(children: [
            TextButton(
              onPressed: () {
                store.removeDomain(widget.domainKey);
                Navigator.pop(context);
              },
              child: const Text('이 사이트 규칙 지우기'),
            ),
            const Spacer(),
            FilledButton(
              onPressed: () {
                store.setDomain(widget.domainKey, _draft);
                Navigator.pop(context);
              },
              child: const Text('저장'),
            ),
          ]),
        ],
      ),
    );
  }
}
