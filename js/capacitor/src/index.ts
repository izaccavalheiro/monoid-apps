import { App } from '@capacitor/app'
import { Capacitor } from '@capacitor/core'
import { createMonoid, routeName } from '@monoid-analytics/app-core'
import { platform, type Options } from './platform.ts'

export type { Options, PreferencesPlugin } from './platform.ts'
export { routeName }

/**
 * Privacy-first analytics for apps: https://monoid.website
 *
 * No advertising ID, device ID or fingerprint is read, and by default nothing is written to the device.
 */
export const Monoid = createMonoid<Options>((options) => platform({ App, Capacitor }, options))
