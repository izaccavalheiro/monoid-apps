import type { KeyValueStorage, Options as CoreOptions, Platform } from '@monoid-analytics/app-core'

export const SDK = 'capacitor/0.1.0'

/** What is used of `@capacitor/preferences`. */
export type PreferencesPlugin = {
  get(options: { key: string }): Promise<{ value: string | null }>
  set(options: { key: string; value: string }): Promise<void>
  remove(options: { key: string }): Promise<void>
}

export type Options = CoreOptions & {
  /** The language the app is shown in. Default: the web view's. Only the part before the region is sent. */
  language?: string | null
  /** The `Device` plugin of `@capacitor/device`. With it, the major version of the system is sent, and nothing else of what it knows. */
  device?: { getInfo(): Promise<{ osVersion: string }> }
  /** The `Preferences` plugin of `@capacitor/preferences`, where `persistQueue` and `activityCounts` keep their data. */
  preferences?: PreferencesPlugin
}

/** What is used of `@capacitor/core` and `@capacitor/app`, so that the tests can bring their own. */
export type Native = {
  Capacitor: { getPlatform(): string }
  App: {
    getInfo(): Promise<{ version: string; build: string }>
    getState(): Promise<{ isActive: boolean }>
    addListener(event: 'appStateChange', listener: (state: { isActive: boolean }) => void): Promise<unknown>
    addListener(event: 'pause', listener: () => void): Promise<unknown>
  }
}

const storage = (preferences: PreferencesPlugin): KeyValueStorage => ({
  getItem: async (key) => (await preferences.get({ key })).value,
  setItem: (key, value) => preferences.set({ key, value }),
  removeItem: (key) => preferences.remove({ key }),
})

export function platform({ App, Capacitor }: Native, options: Options): Platform {
  const os = Capacitor.getPlatform()
  const unknown = () => undefined

  return {
    sdk: SDK,
    async describe() {
      if (os !== 'ios' && os !== 'android') return undefined
      const [app, system] = await Promise.all([App.getInfo().catch(unknown), options.device?.getInfo().catch(unknown)])
      return {
        platform: os,
        device: Math.min(screen.width, screen.height) >= 600 ? 'tablet' : 'phone',
        os: /^[0-9]+/.exec(system?.osVersion ?? '')?.[0],
        version: app?.version,
        build: app?.build,
        lang: (options.language ?? navigator.language).split('-')[0],
      }
    },
    observe(app) {
      const enter = ({ isActive }: { isActive: boolean }) => { if (isActive) app.foreground() }
      const listening = [
        // On an iPhone this is also the only event of a start, and `isActive: false` can mean that a call or the app
        // switcher covers the app, which is then still on screen. On Android it means that the app has left it.
        App.addListener('appStateChange', (state) => { state.isActive || os === 'ios' ? enter(state) : app.background() }),
        ...(os === 'ios' ? [App.addListener('pause', () => app.background())] : []),
      ]
      for (const promise of listening) promise.catch(unknown)
      App.getState().then(enter).catch(unknown)
    },
    storage: options.preferences && storage(options.preferences),
  }
}
