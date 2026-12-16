import 'package:material_ui/material_ui.dart';

import '../app_info.dart';
import '../models.dart';
import '../reader/library_screen.dart';
import '../reader/reader_settings.dart';
import '../store.dart';
import '../web/url_utils.dart';
import '../web/adblock.dart';
import '../web/adblock_store.dart';
import 'adblock_rules_sheet.dart';
import 'bookmarks_page.dart';
import 'settings_screen.dart';
import 'site_rules_sheet.dart';
import 'split_view.dart';
import 'viewer_screen.dart';

class HomeScreen extends StatefulWidget {
  final AppStore store;
  const HomeScreen({super.key, required this.store});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  AppStore get store => widget.store;

  static const _destinations = [
    (Icons.grid_view_outlined, Icons.grid_view, '서비스'),
    (Icons.bookmarks_outlined, Icons.bookmarks, '북마크'),
    (Icons.history_outlined, Icons.history, '최근 기록'),
    (Icons.collections_bookmark_outlined, Icons.collections_bookmark, '서재'),
  ];

  /// 2단 보기 오른쪽 칸
  final _detailKey = GlobalKey<NavigatorState>();

  /// 지금 2단으로 보이는지 (설정 켬 + 넓은 화면 + 북마크 · 서재 탭)
  bool _splitActive(BuildContext context) =>
      ReaderSettings.instance.splitView &&
      (_tab == 1 || _tab == 3) &&
      splitViewAvailable(
          MediaQuery.sizeOf(context), MediaQuery.displayFeaturesOf(context));

  void _open(Site site, String url) {
    final route = MaterialPageRoute<void>(
      builder: (_) => ViewerScreen(
        store: store,
        site: site,
        initialUrl: url,
        // '돌아가기' 버튼에 보일 이전 화면 이름
        returnLabel: switch (_tab) {
          0 => '서비스 목록',
          1 => '북마크',
          2 => '최근 기록',
          _ => '서재',
        },
      ),
    );
    final detail = _splitActive(context) ? _detailKey.currentState : null;
    detail != null
        ? detail.pushAndRemoveUntil(route, (r) => r.isFirst)
        : Navigator.of(context).push(route);
  }

  Site _siteFor(String id, String url) =>
      store.siteById(id) ??
      Site(id: id, name: Uri.tryParse(url)?.host ?? id, url: url);

