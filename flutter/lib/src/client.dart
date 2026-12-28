import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'engine.dart';
import 'names.dart';
import 'protocol.dart';
import 'store.dart';

/// What the client needs from the system. The tests bring their own.
abstract interface class Platform {
  /// The phone's clock.
  int wallClock();

  /// Milliseconds that never jump.
  int uptime();

  /// Null where Monoid for apps does not work, such as on a website.
  AppInfo? describe();

  /// Calls back when the app comes to the screen or leaves it, and at once if it is on screen already.
  void observe({required void Function() foreground, required void Function() background});

  Future<Answer> send(Uri url, String key, String body);
  Random get random;
  void log(String message);
}

class Settings {
  const Settings({required this.endpoint, required this.engine, required this.debug, this.store});

  final String endpoint;
  final EngineOptions engine;
  final bool debug;
  final Store? store;
}

const _localHosts = {'localhost', '127.0.0.1', '10.0.2.2'};
const _answerWithin = Duration(seconds: 15);
const _storageWithin = Duration(seconds: 5);

typedef _Change = void Function(Engine engine, int now);

enum _State { idle, starting, running, off }

/// Connects the engine to the system. No call throws, and none waits.
class Client {
  _State _state = _State.idle;
  Engine? _engine;
  Platform? _platform;
  Settings? _settings;
  late Uri _url;
  late String _key;
  int _clockOffset = 0;

  /// What was called before the engine was there, with the time of the call.
  final _early = <(_Change, int?)>[];
  Timer? _timer;
  Waiting? _savedWaiting;
  Usage? _savedUsage;

  // The clock

  /// The phone's clock is read at the start, so somebody changing the time does not move events or timers.
  int get _now => _clockOffset + (_platform?.uptime() ?? 0);

  /// Dart's steady clock may stand still while the phone sleeps. What it missed is added when the app comes back, and
  /// only forwards.
  void _catchUp(Platform platform) => _clockOffset = max(_clockOffset, platform.wallClock() - platform.uptime());

  // Calls

  void start(Platform Function() makePlatform, String key, Settings settings) {
    if (_state != _State.idle) return;
    _state = _State.starting;
    _settings = settings;
    _attempt(() {
      final platform = _platform = makePlatform();
      _catchUp(platform);
      final url = Uri.tryParse(settings.endpoint);
      if (!isKey(key)) return _refuse('the key must look like mnd_app_…, as shown in the dashboard.');
      if (url == null || !(url.isScheme('https') || (url.isScheme('http') && _localHosts.contains(url.host)))) {
        return _refuse('the endpoint must use https.');
      }
      if (platform.describe() == null) {
        return _refuse("it runs in iOS and Android apps only. For a website, use Monoid's tracker.");
      }
      _key = key;
      _url = Uri.parse('${settings.endpoint.replaceFirst(RegExp(r'/+$'), '')}/app/v1/batch');
      unawaited(_prepare(platform, settings, _now));
      platform.observe(
        foreground: () {
          _catchUp(platform);
          _change((engine, now) => engine.foreground(now));
        },
        background: () => _change((engine, now) => engine.background(now)),
      );
    });
    // Nothing would ever read them.
    if (_state == _State.off) _early.clear();
  }

  Future<void> _prepare(Platform platform, Settings settings, int now) async {
    final Settings(:store, engine: options) = settings;
    // What an option no longer keeps is deleted, also when an earlier version of the app kept it.
    if (!options.persistQueue) store?.put(waitingFile, null);
    if (!options.activityCounts) store?.put(usageFile, null);
    Future<T?> read<T>(bool isOn, String name, T Function(Json) parse) async =>
        isOn && store != null ? await store.read(name, parse).timeout(_storageWithin, onTimeout: () => null) : null;
    final (waiting, usage) = await (
      read(options.persistQueue, waitingFile, Waiting.fromJson),
      read(options.activityCounts, usageFile, Usage.fromJson),
    ).wait;
    _attempt(() {
      _savedWaiting = waiting;
      _savedUsage = usage;
      final engine = Engine(
        describe: () => platform.describe()!,
        options: options,
        now: now,
        makeId: () => _makeId(platform.random),
        waiting: waiting,
        usage: usage,
      );
      // An opt-out given before `start` holds from the first moment.
      for (final (change, at) in _early) {
        change(engine, at ?? now);
      }
      _engine = engine;
      _state = _State.running;
      _settle();
    });
    if (_engine == null) _state = _State.off;
    _early.clear();
  }

