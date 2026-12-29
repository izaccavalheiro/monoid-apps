import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monoid/src/client.dart';
import 'package:monoid/src/engine.dart';
import 'package:monoid/src/protocol.dart';
import 'package:monoid/src/store.dart';

final key = 'mnd_app_${'k' * 32}';
final start = DateTime.utc(2026, 12, 23, 12).millisecondsSinceEpoch;

/// A phone whose clocks follow the test, and a server that notes what arrives.
class FakePhone implements Platform {
  FakePhone({this.async, this.isSupported = true, this.isOnScreen = true});

  /// Null when a test runs in real time.
  final FakeAsync? async;
  final bool isSupported, isOnScreen;

  /// What the steady clock missed, and what somebody changed on the phone's.
  int slept = 0;
  int changed = 0;

  int get _elapsed => async?.elapsed.inMilliseconds ?? 0;

  late void Function() foreground, background;
  final arrived = <Json>[];
  final urls = <Uri>[];
  final lines = <String>[];
  Future<Answer> Function() answer = () async => const Answer(status: 202);

  List<Object?> get names => [
        for (final body in arrived)
          for (final event in eventsFrom(body['events'])) event.name ?? event.type,
      ];

  @override
  int uptime() => 1234 + _elapsed;
  @override
  int wallClock() => start + _elapsed + slept + changed;
  @override
  AppInfo? describe() => isSupported
      ? AppInfo(
          platform: 'ios', device: 'phone', os: '18', version: '2.4.1', build: '318', lang: 'pt', sdk: 'flutter/0.1.0')
      : null;
  @override
  void observe({required void Function() foreground, required void Function() background}) {
    this.foreground = foreground;
    this.background = background;
    if (isOnScreen) foreground();
  }

  @override
  Future<Answer> send(Uri url, String key, String body) {
    urls.add(url);
    arrived.add(jsonDecode(body) as Json);
    return answer();
  }

  @override
  Random get random => Random(async.hashCode + arrived.length);
  @override
  void log(String message) => lines.add(message);

  void pass(int seconds) {
    async!
      ..elapse(Duration(seconds: seconds))
      ..flushMicrotasks();
  }
}

Settings settings({EngineOptions engine = const EngineOptions(), bool debug = false, String? endpoint, Store? store}) =>
    Settings(endpoint: endpoint ?? 'https://api.monoid.website', engine: engine, debug: debug, store: store);

void onPhone(String name, void Function(FakePhone phone, Client client) body, {bool isSupported = true}) => test(
      name,
      () => fakeAsync((async) => body(FakePhone(async: async, isSupported: isSupported), Client())),
    );

/// Files are real, so these tests run in real time.
void withFiles(String name, Future<void> Function(Directory directory) body) => test(name, () async {
      final directory = await Directory.systemTemp.createTemp('monoid');
      addTearDown(() => directory.delete(recursive: true));
      await body(directory);
    });

List<String> filesIn(Directory directory) =>
    [for (final file in directory.listSync(recursive: true).whereType<File>()) file.uri.pathSegments.last]..sort();

