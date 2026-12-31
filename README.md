# Monoid for apps

Privacy-first analytics for mobile apps, by [Monoid](https://monoid.website). The SDK counts sessions, screens
and events. It reads no advertising ID, no vendor ID and no fingerprint, and by default it writes nothing to the
device.

> **Not released yet.** The SDK is being tested, and app analytics is not open to every Monoid account. The
> interface may still change.

| Platform | Status |
| --- | --- |
| iOS 15 and later (Swift) | In testing |
| Android 10 and later (Kotlin) | In testing |
| React Native 0.79 and later, Expo included | In testing |
| Capacitor 8 and later, Ionic included | In testing |
| Flutter 3.24 and later | In testing |

Monoid's API accepts only connections with TLS 1.3. That decides which Android phones can report:

| Library | Reports from |
| --- | --- |
| Kotlin, React Native | Android 10 on, the first version with TLS 1.3 |
| Capacitor | Web views from Chrome 70 on |
| Flutter | Every Android version that Flutter supports, because Flutter brings its own TLS |

Your app can still support older phones. There the SDK does no harm, but nothing reaches Monoid, so those people are
missing from your reports.

## iOS

In Xcode, choose **File > Add Package Dependencies** and enter `https://github.com/izaccavalheiro/monoid-apps`.
Then start it once, when the app launches, with the key from your app's dashboard:

```swift
import Monoid
import SwiftUI

@main
struct ShopApp: App {
    init() {
        Monoid.start(key: "mnd_app_…")
    }

    var body: some Scene {
        WindowGroup {
            PricingView().monoidScreen("Pricing")
        }
    }
}
```

In UIKit, call `Monoid.start` in `application(_:didFinishLaunchingWithOptions:)` and `Monoid.screen("Pricing")` in
`viewDidAppear`.

| Call | What it does |
| --- | --- |
| `Monoid.start(key:options:)` | Starts recording. Nothing is recorded before it |
| `Monoid.screen("Pricing")` | Records that a screen was shown |
| `Monoid.event("purchase", value: 9.9)` | Records an event, with a number if you like |
| `Monoid.setConsent(true)` | Passes on the person's answer. A yes records the open screen, from then on |
| `Monoid.setEnabled(false)` | Stops, empties the queue and deletes any file |

No call throws or waits. The key is public: it ships inside your app and can only send data, never read it.

### Options

```swift
var options = Monoid.Options()
options.consent = .required
Monoid.start(key: "mnd_app_…", options: options)
```

| Option | Default | Meaning |
| --- | --- | --- |
| `consent` | `.notRequired` | With `.required`, nothing is recorded or sent before `setConsent(true)` |
| `persistQueue` | `false` | Keeps unsent events in a file for up to 24 hours, so they survive a restart |
| `activityCounts` | `false` | Counts active users and retention. Stores the last day of use, the week of first use and the app's version in a file |
| `lifecycleEvents` | `false` | Records `app_open` and `app_background` as events |
| `debug` | `false` | Explains in the system log what is sent, and why something is not |

The SDK does not remember an answer to `setConsent` or `setEnabled`. Keep it in your own settings and pass it on at
every start.

Call `screen` whatever the answer is. While nothing may be recorded, the SDK keeps only the name of the screen that is
open, in memory. After `setConsent(true)` or `setEnabled(true)` it records that screen, as shown at that moment. The
screens before it are forgotten.

With `activityCounts` on, the first start records `app_install`, also for somebody who already had your app when you
added Monoid.

## Android

The library is not on Maven Central yet. Start it once, in `Application.onCreate`, with the key from your app's
dashboard:

```kotlin
import website.monoid.Monoid

class ShopApp : Application() {
    override fun onCreate() {
        super.onCreate()
        Monoid.start(this, "mnd_app_…", Monoid.Options().apply {
            consent = Monoid.Consent.REQUIRED
        })
    }
}
```

The calls and options are the same as on iOS. Call `Monoid.screen("Pricing")` in `onResume`, or in Compose:

```kotlin
LaunchedEffect(Unit) { Monoid.screen("Pricing") }
```

The library adds no other library and only the `INTERNET` permission. `debug` writes to logcat, under the tag `Monoid`.

## React Native

The package is not on npm yet. Start it once, outside your components, with the key from your app's dashboard:

```ts
import { Monoid } from '@monoid-analytics/react-native'
import * as Application from 'expo-application'
import { getRandomValues } from 'expo-crypto'

Monoid.start('mnd_app_…', {
  version: Application.nativeApplicationVersion,
  build: Application.nativeBuildVersion,
  getRandomValues,
})
```

React Native has no secure random numbers of its own, so the app passes them in. Without Expo, import
`react-native-get-random-values` before Monoid and leave `getRandomValues` out. Without either, the SDK does not start and
says so in the console.

The calls are the same as on iOS. The options are too, with these additions:

| Option | Meaning |
| --- | --- |
| `version`, `build` | Your app's version and build number |
| `language` | The language your app is shown in. Default: the phone's |
| `storage` | Async Storage. `persistQueue` and `activityCounts` need it, and it must stay to delete what they stored |
| `consent` | `'required'` or `'not_required'`, the default |

For React Navigation, report every screen by its route's name, never with its parameters:

```tsx
const track = trackNavigation(navigationRef)

<NavigationContainer ref={navigationRef} onReady={track} onStateChange={track}>
```

For Expo Router, use the pattern of the route. `/user/[id]` is reported as `/user/*`:

```tsx
const name = routeName(useSegments())
useEffect(() => Monoid.screen(name), [name])
```

## Capacitor

The package is not on npm yet. It needs `@capacitor/app`. Start it once, when your web app loads:

```ts
import { Monoid } from '@monoid-analytics/capacitor'
import { Device } from '@capacitor/device'

Monoid.start('mnd_app_…', { device: Device })
```

| Option | Meaning |
| --- | --- |
| `device` | The `Device` plugin, optional. Only the major version of the system is taken from it |
| `preferences` | The `Preferences` plugin. `persistQueue` and `activityCounts` need it, and it must stay to delete what they stored |
| `language` | The language your app is shown in. Default: the web view's |

With a router, report the route's pattern: `Monoid.screen(routeName('/user/:id'))` is reported as `/user/*`. The web
view sends its own `User-Agent`, which Monoid neither reads nor keeps.

On Android the package reports from web views with Chrome 70 or later. It also loads in the oldest one Capacitor
supports, Chrome 60, without reporting. Your own code has to work there too, so tell your bundler:
`--target=chrome60` with esbuild.

In a browser neither package starts. For a website, use Monoid's tracker.

**Privacy manifest.** These packages hold no native code, so they cannot bring one. Add the entries of
[PrivacyInfo.xcprivacy](Sources/Monoid/PrivacyInfo.xcprivacy) to your iOS app's own.

## Flutter

The package is not on pub.dev yet. Start it once, in `main`, with the key from your app's dashboard:

```dart
import 'package:monoid/monoid.dart';
import 'package:package_info_plus/package_info_plus.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final app = await PackageInfo.fromPlatform();
  Monoid.start('mnd_app_…', version: app.version, build: app.buildNumber);
  runApp(const ShopApp());
}
```

The calls are the same as on iOS, `Monoid.event('purchase', 9.9)` among them. The options are too, as named arguments
of `start`, with these additions:

| Option | Meaning |
| --- | --- |
| `version`, `build` | Your app's version and build number |
| `osVersion` | The version of the system, of which only the major number is sent. iOS tells it by itself; for Android, pass it if you want it reported |
| `language` | The language your app is shown in. Default: the phone's |
| `directory` | Where `persistQueue` and `activityCounts` keep their files, such as `getApplicationSupportDirectory()` of `path_provider`. They stay off without it, and it must stay to delete what they stored |
| `consent` | `MonoidConsent.required` or `MonoidConsent.notRequired`, the default |

To report every page under its route's name, add the observer. `/order/:id` is reported as `/order/*`:

```dart
MaterialApp(navigatorObservers: [MonoidNavigatorObserver()], …)
GoRouter(observers: [MonoidNavigatorObserver()], …)
```

go_router names a page after the route's `name`, or its `path` when it has none. A `ShellRoute` needs an observer of its own, and tabs that keep
their state report nothing by themselves: call `Monoid.screen` there. Never put anything about a person in a route's
name.

On the web and on a desktop the package does not start. It adds no other package and no native code, so add the entries
of [PrivacyInfo.xcprivacy](Sources/Monoid/PrivacyInfo.xcprivacy) to your iOS app's own, and check that your Android app
has the `INTERNET` permission.

## Names

You choose the names of screens and events. **Never put anything about a person in one**: no name, email address,
username or ID, not even a short one such as `user/1234`.

- **Screens:** letters without accents, digits, spaces and `_ . / * -`, up to 128 characters.
- **Events:** lowercase letters, digits, `_` and `-`, up to 64 characters. Values go from 0 to 9,999,999.99.

What looks like an ID in a screen name becomes `*` on the device (`orders/123456` is sent as `orders/*`). An event
whose name holds one is dropped. This catches mistakes, not everything: it cannot recognise a person's name.

## What is sent

- The screens and events you name, their time, and how long the app was on screen.
- A random ID for the session. It changes when the app starts, and after 30 minutes in the background. It stays in
  memory, unless `persistQueue` is on: the file with unsent events then holds the ID of their session, for up to 24
  hours.
- The platform, phone or tablet, the major version of the system ("18"), your app's version and build, and the language
  the app is shown in, without the region.

Monoid derives the country from the connection and does not store the IP address.

[Privacy forms of the app stores](docs/store-forms.md) has the answers for App Store Connect and Play Console, and text
for your privacy policy. The SDK's privacy manifest declares *Product Interaction* and *Coarse Location* (the country),
for analytics, not linked to the user and not used for tracking.

Whether you need consent depends on your countries and options. Ask your lawyer; this is not legal advice.

## When there is no connection

Up to 500 events wait in memory, for up to 24 hours. They go out when 20 are waiting, after 30 seconds, or when the
app goes to the background. A batch is counted once, however often it is sent.

## Development

`spec/` describes the behaviour that every SDK and Monoid's server share; see [spec/README.md](spec/README.md).

```bash
swift test                                    # the core, on a Mac
xcodebuild test -scheme Monoid -destination 'platform=iOS Simulator,name=iPhone 17'
cd android && gradle :monoid:testDebugUnitTest :monoid:lintRelease
cd js && npm ci && npm run check             # React Native and Capacitor
cd flutter && flutter analyze && flutter test
```

Example apps are in `examples/` (Swift, Kotlin, React Native, Capacitor) and `flutter/example`.

[Releasing the SDKs](docs/releasing.md) has the steps to publish them.

## License

[MIT](LICENSE)
