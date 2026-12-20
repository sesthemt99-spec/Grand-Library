/// 소설 번역 분할 큐 (한 번에 한 화).
///
/// 상태 머신:
/// ```
/// idle ──start──▶ waiting(딜레이) ──▶ running ──성공──▶ waiting … ──▶ done
///                    ▲                  │
///                    │      429 ────────┼──▶ rateLimited(Retry-After 또는 지수 백오프+지터) ──▶ waiting
///                    │      그 밖 실패 ──┴──▶ waiting (재시도 대상으로 뒤에 다시)
///                    │      연속 실패 ≥ 임계값 ──▶ paused(자동)   ← 남은 청크 수 · 상태 저장
///   resume ◀─────────┘      키 없음 ──▶ stopped (즉시)
///                           Wi-Fi 전용인데 아님 ──▶ paused(Wi-Fi)
/// pause ─▶ paused, cancel ─▶ idle (대기열 비움, 확정 번역은 남김)
/// ```
/// - 실시간 모드: [visible]로 지금 보이는 쪽 청크를 맨 앞으로, 끝나는 대로 바로 보여 줘요
/// - 백그라운드 모드(기본): 화 전체를 차례로, 다 끝나면 한꺼번에 보여 줘요.
///   [translateNow]로 지금 쪽만 먼저 번역하면 그 부분은 바로 보여 줘요
/// - 확정 번역은 청크가 끝나는 즉시 기기 캐시에 저장 (개수 불일치 · 누락 · 빈 응답은 저장하지 않고 재시도)
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../manga_translation/translation_log.dart' show redactKeys;
import '../manga_translation/translation_settings.dart';
import 'chunker.dart';
import 'network_check.dart';
import 'novel_text_translator.dart';
import 'novel_translation_cache.dart';
import 'novel_translation_settings.dart';

enum NovelQueueState {
  idle('대기 없음'),
  waiting('대기'),
  running('진행'),
  rateLimited('429 대기'),
  paused('일시정지'),
  stopped('중단'),
  done('완료');

  final String label;
  const NovelQueueState(this.label);
}

/// 소설 번역 진단 기록 (키는 가려요)
void ntLog(String message) =>
    debugPrint('[NovelTranslate] ${redactKeys(message)}');

/// Gemini 키 · 모델은 만화 번역 설정 그대로
NovelTextTranslator defaultNovelTranslator() {
  final ts = TranslationSettings.instance;
  if (ts.geminiApiKey.isEmpty) return const UnconfiguredNovelTranslator();
  return GeminiNovelTranslator(apiKey: ts.geminiApiKey, model: ts.geminiModel);
}

class NovelTranslationQueue extends ChangeNotifier {
  final NovelTranslationSettings settings;
  final NovelTextTranslator Function() translator;
  final NovelTranslationCache cache;

  /// Wi-Fi(무제한 요금) 연결인지 (모르면 true)
  final Future<bool> Function() isUnmetered;
  final DateTime Function() now;
  final math.Random _rand;

  NovelTranslationQueue({
    NovelTranslationSettings? settings,
    NovelTextTranslator Function()? translator,
    NovelTranslationCache? cache,
    Future<bool> Function()? isUnmetered,
    DateTime Function()? now,
    math.Random? random,
  })  : settings = settings ?? NovelTranslationSettings.instance,
        translator = translator ?? defaultNovelTranslator,
        cache = cache ?? NovelTranslationCache(),
        isUnmetered = isUnmetered ?? isUnmeteredNetwork,
        now = now ?? DateTime.now,
        _rand = random ?? math.Random();

  // ---------- 지금 화 ----------
  String? bookPath;
  int chapter = 0;
  String chapterTitle = '';
  List<String> paragraphs = const [];
  List<NovelChunk> chunks = const [];

  /// 청크 번호 → 확정 번역 (단위마다)
  final Map<int, List<String>> _done = {};

  /// 백그라운드 모드에서도 바로 보여 줄 청크 (지금 이 쪽만 · 재번역)
  final Set<int> _shownEarly = {};
  final List<int> _priority = [], _rest = [];

  int _gen = 0;

  NovelQueueState state = NovelQueueState.idle;
  String reason = '';
  DateTime? retryAt;
  int consecutiveFailures = 0;
  int _backoffStep = 0;
  DateTime? _lastRequest;

