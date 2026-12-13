import 'package:material_ui/material_ui.dart';

import '../reader/reader_settings.dart';

/// 앱 잠금: PIN이 설정돼 있으면 앱 시작 시, 그리고 백그라운드에서
/// 일정 시간 이상 있다가 돌아올 때 PIN을 묻습니다.
class AppLockGate extends StatefulWidget {
  final Widget child;
  const AppLockGate({super.key, required this.child});

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  static const _graceSeconds = 30;
  final s = ReaderSettings.instance;
  late bool _locked = s.appLockEnabled;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _pausedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final away = _pausedAt == null
          ? 0
          : DateTime.now().difference(_pausedAt!).inSeconds;
      _pausedAt = null;
      if (s.appLockEnabled && away >= _graceSeconds) {
        setState(() => _locked = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      widget.child,
      if (_locked)
        Positioned.fill(
          child: PinPad(
            title: 'PIN을 입력하세요',
            onSubmit: (pin) {
              if (s.checkPin(pin)) {
                setState(() => _locked = false);
                return true;
              }
              return false;
            },
          ),
        ),
    ]);
  }
}

/// 숫자 PIN 입력 화면 (설정/확인 겸용)
class PinPad extends StatefulWidget {
  final String title;

  /// true를 돌려주면 성공, false면 '틀렸어요' 표시 후 초기화
  final bool Function(String pin) onSubmit;
  final int length;

  const PinPad({
    super.key,
    required this.title,
    required this.onSubmit,
    this.length = 4,
  });

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String _pin = '';
  bool _wrong = false;

  void _tap(String d) {
    if (_pin.length >= widget.length) return;
    setState(() {
      _pin += d;
      _wrong = false;
    });
    if (_pin.length == widget.length) {
      final ok = widget.onSubmit(_pin);
      if (!ok) {
        setState(() {
          _pin = '';
          _wrong = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget key(String label, {VoidCallback? onTap, IconData? icon}) => SizedBox(
          width: 76,
          height: 76,
          child: TextButton(
            onPressed: onTap ?? () => _tap(label),
            style: TextButton.styleFrom(shape: const CircleBorder()),
            child: icon != null
                ? Icon(icon)
                : Text(label, style: const TextStyle(fontSize: 26)),
          ),
        );

    return Material(
      color: cs.surface,
      child: SafeArea(
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.lock_outline, size: 40, color: cs.primary),
            const SizedBox(height: 12),
            Text(_wrong ? 'PIN이 틀렸어요' : widget.title,
                style: TextStyle(
                    fontSize: 18, color: _wrong ? cs.error : null)),
            const SizedBox(height: 16),
            Row(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < widget.length; i++)
                Container(
                  margin: const EdgeInsets.all(8),
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _pin.length ? cs.primary : cs.outlineVariant,
                  ),
                ),
            ]),
            const SizedBox(height: 16),
            for (final row in const [
              ['1', '2', '3'],
              ['4', '5', '6'],
              ['7', '8', '9'],
            ])
              Row(mainAxisSize: MainAxisSize.min,
                  children: [for (final d in row) key(d)]),
            Row(mainAxisSize: MainAxisSize.min, children: [
              const SizedBox(width: 76),
              key('0'),
              key('', icon: Icons.backspace_outlined, onTap: () {
                if (_pin.isNotEmpty) {
                  setState(() => _pin = _pin.substring(0, _pin.length - 1));
                }
              }),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// 설정 화면에서 호출: 새 PIN을 두 번 입력받아 저장
Future<void> setupPin(BuildContext context) async {
  String? first;
  await Navigator.of(context).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => PinPad(
        key: ValueKey(first == null),
        title: first == null ? '새 PIN 4자리' : '한 번 더 입력하세요',
        onSubmit: (pin) {
          if (first == null) {
            setState(() => first = pin);
            return true;
          }
          if (pin != first) return false;
          ReaderSettings.instance.setPin(pin);
          Navigator.of(ctx).pop();
          return true;
        },
      ),
    ),
  ));
}
