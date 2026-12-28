import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monoid/monoid.dart';
import 'package:monoid/src/flutter_platform.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  group('the request', () {
    late HttpServer server;
    late void Function(HttpRequest request) answer;
    final requests = <(HttpRequest, String)>[];
    setUp(() async {
      // The test binding answers every request itself otherwise.
      HttpOverrides.global = null;
      requests.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        requests.add((request, await utf8.decodeStream(request)));
        answer(request);
        await request.response.close();
      });
    });
    tearDown(() => server.close(force: true));
    Uri url() => Uri.parse('http://127.0.0.1:${server.port}/app/v1/batch');

    test('carries nothing that describes the phone', () async {
      answer = (request) => request.response
        ..statusCode = 202
        ..write('{"accepted":0,"dropped":1,"pause_s":3600}');
      final result = await FlutterPlatform().send(url(), 'KEY', '{"a":"ç"}');
      expect([result.status, result.pause, result.retryAfter], [202, 3600, null]);
      final (request, body) = requests.single;
      expect(body, '{"a":"ç"}');
      final headers = <String, String>{};
      request.headers.forEach((name, values) => headers[name] = values.join());
      expect(headers..remove('host'), {
        'user-agent': 'monoid-flutter/0.1.0',
        'authorization': 'Bearer KEY',
        'content-type': 'application/json',
        'content-length': '10',
        'accept-encoding': 'gzip',
      });
    });

    test('follows no redirect, and reads Retry-After', () async {
      answer = (request) => request.response
        ..statusCode = 307
        ..headers.set('Location', 'http://127.0.0.1:${server.port}/elsewhere')
        ..headers.set('Retry-After', '60')
        ..write('not json');
      final result = await FlutterPlatform().send(url(), 'KEY', '{}');
      expect([result.status, result.pause, result.retryAfter], [307, null, 60]);
      expect(requests, hasLength(1));
    });
  });

  testWidgets('describes the app', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.display.size = const Size(1080, 2400);
    tester.view.display.devicePixelRatio = 3;
    addTearDown(tester.view.display.reset);
    Map<String, Object?>? json() =>
        FlutterPlatform(version: '2.4.1', build: '318', osVersion: '14', language: 'pt_BR').describe()?.toJson();
    expect(json(), {
      'platform': 'android', 'device': 'phone', 'os': '14', 'version': '2.4.1', 'build': '318', 'lang': 'pt',
      'sdk': 'flutter/0.1.0', //
    });
    tester.view.display.size = const Size(2400, 3000);
    expect(json()!['device'], 'tablet');
    expect(FlutterPlatform().describe()!.lang, 'en');
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(json(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  test('follows the app, and takes a covered app for one on screen', () {
    final calls = <String>[];
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    FlutterPlatform().observe(foreground: () => calls.add('foreground'), background: () => calls.add('background'));
    expect(calls, ['foreground']);
    void go(List<AppLifecycleState> states) => states.forEach(binding.handleAppLifecycleStateChanged);
    go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    expect(calls.toSet(), {'foreground'});
    go([AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    expect(calls.last, 'background');
    go([AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    expect(calls.last, 'foreground');
  });

  testWidgets('reports the pages of a navigator by name, and no dialog', (tester) async {
    final names = <String>[];
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(WidgetsApp(
      color: const Color(0xFF000000),
      navigatorKey: navigator,
      navigatorObservers: [MonoidNavigatorObserver(onScreen: names.add)],
      onGenerateRoute: (settings) =>
          PageRouteBuilder<void>(settings: settings, pageBuilder: (_, __, ___) => const SizedBox()),
    ));
    final state = navigator.currentState!;
    state.pushNamed('/order/:id').ignore();
    await tester.pumpAndSettle();
    showGeneralDialog<void>(
      context: state.context,
      routeSettings: const RouteSettings(name: 'dialog'),
      pageBuilder: (_, __, ___) => const SizedBox(),
    ).ignore();
    await tester.pumpAndSettle();
    state.pop();
    await tester.pumpAndSettle();
    state.pushReplacementNamed('/thanks').ignore();
    await tester.pumpAndSettle();
    state.pop();
    await tester.pumpAndSettle();
    expect(names, ['/', '/order/*', '/thanks', '/']);
  });
}
