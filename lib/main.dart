import 'package:flutter/material.dart';

import 'screens/home_screen.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = AppStore();
  await store.load();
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
      title: '툰허브',
      debugShowCheckedModeBanner: false,
      themeMode: _mode,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: seed,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: HomeScreen(store: widget.store),
    );
  }
}
