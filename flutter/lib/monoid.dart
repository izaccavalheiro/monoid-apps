/// Privacy-first analytics for apps: https://monoid.website
///
/// No advertising ID, device ID or fingerprint is read, and by default nothing is written to the device.
library;

import 'dart:io' show Directory;

import 'package:flutter/widgets.dart';

import 'src/client.dart';
import 'src/engine.dart';
import 'src/flutter_platform.dart';
import 'src/names.dart';
import 'src/store.dart';

/// Whether an answer is needed before anything is recorded.
enum MonoidConsent {
  /// Sessions are recorded from [Monoid.start].
  notRequired,

  /// Nothing is recorded or sent until `setConsent(true)`. The answer is not stored: ask your own settings at every
  /// start, and pass it on.
  required,
}

/// The calls of the SDK. None of them throws or waits, and before [start] nothing is recorded.
abstract final class Monoid {
  static final _client = Client();

  /// Starts recording. Call it once, in `main`. Later calls change nothing.
  ///
  /// - [key]: the app's key from the dashboard, `mnd_app_…`. It is public and can only send data.
  /// - [version] and [build]: the app's own, such as "2.4.1" and "318". `package_info_plus` knows them.
  /// - [osVersion]: the version of the system, of which only the major number is sent. iOS tells it by itself.
  /// - [language]: the language the app is shown in. Default: the phone's. Only the part before the region is sent.
  /// - [persistQueue]: keeps unsent events in a file, for at most 24 hours. Off: they are lost when the app is closed.
  /// - [activityCounts]: counts active users and retention. Stores the last day of use, the week of first use and the
  ///   app's version in a file. Off: the dashboard shows sessions only.
  /// - [directory]: where those two keep their files. They stay off without it.
  /// - [lifecycleEvents]: records `app_open` and `app_background` as events.
  /// - [debug]: explains in the log what is sent, and why something is not.
  /// - [endpoint]: where events go. HTTPS only, except for `localhost` and the Android emulator's `10.0.2.2`.
  static void start(
    String key, {
    MonoidConsent consent = MonoidConsent.notRequired,
    String? version,
    String? build,
    String? osVersion,
    String? language,
    Directory? directory,
    bool persistQueue = false,
    bool activityCounts = false,
    bool lifecycleEvents = false,
    bool debug = false,
    String endpoint = 'https://api.monoid.website',
  }) =>
      _client.start(
        () => FlutterPlatform(version: version, build: build, osVersion: osVersion, language: language),
        key,
        Settings(
          endpoint: endpoint,
          debug: debug,
          store: directory == null ? null : Store(directory),
          engine: EngineOptions(
            consentRequired: consent == MonoidConsent.required,
            persistQueue: persistQueue && directory != null,
            activityCounts: activityCounts && directory != null,
            lifecycleEvents: lifecycleEvents,
          ),
        ),
      );

  /// Records that a screen was shown. The name is yours: letters without accents, digits, spaces and `_ . / * -`, up to
  /// 128 characters. Never put anything about a person in it.
  static void screen(String name) => _client.screen(name);

  /// Records an event, with a number if you like. The name takes lowercase letters, digits, `_` and `-`, up to 64
  /// characters; the value goes from 0 to 9,999,999.99.
  static void event(String name, [num? value]) => _client.event(name, value);

  /// Passes on the person's answer. `true` records the open screen, from then on. `false` also forgets everything not
  /// sent yet and deletes the files.
  static void setConsent(bool given) => _client.setConsent(given);

  /// `false` stops recording, forgets everything not sent yet and deletes the files. It is not remembered after the app
  /// is closed: call it again at the next start.
  static void setEnabled(bool enabled) => _client.setEnabled(enabled);
}

/// Reports every page under its route's name. Add it to `navigatorObservers`, or to go_router's `observers`.
///
/// A name should be a pattern, such as `/order/:id`, reported as `/order/*`. Never put anything about a person in it.
class MonoidNavigatorObserver extends NavigatorObserver {
  /// [onScreen] is for tests; by default the page goes to [Monoid.screen].
  MonoidNavigatorObserver({void Function(String name)? onScreen}) : _onScreen = onScreen ?? Monoid.screen;

  final void Function(String name) _onScreen;

  void _report(Route<dynamic>? route) {
    final name = route?.settings.name;
    // Dialogs and menus are routes too, but no pages.
    if (route is PageRoute && name != null) _onScreen(routeName(name));
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _report(previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _report(newRoute);
}