  /// 바뀔 때마다 +1 (쪽 나눔 다시 계산용)
  int revision = 0;

  // ---------- 카운터 ----------
  int sessionRequests = 0, sessionTokens = 0;
  int dailyRequests = 0, dailyTokens = 0;
  String _dailyDate = '';

  int get total => chunks.length;
  int get doneCount => _done.length;
  int get remaining => total - doneCount;
  bool get complete => total > 0 && doneCount >= total;
  int get percent => total == 0 ? 0 : (doneCount * 100 / total).floor();
  bool get busy =>
      state == NovelQueueState.waiting ||
      state == NovelQueueState.running ||
      state == NovelQueueState.rateLimited;

  /// 화면에 쓸 번역: 문단 번호 → 번역.
  /// 실시간 모드는 끝난 청크마다, 백그라운드 모드는 화가 다 끝났거나 [translateNow]한 청크만
  Map<int, String> get shownTranslations {
    final all = settings.mode == NovelTranslateMode.realtime || complete;
    return assembleParagraphs([
      for (final c in chunks)
        if (_done[c.index] != null && (all || _shownEarly.contains(c.index)))
          for (final (k, u) in c.units.indexed) (u, _done[c.index]![k])
    ]);
  }

  /// 이 문단의 확정 번역이 있는지 (보이든 말든)
  bool hasTranslation(int para) =>
      chunks.any((c) => c.covers(para) && _done.containsKey(c.index));

  String _key(NovelChunk c) => novelChunkKey(
        bookPath: bookPath ?? '',
        chapter: chapter,
        chapterTitle: chapterTitle,
        sourceHash: c.sourceHash,
        model: translator().model,
        promptVersion: NovelTranslationSettings.promptVersion,
        glossaryVersion: settings.glossaryVersion,
      );

  // ---------- 열기 ----------
  /// 화 열기: 청크를 나누고, 캐시에 있는 확정 번역을 불러와요.
  /// 켜져 있으면 모드에 맞춰 큐를 채우고 시작해요 (저장된 일시정지는 그대로 이어받아요)
  Future<void> open(
      String path, int chapter, String title, List<String> paragraphs,
      {Set<int> visible = const {}}) async {
    final g = ++_gen;
    _wake();
    bookPath = path;
    this.chapter = chapter;
    chapterTitle = title;
    this.paragraphs = paragraphs;
    chunks = chunkParagraphs(paragraphs, maxChars: settings.maxChunkChars);
    _done.clear();
    _shownEarly.clear();
    _priority.clear();
    _rest.clear();
    consecutiveFailures = 0;
    _backoffStep = 0;
    retryAt = null;
    reason = '';
    state = NovelQueueState.idle;
    for (final c in chunks) {
      final t = await cache.read(path, _key(c), expected: c.units.length);
      if (g != _gen) return;
      if (t != null) _done[c.index] = t;
    }
    await _loadCounters();
    if (g != _gen) return;
    final saved = await _loadSavedState();
    if (g != _gen) return;
    revision++;
    if (complete) {
      state = NovelQueueState.done;
    } else if (saved != null && saved['state'] == 'paused') {
      state = NovelQueueState.paused;
      reason = '${saved['reason'] ?? '일시정지'}';
    } else if (settings.enabled) {
      _fill();
      // 실시간: 지금 보이는 쪽 청크부터
      if (settings.mode == NovelTranslateMode.realtime) {
        for (final i in _chunksFor(visible).toList().reversed) {
          if (_done.containsKey(i)) continue;
          _rest.remove(i);
          _priority.insert(0, i);
        }
      }
      _pump();
    }
    notifyListeners();
  }

  /// 아직 안 끝난 청크를 차례로 대기열에
  void _fill() {
    _rest
      ..clear()
      ..addAll([
        for (final c in chunks)
          if (!_done.containsKey(c.index) && !_priority.contains(c.index))
            c.index
      ]);
  }

  Iterable<int> _chunksFor(Set<int> paras) => [
        for (final c in chunks)
          if (paras.any(c.covers)) c.index
      ];