  IconData get _themeIcon => switch (store.themeMode) {
        ThemeMode.light => Icons.light_mode,
        ThemeMode.dark => Icons.dark_mode,
        ThemeMode.system => Icons.brightness_auto,
      };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, ReaderSettings.instance]),
      builder: (context, _) {
        final wide = MediaQuery.sizeOf(context).width >= 720;
        final split = _splitActive(context);
        final canSplit = (_tab == 1 || _tab == 3) &&
            splitViewAvailable(MediaQuery.sizeOf(context),
                MediaQuery.displayFeaturesOf(context));
        final list = switch (_tab) {
          0 => _sitesPage(),
          1 => BookmarksPage(
              store: store,
              onOpenWeb: (e, url) => _open(_siteFor(e.siteId, e.url), url),
              siteName: (e) => _siteFor(e.siteId, e.url).name,
              siteColor: (e) => Color(_siteFor(e.siteId, e.url).color),
            ),
          2 => _entryList(
              store.history,
              empty: '아직 본 기록이 없어요.',
            ),
          _ => const LibraryPage(),
        };
        // 넓은 화면 2단: 왼쪽 목록 고정 + 오른쪽 뷰어 칸
        final body = !split
            ? list
            : SplitDetailScope(
                navigatorKey: _detailKey,
                child: LayoutBuilder(
                  builder: (context, c) => Row(children: [
                    SizedBox(width: splitListWidth(c.maxWidth), child: list),
                    const VerticalDivider(width: 1),
                    Expanded(
                        child: SplitDetailPane(
                            key: const Key('split-detail'),
                            navigatorKey: _detailKey)),
                  ]),
                ),
              );

        final appBar = AppBar(
          // 첫 탭(서비스)은 앱 이름 '대도서관 · Grand Library'
          title: Text(_destinations[_tab].$3 == '서비스'
              ? appFullName
              : _destinations[_tab].$3),
          actions: [
            if (canSplit)
              IconButton(
                key: const Key('home-split-toggle'),
                tooltip: split ? '2단 보기 끄기' : '2단 보기 (왼쪽 목록 + 오른쪽 뷰어)',
                isSelected: split,
                icon: const Icon(Icons.vertical_split_outlined),
                selectedIcon: const Icon(Icons.vertical_split),
                onPressed: () => ReaderSettings.instance
                    .update((s) => s.splitView = !s.splitView),
              ),
            if (_tab == 2 && store.history.isNotEmpty)
              IconButton(
                tooltip: '기록 모두 지우기',
                icon: const Icon(Icons.delete_sweep_outlined),
                onPressed: _confirmClearHistory,
              ),
            IconButton(
              tooltip: '테마 바꾸기',
              icon: Icon(_themeIcon),
              onPressed: store.cycleTheme,
            ),
            IconButton(
              tooltip: '설정',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => SettingsScreen(store: store))),
            ),
          ],
        );

        final fab = _tab == 0
            ? FloatingActionButton.extended(
                onPressed: _addSiteDialog,
                icon: const Icon(Icons.add),
                label: const Text('서비스 추가'),
              )
            : _tab == 3
                ? FloatingActionButton.extended(
                    onPressed: () => showOpenBookSheet(context),
                    icon: const Icon(Icons.add),
                    label: const Text('파일 열기'),
                  )
                : null;

        if (wide) {
          return Scaffold(
            appBar: appBar,
            floatingActionButton: fab,
            body: Row(children: [
              NavigationRail(
                selectedIndex: _tab,
                onDestinationSelected: (i) => setState(() => _tab = i),
                labelType: NavigationRailLabelType.all,
                destinations: [
                  for (final d in _destinations)
                    NavigationRailDestination(
                      icon: Icon(d.$1),
                      selectedIcon: Icon(d.$2),
                      label: Text(d.$3),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ]),
          );
        }
        return Scaffold(
          appBar: appBar,
          floatingActionButton: fab,
          body: body,
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: [
              for (final d in _destinations)
                NavigationDestination(
                  icon: Icon(d.$1),
                  selectedIcon: Icon(d.$2),
                  label: d.$3,
                ),
            ],
          ),
        );
      },
    );
  }

  // ---------------- 서비스 그리드 ----------------
  Widget _sitesPage() {
    final sites = store.sites;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 280,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 1.15,
      ),
      itemCount: sites.length,
      itemBuilder: (context, i) => _siteCard(sites[i]),
    );
  }

  Widget _siteCard(Site site) {
    final color = Color(site.color);
    final onColor =
        color.computeLuminance() > 0.5 ? Colors.black87 : Colors.white;
    final resume = store.lastUrl[site.id];
    final theme = Theme.of(context);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(site, site.url),
        onLongPress: () => _siteMenu(site),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                color: color,
                padding: const EdgeInsets.all(14),
                alignment: Alignment.bottomLeft,
                child: Text(
                  site.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: onColor,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 6, 6),
              child: Row(children: [
                Expanded(
                  child: Text(
                    site.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                if (resume != null)
                  TextButton.icon(
                    onPressed: () => _open(site, resume),
                    icon: const Icon(Icons.play_arrow, size: 18),
                    label: const Text('이어보기'),
                  )
                else
                  const SizedBox(height: 40),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- 책갈피 / 기록 목록 ----------------
  Widget _entryList(
    List<PageEntry> items, {
    required String empty,
    void Function(PageEntry)? onDelete,
  }) {
    if (items.isEmpty) {
      return Center(
        child: Text(empty,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: items.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final e = items[i];
        final site = _siteFor(e.siteId, e.url);
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: Color(site.color),
            child: Text(
              site.name.characters.first,
              style: TextStyle(
                color: Color(site.color).computeLuminance() > 0.5
                    ? Colors.black87
                    : Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          title: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${site.name} · ${_ago(e.time)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: onDelete == null
              ? null
              : IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: '삭제',
                  onPressed: () => onDelete(e),
                ),
          onTap: () => _open(site, e.url),
        );
      },
    );
  }

  String _ago(int ms) {
    final d =
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (d.inMinutes < 1) return '방금';
    if (d.inHours < 1) return '${d.inMinutes}분 전';
    if (d.inDays < 1) return '${d.inHours}시간 전';
    if (d.inDays < 30) return '${d.inDays}일 전';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.year}.${t.month}.${t.day}';
  }

  // ---------------- 다이얼로그 ----------------
  Future<void> _addSiteDialog() async {
    final name = TextEditingController();
    final url = TextEditingController(text: 'https://');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('서비스 추가'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: name,
            autofocus: true,
            decoration: const InputDecoration(labelText: '이름'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: url,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: '주소 (https://...)'),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('추가')),
        ],
      ),
    );
    if (ok != true) return;
    final u = normalizeUserUrl(url.text);
    final parsed = u == null ? null : Uri.parse(u);
    if (u == null || parsed == null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('주소를 확인해 주세요.')));
      }
      return;
    }
    store.addSite(name.text.trim().isEmpty ? parsed.host : name.text.trim(), u);
  }

  /// 서비스 카드 길게 누르기: 주소 규칙 · (직접 추가한 서비스) 삭제
  Future<void> _siteMenu(Site site) async {
    final rules = store.rulesFor(site.id);
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.rule),
            title: const Text('회차 · 목록 주소 규칙'),
            subtitle: Text(rules == null ? '기본 규칙 사용 중' : '직접 정한 규칙 사용 중'),
            onTap: () => Navigator.pop(ctx, 'rules'),
          ),
          ListTile(
            leading: const Icon(Icons.shield_outlined),
            title: const Text('광고 차단 · 우회 규칙'),
            subtitle: Text(AdBlockStore.instance
                    .domain(AdBlockConfig.domainKey(site.url))
                    .isDefault
                ? '전역 설정 사용 중'
                : '이 사이트 규칙 사용 중'),
            onTap: () => Navigator.pop(ctx, 'adblock'),
          ),
          if (site.custom)
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('서비스 삭제'),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
        ]),
      ),
    );
    if (!mounted) return;
    if (v == 'rules') await showSiteRulesSheet(context, store, site);
    if (v == 'adblock' && mounted) {
      await showAdblockRulesSheet(context, site.url, title: site.name);
    }
    if (v == 'delete') await _confirmRemoveSite(site);
  }

  Future<void> _confirmRemoveSite(Site site) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${site.name} 삭제'),
        content: const Text('이 서비스를 목록에서 지울까요?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('삭제')),
        ],
      ),
    );
    if (ok == true) store.removeSite(site.id);
  }

  Future<void> _confirmClearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('기록 지우기'),
        content: const Text('최근 기록과 이어보기 위치를 모두 지울까요?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('지우기')),
        ],
      ),
    );
    if (ok == true) store.clearHistory();
  }
}
