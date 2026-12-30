import { createMonoid, routeName } from '@monoid-analytics/app-core'
import { AppState, Dimensions, Platform } from 'react-native'
import { navigationTracker, platform, type Options } from './platform.ts'

export type { KeyValueStorage } from '@monoid-analytics/app-core'
export type { Options } from './platform.ts'
export { routeName }

/**
 * Privacy-first analytics for apps: https://monoid.website
 *
 * No advertising ID, device ID or fingerprint is read, and by default nothing is written to the device.
 */
export const Monoid = createMonoid<Options>((options) => platform({ AppState, Dimensions, Platform }, options))

/**
 * For React Navigation: pass the result to `onReady` and `onStateChange` of the `NavigationContainer`. It reports each
 * screen under its route's name, never with its parameters.
 */
export const trackNavigation = (navigation: Parameters<typeof navigationTracker>[0]) => navigationTracker(navigation, Monoid.screen)
