// What travels to POST /app/v1/batch, version 1. The same JSON is stored for `persistQueue`.

/** Coarse on purpose, so that the values together do not single out a device. */
export type AppDetails = {
  platform: 'ios' | 'android'
  device: 'phone' | 'tablet' | 'tv' | 'watch'
  /** The major version only, "18". */
  os?: string | null
  version?: string | null
  build?: string | null
  /** The language the app is shown in, without the region. */
  lang?: string | null
}

export type AppInfo = {
  platform: string
  device: string
  os?: string
  version?: string
  build?: string
  lang?: string
  sdk: string
}

const keep = (value: string | null | undefined, pattern: RegExp) =>
  typeof value === 'string' && pattern.test(value) ? value : undefined

/** The server leaves out what does not match, so it need not leave the phone. */
export function appInfo(app: AppDetails, sdk: string): AppInfo {
  return {
    platform: app.platform,
    device: app.device,
    os: keep(app.os, /^[0-9]{1,3}$/),
    version: keep(app.version, /^[0-9]{1,5}(\.[0-9]{1,5}){0,3}(-[a-z]{1,10}(\.?[0-9]{1,3})?)?$/),
    build: keep(app.build, /^[0-9]{1,10}(\.[0-9]{1,5}){0,3}$/),
    lang: keep(typeof app.lang === 'string' ? app.lang.toLowerCase() : undefined, /^[a-z]{2,3}$/),
    sdk,
  }
}

export type Activity = { day: boolean; week: boolean; month: boolean; cohort?: string }

export type AppEvent = {
  type: 'session_start' | 'screen' | 'event' | 'session_time'
  session: string
  at: number
  name?: string
  value?: number
  screen?: string
  duration_ms?: number
  active?: Activity
}

/** Events sent together. A retry keeps the ID, which is how the server stores a batch only once. */
export type Batch = { id: string; events: AppEvent[] }

export type Payload = { batch_id: string; sent_at: number; app: AppInfo; events: AppEvent[] }

/** The server's answer. No status means that there was none. Times are in seconds. */
export type Answer = { status?: number; retryAfter?: number; pause?: number }
