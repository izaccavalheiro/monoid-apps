import 'dart:convert';
import 'dart:io' as io;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'client.dart';
import 'protocol.dart';

const sdkVersion = '0.1.0';

class FlutterPlatform implements Platform {
  FlutterPlatform({this.version, this.build, this.osVersion, this.language}) {
    // The app's life cycle is only known through the binding.
    WidgetsFlutterBinding.ensureInitialized();
  }

  final String? version, build, osVersion, language;
  final _uptime = Stopwatch()..start();
  io.HttpClient? _http;

  @override
  final Random random = Random.secure();

  @override
  int wallClock() => DateTime.now().millisecondsSinceEpoch;

  @override
  int uptime() => _uptime.elapsedMilliseconds;

  @override
  AppInfo? describe() {
    final platform = switch (defaultTargetPlatform) {
      TargetPlatform.iOS when !kIsWeb => 'ios',
      TargetPlatform.android when !kIsWeb => 'android',
      _ => null,
    };
    if (platform == null) return null;
    final locale = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return AppInfo(
      platform: platform,
      device: _device(),
      os: RegExp('[0-9]+').stringMatch(osVersion ?? (platform == 'ios' ? io.Platform.operatingSystemVersion : '')),
      version: version,
      build: build,
      // "und" stands for undetermined, before the system has told Flutter the language.
      lang: language?.split(RegExp('[-_]')).first ?? (locale == 'und' ? null : locale),
      sdk: 'flutter/$sdkVersion',
    );
  }

  String _device() {
    final display = WidgetsBinding.instance.platformDispatcher.views.firstOrNull?.display;
    return display != null && display.size.shortestSide / display.devicePixelRatio >= 600 ? 'tablet' : 'phone';
  }

  @override
  void observe({required void Function() foreground, required void Function() background}) {
    void tell(AppLifecycleState? state) {
      // "inactive" and "hidden" also pass when a call or the app switcher covers the app.
      if (state == AppLifecycleState.resumed) foreground();
      if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) background();
    }

    AppLifecycleListener(onStateChange: tell);
    tell(WidgetsBinding.instance.lifecycleState);
  }

  @override
  Future<Answer> send(Uri url, String key, String body) async {
    final http = _http ??= io.HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 5)
      ..userAgent = 'monoid-flutter/$sdkVersion';
    final bytes = utf8.encode(body);
    final request = await http.postUrl(url);
    request
      // The key must not follow a redirect to another host.
      ..followRedirects = false
      ..contentLength = bytes.length
      ..headers.set(io.HttpHeaders.authorizationHeader, 'Bearer $key')
      ..headers.set(io.HttpHeaders.contentTypeHeader, 'application/json')
      ..add(bytes);
    final response = await request.close();
    final content = await response.transform(utf8.decoder).join().catchError((Object _) => '');
    return Answer(
      status: response.statusCode,
      retryAfter: int.tryParse(response.headers.value(io.HttpHeaders.retryAfterHeader) ?? ''),
      pause: _pauseIn(content),
    );
  }

  static int? _pauseIn(String content) {
    try {
      final pause = (jsonDecode(content) as Json)['pause_s'];
      return pause is num ? pause.toInt() : null;
    } on Object {
      return null;
    }
  }

  @override
  void log(String message) => debugPrint('[Monoid] $message');
}
