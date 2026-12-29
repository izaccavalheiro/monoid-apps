import 'dart:math';

import 'names.dart';
import 'protocol.dart';

// At most 450 bytes each, so the queue stays under 256 KB and a batch far under the server's 64 KB.
const _longestQueue = 500;
const _largestBatch = 50;
const _sendAt = 20;
const _sendAfter = 30000;
const _day = 24 * 60 * 60000;
const _newSessionAfter = 30 * 60000;
const _longestStretch = 30 * 60000;
const _firstRetry = 5000;
const _lastRetry = 15 * 60000;
const _longestWaitS = 86400;
const _cohortWeeks = 12;
const _largestValue = 9999999.99;

class EngineOptions {
  const EngineOptions({
    this.consentRequired = false,
    this.persistQueue = false,
    this.activityCounts = false,
    this.lifecycleEvents = false,
  });

  final bool consentRequired, persistQueue, activityCounts, lifecycleEvents;
}

/// What `persistQueue` keeps on the device.
class Waiting {
  const Waiting([this.batches = const [], this.events = const []]);

  Waiting.fromJson(Json json)
      : batches = [for (final batch in json['batches']! as List<Object?>) Batch.fromJson(batch! as Json)],
        events = eventsFrom(json['events']);

  final List<Batch> batches;
  final List<Event> events;

  bool get isEmpty => batches.isEmpty && events.isEmpty;
  int get length => batches.fold(events.length, (sum, batch) => sum + batch.events.length);

  Json toJson() => {'batches': batches, 'events': events};
}

/// What `activityCounts` keeps on the device: two dates, and the version, to notice an update.
class Usage {
  const Usage(this.lastDay, this.firstWeek, this.version);

  Usage.fromJson(Json json)
      : lastDay = json['lastDay']! as int,
        firstWeek = json['firstWeek']! as int,
        version = json['version'] as String?;

  final int lastDay, firstWeek;
  final String? version;

  Json toJson() => {'lastDay': lastDay, 'firstWeek': firstWeek, 'version': version};
}

// Days are counted from 1970-01-01, in UTC.
int _dayAt(int time) => (time / _day).floor();

/// The Monday of that day's week; 1970-01-01 was a Thursday.
int _mondayOf(int day) => day - (day + 3) % 7;
String _iso(int day) => DateTime.fromMillisecondsSinceEpoch(day * _day, isUtc: true).toIso8601String().substring(0, 10);

/// 5 seconds, doubling to 15 minutes, spread by a fifth either way.
int backoff(int failures, double random) {
  final base = min(_firstRetry << min(failures - 1, 10), _lastRetry);
  return (base * (0.8 + 0.4 * random)).truncate();
}

/// Decides what is recorded, when it is sent and what happens to each answer. It has no clock, network, files or
/// timers: the client gives it the time and does what it says. That is what lets every SDK pass the same scenarios
/// (`spec/scenarios.json`).
///
/// Times are milliseconds since 1970.
class Engine {
  Engine({
    required this.describe,
    required this.options,
    required int now,
    required this.makeId,
    Waiting? waiting,
    Usage? usage,
  })  : waiting = options.persistQueue && waiting != null ? waiting : const Waiting(),
        usage = options.activityCounts ? usage : null,
        _waitingSince = now;

  /// Asked for every batch: Flutter learns the size of the screen only after the start.
  final AppInfo Function() describe;
  final EngineOptions options;
  final String Function() makeId;

  Waiting waiting;
  Usage? usage;

  bool _enabled = true;
  bool? _consent;
  bool _isOver = false; // refused until the next app start (401, 451)
  int? _pausedUntil;

  String? _session;
  bool _sessionReported = false;
  /// The screen that is open. Kept while nothing may be recorded, but only this one name and never on the device.
  String? _screenName;
  int? _foregroundSince;
  int? _backgroundSince;

  bool _isSending = false;
  bool _flush = false;
  int _waitingSince;
  int _failures = 0;
  int? _retryAt;

  // What the app does