  /// 지금 보이는 문단 (펼침이면 좌우 두 쪽). 실시간 모드면 그 청크를 맨 앞으로
  void visible(Set<int> paras) {
    if (!settings.enabled || settings.mode != NovelTranslateMode.realtime) {
      return;
    }
    _prioritize(_chunksFor(paras));
  }

  /// 지금 이 쪽만 즉시 번역 (모드와 관계없이, 끝나면 바로 보여 줘요)
  void translateNow(Set<int> paras) {
    final ids = _chunksFor(paras).toList();
    _shownEarly.addAll(ids);
    revision++;
    _prioritize(ids, force: true);
  }

  /// 선택 문단(없으면 이 화 전체) 강제 재번역: 캐시 · 확정 번역을 지우고 맨 앞에
  Future<void> retranslate({Set<int>? paras}) async {
    final ids =
        paras == null ? [for (final c in chunks) c.index] : _chunksFor(paras);
    for (final i in ids) {
      _done.remove(i);
      await cache.remove(bookPath ?? '', _key(chunks[i]));
    }
    _shownEarly.addAll(ids);
    revision++;
    if (state == NovelQueueState.done) state = NovelQueueState.idle;
    _prioritize(ids, force: true);
  }

  void _prioritize(Iterable<int> ids, {bool force = false}) {
    var changed = false;
    for (final i in ids.toList().reversed) {
      if (_done.containsKey(i)) continue;
      _rest.remove(i);
      _priority.remove(i);
      _priority.insert(0, i);
      changed = true;
    }
    if (!changed) {
      notifyListeners();
      return;
    }
    if (force && state == NovelQueueState.paused) {
      // 단발 요청은 일시정지 중에도 한 번 시도 (실패 카운터는 그대로)
      state = NovelQueueState.idle;
      reason = '';
    }
    if (state == NovelQueueState.stopped) state = NovelQueueState.idle;
    if (force || settings.enabled) _pump();
    notifyListeners();
  }

  // ---------- 제어 ----------
  void pause([String why = '사용자']) {
    state = NovelQueueState.paused;
    reason = why;
    retryAt = null;
    _wake();
    _persist();
    notifyListeners();
  }

  void resume() {
    if (bookPath == null) return;
    consecutiveFailures = 0;
    _backoffStep = 0;
    reason = '';
    retryAt = null;
    state = NovelQueueState.idle;
    _fill();
    _persist();
    _pump();
    notifyListeners();
  }

  /// 대기열 비우기 (확정 번역 · 캐시는 그대로)
  void cancel() {
    _priority.clear();
    _rest.clear();
    _gen++;
    state = complete ? NovelQueueState.done : NovelQueueState.idle;
    reason = '';
    retryAt = null;
    _wake();
    _persist(clear: true);
    notifyListeners();
  }

  /// 설정이 바뀌었을 때 (켜기 · 끄기 · 모드)
  void settingsChanged() {
    if (bookPath == null) return;
    if (!settings.enabled) {
      if (busy) cancel();
    } else if (state == NovelQueueState.idle && !complete) {
      _fill();
      _pump();
    }
    revision++;
    notifyListeners();
  }

  // ---------- 실행 ----------
  bool _running = false;
  Completer<void>? _sleeper;
  Timer? _timer;

  void _wake() {
    _timer?.cancel();
    final c = _sleeper;
    _sleeper = null;
    if (c != null && !c.isCompleted) c.complete();
  }

  Future<void> _sleep(Duration d) {
    _wake();
    if (d <= Duration.zero) return Future.value();
    final c = _sleeper = Completer<void>();
    _timer = Timer(d, () {
      if (!c.isCompleted) c.complete();
    });
    return c.future;
  }

  bool _halted(int g) =>
      g != _gen ||
      state == NovelQueueState.paused ||
      state == NovelQueueState.stopped;

  bool get _hasPending =>
      [..._priority, ..._rest].any((i) => !_done.containsKey(i));

  int? _next() {
    for (final q in [_priority, _rest]) {
      while (q.isNotEmpty) {
        final i = q.removeAt(0);
        if (!_done.containsKey(i)) return i;
      }
    }
    return null;
  }

  /// 429 대기인지 (아니면 일반 재시도 대기)
  bool _limited = false;

