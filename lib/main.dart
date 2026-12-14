import 'package:material_ui/material_ui.dart';

import 'app_info.dart';
import 'novel/novel_settings.dart';
import 'reader/library_store.dart';
import 'reader/reader_settings.dart';
import 'screens/home_screen.dart';
import 'security/app_lock.dart';
import 'web/adblock_store.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = AppStore();
  await store.load();
  await ReaderSettings.instance.load();
  await LibraryStore.instance.load();
  await NovelSettings.instance.load();
  await AdBlockStore.instance.load();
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

  @override
  void initState() {
    super.initState();
    _mode = widget.store.themeMode;
    widget.store.addListener(_onStore);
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
      debugShowCheckedModeBanner: false,
      themeMode: _mode,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: seed,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      builder: (context, child) => AppLockGate(child: child!),
      home: HomeScreen(store: widget.store),
    );
  }
}
