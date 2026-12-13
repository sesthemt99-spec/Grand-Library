import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../store.dart';
import '../web/history_nav.dart';

/// 서비스별 회차 / 목록 주소 규칙 편집.
/// '목록으로 돌아가기'와 북마크의 '마지막 본 화' 연결에 쓰여요.
/// 기본 서비스는 앱이 이미 아는 규칙이 있고, 여기 적은 규칙이 먼저예요.
Future<void> showSiteRulesSheet(
    BuildContext context, AppStore store, Site site) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: _SiteRulesEditor(store: store, site: site),
    ),
  );
}

class _SiteRulesEditor extends StatefulWidget {
  final AppStore store;
  final Site site;
  const _SiteRulesEditor({required this.store, required this.site});

  @override
  State<_SiteRulesEditor> createState() => _SiteRulesEditorState();
}

class _SiteRulesEditorState extends State<_SiteRulesEditor> {
  late final _episode = TextEditingController(
      text: widget.store.siteRules[widget.site.id]?.episode);
  late final _list =
      TextEditingController(text: widget.store.siteRules[widget.site.id]?.list);
  final _test = TextEditingController();

  @override
  void dispose() {
    _episode.dispose();
    _list.dispose();
    _test.dispose();
    super.dispose();
  }

  SiteRules get _rules => SiteRules(episode: _episode.text, list: _list.text);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([_episode, _list, _test]),
      builder: (context, _) {
        final epErr = SiteRules.validate(_episode.text);
        final listErr = SiteRules.validate(_list.text);
        final rules = _rules;
        final url = _test.text.trim();
        String? result;
        if (url.isNotEmpty) {
          final ep = isEpisodeUrl(url, rules: rules.isEmpty ? null : rules);
          final key = workKeyOf(url, rules: rules.isEmpty ? null : rules);
          result = '${ep ? '회차 화면' : '목록 · 탐색 화면'}'
              ' · 작품 키: ${key ?? '(찾지 못함)'}';
        }
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${widget.site.name} 주소 규칙', style: text.titleMedium),
                const SizedBox(height: 4),
                Text(
                  '회차(작품 내용을 보는) 화면과 작품 목록 화면을 구별하는 규칙이에요. '
                  '정규식으로 적고, 첫 번째 괄호 ( ) 부분이 작품 키가 돼요. '
                  '비워 두면 앱이 아는 기본 규칙을 써요.',
                  style: text.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _episode,
                  decoration: InputDecoration(
                    labelText: '회차 주소 규칙',
                    hintText: r'예: /series/(\d+)/episode/\d+',
                    errorText: epErr,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _list,
                  decoration: InputDecoration(
                    labelText: '목록 주소 규칙',
                    hintText: r'예: /series/(\d+)/?$',
                    errorText: listErr,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _test,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: '시험해 볼 주소 (붙여 넣기)',
                    prefixIcon: Icon(Icons.science_outlined),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (result != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(result, style: TextStyle(color: cs.primary)),
                  ),
                const SizedBox(height: 12),
                Row(children: [
                  TextButton(
                    onPressed: () {
                      _episode.clear();
                      _list.clear();
                    },
                    child: const Text('비우기 (기본 규칙)'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: epErr != null || listErr != null
                        ? null
                        : () {
                            widget.store.setSiteRules(widget.site.id, rules);
                            Navigator.pop(context);
                          },
                    child: const Text('저장'),
                  ),
                ]),
              ],
            ),
          ),
        );
      },
    );
  }
}
