// `spec/README.md` explains the format of these files.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monoid/src/engine.dart';
import 'package:monoid/src/names.dart';
import 'package:monoid/src/protocol.dart';

Object? spec(String name) => jsonDecode(File('../spec/$name.json').readAsStringSync());
List<Json> rows(Object? json) => (json! as List<Object?>).cast<Json>();

/// What arrives: through JSON, as on the network and in the files.
Json sent(Object value) => jsonDecode(jsonEncode(value)) as Json;

final _random = Random(1);
String makeId() => [for (var i = 0; i < 32; i++) _random.nextInt(16).toRadixString(16)].join();
AppInfo app({String version = '1.0.0'}) => AppInfo(
    platform: 'android', device: 'phone', os: '14', version: version, build: '1', lang: 'en', sdk: 'flutter/0.1.0');

void main() {
  final names = spec('names')! as Json;

  test('screen names', () {
    for (final row in rows(names['screens'])) {
      expect(screenName(row['name']! as String), row['sent'], reason: '$row');
    }
  });

  test('event names', () {
    for (final row in rows(names['events'])) {
      expect(eventName(row['name']! as String), row['sent'], reason: '$row');
    }
  });

  test('event values', () {
    bool isTaken(num value) =>
        Engine(describe: app, options: const EngineOptions(), now: 0, makeId: makeId).event('total', value, 0);
    for (final row in rows(names['values'])) {
      expect(isTaken(row['value']! as num), row['sent'], reason: '$row');
    }
    expect([isTaken(double.nan), isTaken(double.infinity)], [false, false]);
  });

  test('app details', () {
    for (final row in rows(names['app'])) {
      final field = row['field']! as String;
      final value = row['value']! as String;
      String? given(String name) => name == field ? value : null;
      final info = AppInfo(
        platform: 'ios',
        device: 'phone',
        sdk: 'flutter/0.1.0',
        os: given('os'),
        version: given('version'),
        build: given('build'),
        lang: given('lang'),
      );
      expect(info.toJson()[field], row['sent'], reason: '$row');
    }
  });

  test('backoff', () {
    for (final row in rows(spec('backoff'))) {
      expect(backoff(row['failures']! as int, (row['random']! as num).toDouble()), row['ms'], reason: '$row');
    }
  });

  test('names from the patterns of a router', () {
    expect(['/order/:id/edit', '/', 'Pricing'].map(routeName), ['/order/*/edit', '/', 'Pricing']);
  });

  final scenarios = rows(spec('scenarios'));
  test('there are scenarios', () => expect(scenarios.length, greaterThan(30)));
  for (final scenario in scenarios) {
    test(scenario['name']! as String, () => _Player(scenario).play());
  }
}

/// Plays a scenario against the engine, asking after every step whether something is to be sent.
class _Player {
  _Player(this.scenario);

  final Json scenario;
  int now = DateTime.utc(2026, 12, 23).millisecondsSinceEpoch;
  late Engine engine = start();
  Payload? batch;
  String? onItsWay;
  final sessions = <String, String>{};
  final batches = <String, String>{};

  Engine start({String version = '1.0.0', Waiting? waiting, Usage? usage}) {
    final options = scenario['options'] as Json? ?? {};
    return Engine(
      describe: () => app(version: version),
      options: EngineOptions(
        consentRequired: options['consent'] == 'required',
        persistQueue: options['persist_queue'] == true,
        activityCounts: options['activity_counts'] == true,
        lifecycleEvents: options['lifecycle_events'] == true,
      ),
      now: now,
      makeId: makeId,
      waiting: waiting,
      usage: usage,
    );
  }

  void play() {
    for (final (index, step) in rows(scenario['steps']).indexed) {
      final place = 'step ${index + 1}';
      if (step['do'] == null) {
        check(step, place);
        continue;
      }
      expect(batch, isNull, reason: '$place: a batch was sent that the scenario does not mention');
      for (var time = 0; time < (step['times'] as int? ?? 1); time++) {
        perform(step, place);
        final next = engine.poll(now);
        if (next == null) continue;
        expect(batch, isNull, reason: '$place: two batches at once');
        batch = next;
        onItsWay = next.batchId;
      }
    }
    expect(batch, isNull, reason: 'a batch was sent after the last step');
  }

  void perform(Json step, String place) {
    switch (step['do']) {
      case 'foreground':
        engine.foreground(now);
      case 'background':
        engine.background(now);
      case 'screen':
        engine.screen(step['name']! as String, now);
      case 'event':
        engine.event(step['name']! as String, step['value'] as num?, now);
      case 'consent':
        engine.setConsent(step['value']! as bool, now);
      case 'enabled':
        engine.setEnabled(step['value']! as bool, now);
      case 'wait':
        now += (step['s']! as int) * 1000;
      case 'answer':
        final answer = Answer(
          status: step['status'] as int?,
          retryAfter: step['retry_after'] as int?,
          pause: step['pause_s'] as int?,
        );
        expect(onItsWay, isNotNull, reason: '$place: nothing is on its way');
        engine.finish(onItsWay!, answer, now, 0.5);
        onItsWay = null;
      case 'restart':
        engine = start(
          version: step['version'] as String? ?? '1.0.0',
          waiting: Waiting.fromJson(sent(engine.waiting)),
          usage: engine.usage == null ? null : Usage.fromJson(sent(engine.usage!)),
        );
      default:
        fail('$place: unknown step $step');
    }
  }

  void check(Json step, String place) {
    if (step['expect'] == 'nothing') return expect(batch, isNull, reason: place);
    if (step['expect'] == 'wake') {
      final wake = engine.nextWake(now);
      return expect(wake == null ? null : (wake - now) / 1000, step['in_s'], reason: place);
    }
    expect(step['expect'], 'send', reason: '$place: unknown expectation');
    expect(batch, isNotNull, reason: '$place: nothing was sent');
    final arrived = sent(batch!);
    batch = null;
    final events = rows(arrived['events']);
    expect(arrived['sent_at'], now, reason: place);
    if (step['count'] != null) expect(events.length, step['count'], reason: place);
    if (step['batch'] != null) same(batches, step['batch']! as String, arrived['batch_id']! as String, place);
    if (step['all_named'] != null) {
      expect(events.every((event) => event['name'] == step['all_named']), isTrue, reason: place);
    }
    if (step['events'] == null) return;
    final expected = rows(step['events']);
    expect(events.map((event) => event['type']), expected.map((event) => event['type']), reason: place);
    for (final (index, event) in events.indexed) {
      final wanted = {...expected[index]};
      final at = now - (wanted.remove('ago_s')! as int) * 1000;
      same(sessions, wanted['session']! as String, event['session']! as String, place);
      expect(event, {...wanted, 'session': event['session'], 'at': at}, reason: place);
    }
  }

  /// The same label must always mean the same ID, and another label another one.
  void same(Map<String, String> known, String label, String id, String place) {
    if (known[label] == null) expect(known.values, isNot(contains(id)), reason: '$place: $label should be new');
    expect(known.putIfAbsent(label, () => id), id, reason: '$place: $label changed');
  }
}