  Future<void> _pump() async {
    if (_running) return; // 돌고 있는 루프가 대기열 맨 앞부터 이어서 가져가요
    _running = true;
    try {
      while (true) {
        final g = _gen;
        if (_halted(g)) return;
        final engine = translator();
        if (!engine.isConfigured) {
          _stop('API 키 없음 — 설정 > 만화 번역에서 Gemini 키를 넣어 주세요');
          return;
        }
        if (settings.wifiOnly && !await isUnmetered()) {
          if (g == _gen) pause('Wi-Fi 아님 (Wi-Fi 전용)');
          return;
        }
        if (!_hasPending) {
          _priority.clear();
          _rest.clear();
          state = complete ? NovelQueueState.done : NovelQueueState.idle;
          reason = '';
          revision++;
          _persist(clear: true);
          notifyListeners();
          return;
        }
        // 429 · 재시도 대기와 요청 사이 기본 딜레이 (둘 중 늦은 때까지)
        while (true) {
          final last = _lastRequest;
          var until = last == null
              ? now()
              : last.add(Duration(milliseconds: settings.requestDelayMs));
          final r = retryAt;
          if (r != null && r.isAfter(until)) until = r;
          final wait = until.difference(now());
          if (wait <= Duration.zero) break;
          state = r != null && _limited
              ? NovelQueueState.rateLimited
              : NovelQueueState.waiting;
          notifyListeners();
          await _sleep(wait);
          if (_halted(g)) return;
        }
        retryAt = null;
        _limited = false;
        final idx = _next();
        if (idx == null) continue;
        await _run(idx, g, engine);
      }
    } finally {
      _running = false;
    }
  }

  void _requeue(int idx, int g) {
    if (g == _gen && !_done.containsKey(idx) && !_priority.contains(idx)) {
      _priority.insert(0, idx);
    }
  }

  String _context(int idx) {
    final prev = _done[idx - 1];
    if (prev == null) return '';
    final s = prev.join('\n');
    return s.length <= 400 ? s : '…${s.substring(s.length - 400)}';
  }

  Future<void> _run(int idx, int g, NovelTextTranslator engine) async {
    final c = chunks[idx];
    final key = _key(c);
    final path = bookPath ?? '';
    final ch = chapter;
    state = NovelQueueState.running;
    reason = '';
    notifyListeners();
    _lastRequest = now();
    _count(requests: 1);
    try {
      final r = await engine.translate(NovelTranslateRequest(c.units,
          context: _context(idx),
          glossary: Map.of(settings.glossary),
          chapterTitle: chapterTitle));
      if (r.texts.length != c.units.length ||
          r.texts.any((t) => t.trim().isEmpty)) {
        throw const NovelTranslateFailure(NovelFailCode.mismatch);
      }
      // 확정 번역만 즉시 저장 (다른 화로 넘어갔어도 저장은 해요)
      await cache.write(path, key, r.texts,
          meta: {'chapter': ch, 'chunk': idx, 'model': engine.model});
      _count(
          tokens: r.promptTokens + r.outputTokens > 0
              ? r.promptTokens + r.outputTokens
              : (c.chars * 1.5).round());
      if (g != _gen) return;
      _done[idx] = r.texts;
      consecutiveFailures = 0;
      _backoffStep = 0;
      revision++;
      ntLog('청크 ${idx + 1}/$total 완료');
      _persist();
      notifyListeners();
    } catch (e) {
      final f = e is NovelTranslateFailure
          ? e
          : NovelTranslateFailure(NovelFailCode.failed, '$e');
      ntLog('청크 ${idx + 1}/$total 실패: $f');
      if (g != _gen) return;
      _requeue(idx, g);
      if (f.code == NovelFailCode.keyMissing) {
        _stop('API 키 없음');
        return;
      }
      consecutiveFailures++;
      if (consecutiveFailures >= settings.failThreshold) {
        pause('연속 실패 $consecutiveFailures회 (${f.code.label})');
        return;
      }
      final limited = f.code == NovelFailCode.rateLimited;
      final wait = limited && f.retryAfter != null
          ? f.retryAfter!
          : backoff(_backoffStep++);
      _limited = limited;
      reason = limited
          ? (f.retryAfter != null ? 'Retry-After' : '백오프')
          : f.code.label;
      retryAt = now().add(wait);
      if (limited) state = NovelQueueState.rateLimited;
      _persist();
      notifyListeners();
    }
  }