  /// Whether the person or the app has said no. Nothing recorded may then stay in memory or on the device.
  bool get _isRefused => !_enabled || _consent == false;
  bool get _isAllowed => !_isRefused && !(options.consentRequired && _consent == null);
  bool _isRecording(int now) => _isAllowed && !_isOver && now >= (_pausedUntil ?? now);

  void setEnabled(bool value, int now) => _changePermission(now, () => _enabled = value);
  void setConsent(bool value, int now) => _changePermission(now, () => _consent = value);

  void _changePermission(int now, void Function() change) {
    final before = _isAllowed;
    change();
    if (_isRefused) {
      _forgetEverything();
      usage = null;
    } else if (_isAllowed && !before && _foregroundSince != null) {
      // The time before the permission is nobody's business. A yes counts from now on, for the screen that is open too.
      _foregroundSince = null;
      foreground(now);
      if (_screenName != null && _isRecording(now)) _add('screen', now, name: _screenName);
    }
  }

  void foreground(int now) {
    if (_foregroundSince != null) return;
    final since = _backgroundSince;
    if (since != null && now - since >= _newSessionAfter) {
      _endSession();
      _screenName = null;
    }
    _foregroundSince = now;
    _backgroundSince = null;
    if (!_isRecording(now)) return;
    _openSession(now);
    if (options.lifecycleEvents) _add('event', now, name: 'app_open');
  }

  void background(int now) {
    final since = _foregroundSince;
    if (since == null) return;
    _foregroundSince = null;
    _backgroundSince = now;
    if (!_isRecording(now)) return;
    if (options.lifecycleEvents) _add('event', now, name: 'app_background');
    // A session nobody was told about has no time either.
    if (_sessionReported && now > since) _add('session_time', now, durationMs: min(now - since, _longestStretch));
    _flush = true;
  }

  /// False when the name is refused.
  bool screen(String name, int now) {
    final sent = screenName(name);
    if (sent == null) return false;
    _screenName = sent;
    if (!_isRecording(now)) return true;
    _add('screen', now, name: sent);
    return true;
  }

  /// False when the name or the value is refused.
  bool event(String name, num? value, int now) {
    final sent = eventName(name);
    if (sent == null || (value != null && !(value >= 0 && value <= _largestValue))) return false;
    if (_isRecording(now)) _add('event', now, name: sent, value: value, screen: _screenName);
    return true;
  }

  // Sessions

  /// Reports the session once the app is on screen. What a push or a background task records before that carries the
  /// session's ID, but does not count as somebody opening the app.
  void _openSession(int now) {
    if (_foregroundSince == null || _sessionReported) return;
    _sessionReported = true;
    final before = usage;
    final version = describe().version;
    final active = options.activityCounts ? _countActivity(now, version) : null;
    _append(Event('session_start', _sessionId, now, active: active), now);
    if (!options.activityCounts) return;
    if (before == null) {
      _append(Event('event', _sessionId, now, name: 'app_install'), now);
    } else if (before.version != null && version != null && before.version != version) {
      _append(Event('event', _sessionId, now, name: 'app_update'), now);
    }
  }

  /// The phone works out whether this is its first session of the day, week and month, so the server never has to
  /// recognise it.
  Json _countActivity(int now, String? version) {
    final today = _dayAt(now);
    final last = usage?.lastDay;
    final firstWeek = usage?.firstWeek ?? _mondayOf(today);
    usage = Usage(today, firstWeek, version ?? usage?.version);
    final isNewWeek = last == null || _mondayOf(last) != _mondayOf(today);
    final age = (_mondayOf(today) - firstWeek) ~/ 7;
    return {
      'day': last != today,
      'week': isNewWeek,
      'month': last == null || _iso(last).substring(0, 7) != _iso(today).substring(0, 7),
      if (isNewWeek && age >= 0 && age <= _cohortWeeks) 'cohort': _iso(firstWeek),
    };
  }

  String get _sessionId => _session ??= makeId();

  void _endSession() {
    _session = null;
    _sessionReported = false;
  }

  // The queue

