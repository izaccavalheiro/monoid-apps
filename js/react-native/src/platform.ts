import type { AppDetails, KeyValueStorage, Options as CoreOptions, Platform } from '@monoid/app-core'

export const SDK = 'react-native/0.1.0'

export type Options = CoreOptions & {
  /** The app's version, such as "2.4.1", and its build number. React Native does not know them; `expo-application` does. */
  version?: string | null
  build?: string | null
  /** The language the app is shown in. Default: the phone's. Only the part before the region is sent. */
  language?: string | null
  /** Where `persistQueue` and `activityCounts` keep their data: Async Storage, or anything with the same three calls. */
  storage?: KeyValueStorage
  /** A secure generator, such as `getRandomValues` of `expo-crypto`. Default: the global `crypto`, if the app has one. */
  getRandomValues?: (bytes: Uint8Array<ArrayBuffer>) => unknown
}

/** What is used of `react-native`, so that the tests can bring their own. */
export type ReactNative = {
  AppState: {
    currentState: string | null | undefined
    addEventListener(type: 'change', listener: (state: string) => void): unknown
  }
  Dimensions: { get(dimension: 'screen'): { width: number; height: number } }
  Platform: { OS: string; Version: string | number; isPad?: boolean; isTV?: boolean; constants: object }
}

export function platform({ AppState, Dimensions, Platform }: ReactNative, options: Options): Platform {
  // On Android, `Version` is the API level and `Release` the version people know.
  const { Release, uiMode } = Platform.constants as { Release?: string; uiMode?: string }

  const device = (): AppDetails['device'] => {
    if (Platform.isTV || uiMode === 'tv') return 'tv'
    if (uiMode === 'watch') return 'watch'
    if (Platform.OS === 'ios') return Platform.isPad ? 'tablet' : 'phone'
    const { width, height } = Dimensions.get('screen')
    return Math.min(width, height) >= 600 ? 'tablet' : 'phone'
  }

  return {
    sdk: SDK,
    describe: () => Platform.OS === 'ios' || Platform.OS === 'android'
      ? {
          platform: Platform.OS,
          device: device(),
          os: /^[0-9]+/.exec(String(Platform.OS === 'ios' ? Platform.Version : Release))?.[0],
          version: options.version,
          build: options.build,
          lang: (options.language ?? Intl.DateTimeFormat().resolvedOptions().locale).split(/[-_]/)[0],
        }
      : undefined,
    observe(app) {
      const tell = (state: string | null | undefined) => {
        // iOS also says "inactive", when a call or the app switcher covers the app: it is still on screen.
        if (state === 'active') app.foreground()
        if (state === 'background') app.background()
      }
      AppState.addEventListener('change', tell)
      tell(AppState.currentState)
    },
    storage: options.storage,
    getRandomValues: options.getRandomValues,
    // The system would send the app's name and the exact version of the system.
    headers: { 'User-Agent': `monoid-${SDK}` },
  }
}

/** What is used of React Navigation's navigation ref. */
type Navigation = { getCurrentRoute(): { key: string; name: string } | undefined }

/**
 * For React Navigation: pass the result to `onReady` and `onStateChange` of the `NavigationContainer`. It reports each
 * screen under its route's name, never with its parameters.
 */
export function navigationTracker(navigation: Navigation, screen: (name: string) => void): () => void {
  let last: string | undefined
  return () => {
    const route = navigation.getCurrentRoute()
    if (!route || route.key === last) return
    last = route.key
    screen(route.name)
  }
}