  /// 백오프 첫 간격 (테스트에서 줄여요)
  int backoffBaseMs = 2000;

  /// 지수 백오프 + 지터: 2s, 4s, 8s … 최대 2분, 첫 간격의 0~50% 지터
  Duration backoff(int step) {
    final base = backoffBaseMs * math.pow(2, math.min(step, 6)).toInt();
    return Duration(
        milliseconds: math.min(base, 120000) +
            _rand.nextInt(math.max(1, backoffBaseMs ~/ 2)));
  }

  void _stop(String why) {
    state = NovelQueueState.stopped;
    reason = why;
    retryAt = null;
    _persist();
    notifyListeners();
  }

  // ---------- 보존 ----------
  String get _stateKey =>
      '${NovelTranslationSettings.ns}queue:${novelBookKey(bookPath ?? '')}';

  Future<void> _persist({bool clear = false}) async {
    if (bookPath == null) return;
    final sp = await settings.prefs();
    if (clear || state == NovelQueueState.done) {
      await sp.remove(_stateKey);
      return;
    }
    await sp.setString(
        _stateKey,
        jsonEncode({
          'chapter': chapter,
          'state': state == NovelQueueState.paused ||
                  state == NovelQueueState.stopped
              ? 'paused'
              : 'active',
          'reason': reason,
          'remaining': remaining,
          'total': total,
        }));
  }

  /// 저장된 상태 (같은 화일 때만)
  Future<Map<String, dynamic>?> _loadSavedState() async {
    final sp = await settings.prefs();
    try {
      final j = jsonDecode(sp.getString(_stateKey) ?? '');
      if (j is Map && j['chapter'] == chapter) return j.cast();
    } catch (_) {}
    return null;
  }

  /// 저장된 남은 청크 수 (이 책 · 이 화, 없으면 null)
  Future<int?> savedRemaining() async =>
      (await _loadSavedState())?['remaining'] as int?;

  String _today() {
    final d = now();
    return '${d.year}-${d.month}-${d.day}';
  }

  Future<void> _loadCounters() async {
    final sp = await settings.prefs();
    try {
      final j = jsonDecode(
          sp.getString('${NovelTranslationSettings.ns}daily') ?? '{}');
      if (j is Map && j['date'] == _today()) {
        _dailyDate = _today();
        dailyRequests = (j['requests'] ?? 0) as int;
        dailyTokens = (j['tokens'] ?? 0) as int;
        return;
      }
    } catch (_) {}
    _dailyDate = _today();
    dailyRequests = dailyTokens = 0;
  }

  void _count({int requests = 0, int tokens = 0}) {
    if (_dailyDate != _today()) {
      _dailyDate = _today();
      dailyRequests = dailyTokens = 0;
    }
    sessionRequests += requests;
    sessionTokens += tokens;
    dailyRequests += requests;
    dailyTokens += tokens;
    settings.prefs().then((sp) => sp.setString(
        '${NovelTranslationSettings.ns}daily',
        jsonEncode({
          'date': _dailyDate,
          'requests': dailyRequests,
          'tokens': dailyTokens
        })));
  }

  /// 상단 배지 한 줄: 모드 · 상태
  String get statusLine {
    final mode = settings.mode == NovelTranslateMode.realtime ? '실시간' : '백그라운드';
    final s = switch (state) {
      NovelQueueState.idle => complete ? '완료' : '대기',
      NovelQueueState.waiting ||
      NovelQueueState.running =>
        '진행 $doneCount/$total · $percent%',
      NovelQueueState.rateLimited =>
        '429 대기 ${math.max(0, (retryAt?.difference(now()).inMilliseconds ?? 0) ~/ 1000 + 1)}s',
      NovelQueueState.paused =>
        '일시정지 · 남은 $remaining${reason.isEmpty ? '' : ' · $reason'}',
      NovelQueueState.stopped => '중단 · $reason',
      NovelQueueState.done => '완료 $total/$total',
    };
    return '$mode · $s';
  }

  @override
  void dispose() {
    _gen++;
    _wake();
    super.dispose();
  }
}
