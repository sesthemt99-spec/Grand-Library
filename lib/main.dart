import 'package:material_ui/material_ui.dart';

import 'app_info.dart';
import 'novel/novel_settings.dart';
import 'reader/display_presets.dart';
import 'reader/library_store.dart';
import 'reader/reader_settings.dart';
import 'screens/home_screen.dart';
import 'security/app_lock.dart';
import 'web/adblock_store.dart';
import 'store.dart';
import 'update/update_flow.dart';
import 'web/bookmark_updates.dart';
import 'features/manga_translation/translation_settings.dart';
import 'features/novel_translation/novel_translation_settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = AppStore();
  await store.load();
  await ReaderSettings.instance.load();
  await LibraryStore.instance.load();
  await NovelSettings.instance.load();
  await AdBlockStore.instance.load();
  await DisplayPresets.instance.load(); // 소설 설정 다음 (지금 값 이어받기)
  await BookmarkUpdates.instance.load();
  await TranslationSettings.instance
      .load(); // 만화 번역 (lib/features/manga_translation)
  await NovelTranslationSettings.instance
      .load(); // 소설 번역 (lib/features/novel_translation)
  runApp(ToonHubApp(store: store));
}

class ToonHubApp extends StatefulWidget {
  final AppStore store;
  const ToonHubApp({super.key, required this.store});

  @override
  State<ToonHubApp> createState() => _ToonHubAppState();
}

class _ToonHubAppState extends State<ToonHubApp> {
  ThemeMode _mode = ThemeMode.system;
  final _nav = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _mode = widget.store.themeMode;
    widget.store.addListener(_onStore);
    // 새 버전 확인: 첫 화면이 뜬 뒤 백그라운드에서 (실패해도 조용히)
    WidgetsBinding.instance
        .addPostFrameCallback((_) => UpdateFlow.scheduleStartupCheck(_nav));
  }

  void _onStore() {
    if (widget.store.themeMode != _mode) {
      setState(() => _mode = widget.store.themeMode);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF00B860);
    return MaterialApp(
      title: appName,
      navigatorKey: _nav,
      debugShowCheckedModeBanner: false,
      themeMode: _mode,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: seed,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      // 화면 형태(커버 · 펼침 · 태블릿 세로/가로)를 지켜보며 글자 · 여백 프리셋 적용
      builder: (context, child) =>
          DisplayProfileObserver(child: AppLockGate(child: child!)),
      home: HomeScreen(store: widget.store),
    );
  }
}