  void setConsent(bool given) => _permit(given, (engine, now) => engine.setConsent(given, now));
  void setEnabled(bool enabled) => _permit(enabled, (engine, now) => engine.setEnabled(enabled, now));

  void _permit(bool isGiven, _Change change) => _change((engine, now) {
        change(engine, now);
        if (isGiven) return;
        // Also what could not be read at the start.
        _settings?.store
          ?..put(waitingFile, null)
          ..put(usageFile, null);
      }, keepsUntilStart: true);

  void screen(String name) => _change((engine, now) {
        // The name itself stays out of the log: it was refused because it may hold personal data.
        if (!engine.screen(name, now)) {
          _explain('A screen name was refused: use letters without accents, digits, spaces and _ . / * -');
        }
      });

  void event(String name, num? value) => _change((engine, now) {
        if (!engine.event(name, value, now)) {
          _explain(
              'An event was refused: names take a-z, 0-9, _ and -, without IDs, and values go from 0 to 9,999,999.99.');
        }
      });

  /// Without [keepsUntilStart], a change made before `start` is dropped.
  void _change(_Change change, {bool keepsUntilStart = false}) {
    final engine = _engine;
    if (engine != null) {
      _attempt(() {
        change(engine, _now);
        _settle();
      });
    } else if (_state == _State.starting) {
      _early.add((change, _now));
    } else if (_state == _State.idle && keepsUntilStart) {
      _early.add((change, null));
    }
  }

  // Behind the calls

  /// Sends what is due, stores what must be kept and sets the next alarm.
  void _settle() {
    final engine = _engine;
    if (engine == null) return;
    final now = _now;
    final payload = engine.poll(now);
    if (payload != null) unawaited(_send(payload));
    _save(engine);
    _timer?.cancel();
    final wake = engine.nextWake(now);
    _timer = wake == null ? null : Timer(Duration(milliseconds: max(0, wake - now)), () => _attempt(_settle));
  }

  Future<void> _send(Payload payload) async {
    _explain('Sending ${payload.events.length} events.');
    // Whatever goes wrong here counts as no answer; without one, nothing would ever be sent again.
    var answer = const Answer();
    try {
      answer = await _platform!.send(_url, _key, jsonEncode(payload)).timeout(_answerWithin);
    } on Object {
      // No answer.
    }
    _attempt(() {
      _explain(_meaning(answer));
      _engine?.finish(payload.batchId, answer, _now, Random().nextDouble());
      _settle();
    });
  }

  void _save(Engine engine) {
    final Engine(:waiting, :usage, :options) = engine;
    final store = _settings?.store;
    if (options.persistQueue &&
        !identical(waiting, _savedWaiting) &&
        !(waiting.isEmpty && (_savedWaiting?.isEmpty ?? true))) {
      store?.put(waitingFile, waiting.isEmpty ? null : waiting);
      _savedWaiting = waiting;
    }
    if (options.activityCounts && !identical(usage, _savedUsage)) {
      store?.put(usageFile, usage);
      _savedUsage = usage;
    }
  }

  /// Analytics must never be the reason that an app crashes.
  void _attempt(void Function() task) {
    try {
      task();
    } on Object catch (error) {
      _explain('Something failed inside the SDK: ${error.runtimeType}');
      if (_state == _State.starting && _engine == null) _state = _State.off;
    }
  }

  void _refuse(String reason) {
    _state = _State.off;
    _explain('Not started: $reason');
  }

  void _explain(String message) {
    if (_settings?.debug ?? false) _platform?.log(message);
  }
}

String _meaning(Answer answer) => switch (answer) {
      Answer(status: null) => 'No answer. It will be tried again.',
      Answer(status: 202, pause: _?) => 'Collection is paused for this app. Look at its dashboard for the reason.',
      Answer(status: 401) => 'Stopped until the next start: the key is unknown or was revoked.',
      Answer(status: 451) => 'Stopped until the next start: this app or country may not be recorded yet.',
      Answer(:final status) => 'The server answered $status.',
    };

/// 128 random bits as 32 hexadecimal digits.
String _makeId(Random random) =>
    [for (var byte = 0; byte < 16; byte++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