  void _add(String type, int now, {String? name, num? value, String? screen, int? durationMs}) {
    _openSession(now);
    _append(Event(type, _sessionId, now, name: name, value: value, screen: screen, durationMs: durationMs), now);
  }

  void _append(Event event, int now) {
    if (waiting.events.isEmpty) _waitingSince = now;
    waiting = Waiting(waiting.batches, [...waiting.events, event]);
    // The oldest go first, but never out of a batch that is on its way.
    final held = _isSending ? 1 : 0;
    while (waiting.length > _longestQueue) {
      final Waiting(:batches, :events) = waiting;
      if (batches.length <= held) {
        waiting = Waiting(batches, events.sublist(1));
      } else {
        final oldest = batches[held];
        waiting = Waiting([
          ...batches.take(held),
          if (oldest.events.length > 1) Batch(oldest.id, oldest.events.sublist(1)),
          ...batches.skip(held + 1),
        ], events);
      }
    }
  }

  void _forgetEverything() {
    _endSession();
    waiting = const Waiting();
    _isSending = false;
    _flush = false;
    _failures = 0;
    _retryAt = null;
  }

  void _dropExpired(int now) {
    bool isFresh(Event event) => event.at >= now - _day;
    if (waiting.events.every(isFresh) && waiting.batches.every((batch) => batch.events.every(isFresh))) return;
    waiting = Waiting([
      for (final batch in waiting.batches)
        if (batch.events.any(isFresh)) Batch(batch.id, batch.events.where(isFresh).toList()),
    ], waiting.events.where(isFresh).toList());
  }

  // Sending

  /// The batch to send now, if any. Call it after every change and at [nextWake].
  Payload? poll(int now) {
    if (!_isRecording(now) || _isSending) return null;
    _dropExpired(now);
    if (now < (_retryAt ?? now)) return null;
    if (waiting.batches.isEmpty) {
      final events = waiting.events;
      if (events.isEmpty) {
        _flush = false;
        return null;
      }
      if (!_flush && events.length < _sendAt && now < _waitingSince + _sendAfter) return null;
      waiting = Waiting([Batch(makeId(), events.take(_largestBatch).toList())], events.skip(_largestBatch).toList());
      _waitingSince = now;
    }
    final batch = waiting.batches.first;
    final payload = Payload(batch.id, now, describe(), batch.events);
    _isSending = true;
    return payload;
  }

  /// When [poll] should be called again if nothing else happens.
  int? nextWake(int now) {
    if (!_isRecording(now) || _isSending || waiting.isEmpty) return null;
    final due = waiting.batches.isEmpty && !_flush ? _waitingSince + _sendAfter : now;
    return max(_retryAt ?? due, due);
  }

  /// [random] is between 0 and 1. It spreads the retries of many phones.
  void finish(String id, Answer answer, int now, double random) {
    // An answer to a batch that was forgotten in the meantime says nothing about the present.
    if (!_isSending || waiting.batches.isEmpty || waiting.batches.first.id != id) return;
    _isSending = false;
    final batch = waiting.batches.first;
    final rest = waiting.batches.sublist(1);
    final Answer(:status, :retryAfter, :pause) = answer;
    if (status == 401 || status == 451) {
      _forgetEverything();
      _isOver = true;
    } else if (status == 413 && batch.events.length > 1) {
      final half = (batch.events.length + 1) ~/ 2;
      waiting = Waiting([
        Batch(makeId(), batch.events.sublist(0, half)),
        Batch(makeId(), batch.events.sublist(half)),
        ...rest,
      ], waiting.events);
    } else if (status == null || status == 408 || status == 429 || status >= 500) {
      _failures += 1;
      _retryAt = now +
          (retryAfter == null ? backoff(_failures, random) : max(_firstRetry, min(retryAfter, _longestWaitS) * 1000));
    } else {
      waiting = Waiting(rest, waiting.events);
      _failures = 0;
      _retryAt = null;
      if (pause != null && pause > 0) {
        _forgetEverything();
        _pausedUntil = now + min(pause, _longestWaitS) * 1000;
      }
    }
  }
}