void main() {
  onPhone('sends what the server expects', (phone, client) {
    client
      ..start(() => phone, key, settings())
      ..screen('Pricing')
      ..event('purchase', 9.9);
    phone.pass(29);
    expect(phone.arrived, isEmpty);
    phone.pass(1);

    expect(phone.urls.single, Uri.parse('https://api.monoid.website/app/v1/batch'));
    final body = phone.arrived.single;
    expect(body['app'], {
      'platform': 'ios', 'device': 'phone', 'os': '18', 'version': '2.4.1', 'build': '318', 'lang': 'pt',
      'sdk': 'flutter/0.1.0', //
    });
    expect(body['batch_id'], matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(body['sent_at'], start + 30000);
    final session = eventsFrom(body['events']).first.session;
    expect(session, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(body['events'], [
      {'type': 'session_start', 'session': session, 'at': start},
      {'type': 'screen', 'session': session, 'at': start, 'name': 'Pricing'},
      {'type': 'event', 'session': session, 'at': start, 'name': 'purchase', 'value': 9.9, 'screen': 'Pricing'},
    ]);
  });

  onPhone('records nothing before the start, and starts once', (phone, client) {
    client
      ..screen('Early')
      ..start(() => phone, key, settings())
      ..start(() => throw StateError('started twice'), key, settings());
    phone.pass(30);
    expect(phone.names, ['session_start']);
  });

  onPhone('an opt-out given before the start holds from the first moment', (phone, client) {
    client
      ..setEnabled(false)
      ..start(() => phone, key, settings())
      ..screen('Home');
    phone.pass(60);
    expect(phone.arrived, isEmpty);
  });

  onPhone('with consent required, nothing is sent before the answer', (phone, client) {
    client
      ..start(() => phone, key, settings(engine: const EngineOptions(consentRequired: true)))
      ..screen('Home');
    phone.pass(60);
    expect(phone.arrived, isEmpty);
    client
      ..setConsent(true)
      ..screen('Pricing');
    phone.pass(30);
    expect(phone.names, ['session_start', 'Home', 'Pricing']);
  });

  onPhone('tries again after a failure or a silent server, with the same batch', (phone, client) {
    phone.answer = () => throw const SocketException('no network');
    client.start(() => phone, key, settings());
    phone.pass(30);
    phone.answer = () => Future.delayed(const Duration(days: 1), Answer.new);
    phone.pass(6);
    expect(phone.arrived, hasLength(2));
    phone.answer = () async => const Answer(status: 503, retryAfter: 60);
    // 15 seconds without an answer, then at most 12 before the next try.
    phone.pass(27);
    expect(phone.arrived, hasLength(3));
    phone.pass(61);
    expect(phone.arrived, hasLength(4));
    expect(phone.arrived.map((body) => body['batch_id']).toSet(), hasLength(1));
  });

  onPhone('stays quiet when the server says so', (phone, client) {
    phone.answer = () async => const Answer(status: 202, pause: 3600);
    client.start(() => phone, key, settings());
    phone.pass(30);
    client.screen('Home');
    phone.pass(3599);
    expect(phone.arrived, hasLength(1));
    phone.answer = () async => const Answer(status: 401);
    phone.pass(1);
    client.screen('Home');
    phone.pass(30);
    client.screen('Home');
    phone.pass(86400);
    expect(phone.arrived, hasLength(2));
  });

  onPhone('counts the time the phone slept, and ignores a clock that is set back', (phone, client) {
    client.start(() => phone, key, settings());
    phone
      ..pass(10)
      ..background()
      ..pass(0)
      ..slept = 40 * 60000
      ..foreground()
      ..pass(30);
    final [first, second] = [for (final body in phone.arrived) eventsFrom(body['events'])];
    expect(first.map((event) => (event.type, event.durationMs)), [('session_start', null), ('session_time', 10000)]);
    expect(second.single.type, 'session_start');
    expect(second.single.session, isNot(first.first.session));
    expect(second.single.at, start + 10000 + 40 * 60000);
    phone
      ..background()
      ..changed = -86400000
      ..foreground()
      ..pass(30);
    final times = [for (final body in phone.arrived) body['sent_at']! as int];
    expect(times, [...times]..sort());
  });

  test('does not start with a wrong key, an open endpoint or on a website', () {
    for (final (key, endpoint, isSupported) in [
      ('mnd_live_x', null, true),
      (key, 'http://api.example.com', true),
      (key, 'http://localhost.example.com', true),
      (key, 'not an address', true),
      (key, null, false),
    ]) {
      fakeAsync((async) {
        final phone = FakePhone(async: async, isSupported: isSupported);
        Client()
          ..start(() => phone, key, settings(endpoint: endpoint, debug: true))
          ..screen('Home');
        phone.pass(60);
        expect(phone.arrived, isEmpty);
        expect(phone.lines.single, startsWith('Not started: '));
      });
    }
  });

  test(
      'a start that fails never reaches the app',
      () => Client()
        ..start(() => throw StateError('no binding'), key, settings())
        ..screen('Home'));

  onPhone('a server on this computer may answer over http', (phone, client) {
    client.start(() => phone, key, settings(endpoint: 'http://10.0.2.2:8787/'));
    phone.pass(30);
    expect('${phone.urls.single}', 'http://10.0.2.2:8787/app/v1/batch');
  });

  onPhone('debug never repeats a refused name', (phone, client) {
    client
      ..start(() => phone, key, settings(debug: true))
      ..screen('ana@example.com')
      ..event('Ana Silva', null);
    phone.pass(30);
    final log = phone.lines.join('\n');
    expect(log, contains('A screen name was refused'));
    expect(log, contains('An event was refused'));
    expect(log, contains('Sending 1 events'));
    expect(log.toLowerCase(), isNot(contains('ana')));
  });

  group('files', () {
    const both = EngineOptions(persistQueue: true, activityCounts: true);
    Future<Store> launch(Directory directory, EngineOptions options, [void Function(Client client)? use]) async {
      final store = Store(directory);
      final client = Client()..start(FakePhone.new, key, settings(engine: options, store: store));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      use?.call(client);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await store.written;
      return store;
    }

    withFiles('are not written by default, and what an earlier version wrote is deleted', (directory) async {
      await (Store(directory)
            ..put(waitingFile, const Waiting())
            ..put(usageFile, const Usage(20000, 19995, null)))
          .written;
      expect(filesIn(directory), ['queue.json', 'usage.json']);
      await launch(directory, const EngineOptions(), (client) => client.screen('Home'));
      expect(directory.listSync(), isEmpty);
    });

    withFiles('hold the queue and the usage, until an opt-out', (directory) async {
      final store = await launch(directory, both, (client) => client.screen('Home'));
      expect(filesIn(directory), ['queue.json', 'usage.json']);
      final waiting = await store.read(waitingFile, Waiting.fromJson);
      expect(waiting!.events.map((event) => event.name ?? event.type), ['session_start', 'app_install', 'Home']);
      expect((await store.read(usageFile, Usage.fromJson))!.version, '2.4.1');
      await launch(directory, both, (client) => client.setEnabled(false));
      expect(directory.listSync(), isEmpty);
    });

    withFiles('that make no sense are ignored', (directory) async {
      await Directory('${directory.path}/website.monoid').create();
      for (final name in [waitingFile, usageFile]) {
        await File('${directory.path}/website.monoid/$name').writeAsString('{"events": 5');
      }
      final store = await launch(directory, both, (client) => client.screen('Home'));
      expect((await store.read(waitingFile, Waiting.fromJson))!.events, hasLength(3));
    });
  });

  test('the package reads no identifier of the device', () {
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      expect(
        file.readAsStringSync(),
        isNot(matches(RegExp('identifierForVendor|idfa|androidId|localHostname|MethodChannel', caseSensitive: false))),
        reason: file.path,
      );
    }
  });
}
