import { Client, type Options, type Platform } from './client.ts'

export type { Bytes, Options, Platform } from './client.ts'
export type { AppDetails } from './protocol.ts'
export type { KeyValueStorage } from './storage.ts'
export { routeName } from './names.ts'

/** The calls that every SDK has. None of them throws or waits, and before `start` nothing is recorded. */
export type Monoid<O extends Options = Options> = {
  /**
   * Starts recording. Call it once, when the app launches. Later calls change nothing.
   *
   * @param key the app's key from the dashboard, `mnd_app_…`. It is public and can only send data.
   */
  start(key: string, options?: O): void
  /**
   * Records that a screen was shown. The name is yours: letters without accents, digits, spaces and `_ . / * -`, up to
   * 128 characters. Never put anything about a person in it.
   */
  screen(name: string): void
  /**
   * Records an event, with a number if you like. The name takes lowercase letters, digits, `_` and `-`, up to 64
   * characters; the value goes from 0 to 9,999,999.99.
   */
  event(name: string, value?: number): void
  /**
   * Passes on the person's answer. `true` records the open screen, from then on. `false` also forgets everything not
   * sent yet and deletes what is stored.
   */
  setConsent(given: boolean): void
  /**
   * `false` stops recording, forgets everything not sent yet and deletes what is stored. It is not remembered after the
   * app is closed: call it again at the next start.
   */
  setEnabled(enabled: boolean): void
}

export function createMonoid<O extends Options>(platform: (options: O) => Platform): Monoid<O> {
  const client = new Client()
  return {
    start: (key, options) => client.start(platform(options ?? {} as O), key, options ?? {}),
    screen: (name) => client.screen(name),
    event: (name, value) => client.event(name, value),
    setConsent: (given) => client.setConsent(given),
    setEnabled: (enabled) => client.setEnabled(enabled),
  }
}
