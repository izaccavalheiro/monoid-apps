/// What travels to POST /app/v1/batch, version 1. The same JSON is stored for `persistQueue`.
library;

typedef Json = Map<String, Object?>;

/// Coarse on purpose, so that the values together do not single out a device.
class AppInfo {
  AppInfo({
    required this.platform,
    required this.device,
    required this.sdk,
    String? os,
    String? version,
    String? build,
    String? lang,
  })  : os = _keep(os, _os),
        version = _keep(version, _version),
        build = _keep(build, _build),
        lang = _keep(lang?.toLowerCase(), _lang);

  final String platform, device, sdk;
  final String? os, version, build, lang;

  // The server leaves out what does not match, so it need not leave the phone.
  static final _os = RegExp(r'^[0-9]{1,3}$');
  static final _version = RegExp(r'^[0-9]{1,5}(\.[0-9]{1,5}){0,3}(-[a-z]{1,10}(\.?[0-9]{1,3})?)?$');
  static final _build = RegExp(r'^[0-9]{1,10}(\.[0-9]{1,5}){0,3}$');
  static final _lang = RegExp(r'^[a-z]{2,3}$');
  static String? _keep(String? value, RegExp pattern) => value != null && pattern.hasMatch(value) ? value : null;

  Json toJson() => _present({
        'platform': platform,
        'device': device,
        'os': os,
        'version': version,
        'build': build,
        'lang': lang,
        'sdk': sdk,
      });
}

class Event {
  const Event(this.type, this.session, this.at, {this.name, this.value, this.screen, this.durationMs, this.active});

  Event.fromJson(Json json)
      : type = json['type']! as String,
        session = json['session']! as String,
        at = json['at']! as int,
        name = json['name'] as String?,
        value = json['value'] as num?,
        screen = json['screen'] as String?,
        durationMs = json['duration_ms'] as int?,
        active = json['active'] as Json?;

  final String type, session;
  final int at;
  final String? name, screen;
  final num? value;
  final int? durationMs;

  /// Whether this is the phone's first session of the day, week and month, and its week of first use.
  final Json? active;

  Json toJson() => _present({
        'type': type,
        'session': session,
        'at': at,
        'name': name,
        'value': value,
        'screen': screen,
        'duration_ms': durationMs,
        'active': active,
      });
}

/// Events sent together. A retry keeps the ID, which is how the server stores a batch only once.
class Batch {
  const Batch(this.id, this.events);

  Batch.fromJson(Json json)
      : id = json['id']! as String,
        events = eventsFrom(json['events']);

  final String id;
  final List<Event> events;

  Json toJson() => {'id': id, 'events': events};
}

class Payload {
  const Payload(this.batchId, this.sentAt, this.app, this.events);

  final String batchId;
  final int sentAt;
  final AppInfo app;
  final List<Event> events;

  Json toJson() => {'batch_id': batchId, 'sent_at': sentAt, 'app': app, 'events': events};
}

/// The server's answer. No status means that there was none. Times are in seconds.
class Answer {
  const Answer({this.status, this.retryAfter, this.pause});

  final int? status, retryAfter, pause;
}

List<Event> eventsFrom(Object? json) => [for (final event in json! as List<Object?>) Event.fromJson(event! as Json)];

Json _present(Json json) => {
      for (final MapEntry(:key, :value) in json.entries)
        if (value != null) key: value,
    };
