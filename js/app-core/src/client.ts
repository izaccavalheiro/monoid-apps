import { Engine, isEmpty, type EngineOptions, type Usage, type Waiting } from './engine.ts'
import { isKey } from './names.ts'
import { appInfo, type Answer, type AppDetails, type Payload } from './protocol.ts'
import { parseUsage, parseWaiting, Store, USAGE, WAITING, type KeyValueStorage } from './storage.ts'

export type Options = {
  /**
   * With `required`, nothing is recorded or sent until `setConsent(true)`. The answer is not stored: ask your own
   * settings at every start, and pass it on. Default: `not_required`.
   */
  consent?: 'required' | 'not_required'
  /** Keeps unsent events on the device, for at most 24 hours. Off: they are lost when the app is closed. */
  persistQueue?: boolean
  /**
   * Counts active users and retention. Stores the last day of use, the week of first use and the app's version on the
   * device. Off: the dashboard shows sessions only.
   */
  activityCounts?: boolean
  /** Records `app_open` and `app_background` as events. */
  lifecycleEvents?: boolean
  /** Explains in the console what is sent, and why something is not. */
  debug?: boolean
  /** Where events go. HTTPS only, except for `localhost` and the Android emulator's `10.0.2.2`. */
  endpoint?: string
}

/** `Uint8Array<ArrayBuffer>`, written so that an app with TypeScript older than 5.7, where it takes no parameter, can read it. */
export type Bytes = ReturnType<Uint8Array['slice']>

/** What a framework's package brings. */
export type Platform = {
  /** Its name and version, such as `react-native/0.1.0`. */
  sdk: string
  /** Undefined where Monoid for apps does not work, such as on a website. */
  describe(): AppDetails | undefined | Promise<AppDetails | undefined>
  /** Calls back when the app comes to the screen or leaves it, and at once if it is on screen already. */
  observe(app: { foreground(): void; background(): void }): void
  storage?: KeyValueStorage
  /** Fills the array from a secure generator. Default: the global `crypto`. */
  getRandomValues?: (bytes: Bytes) => unknown
  headers?: Record<string, string>
}

const ENDPOINT = 'https://api.monoid.website'
const ALLOWED_ENDPOINT = /^(https:\/\/[^\s/?#@]+|http:\/\/(localhost|127\.0\.0\.1|10\.0\.2\.2)(:[0-9]+)?)(\/[^\s?#]*)?$/
const ANSWER_WITHIN = 15_000
const STORAGE_WITHIN = 5_000

type Change = (engine: Engine, now: number) => void

/** Connects the engine to the system. No call throws, and none waits. */
export class Client {
  private state: 'new' | 'starting' | 'running' | 'off' = 'new'
  private engine: Engine | undefined
  private platform: Platform | undefined
  private store: Store | undefined
  private url = ''
  private key = ''
  private isDebug = false
  private clockOffset = 0
  /** What was called before the engine was there, with the time of the call. */
  private early: Array<{ change: Change; at: number | undefined }> = []
  private timer: ReturnType<typeof setTimeout> | undefined
  private savedWaiting: Waiting | undefined
  private savedUsage: Usage | undefined

  // The clock

  /** The phone's clock is read at the start, so somebody changing the time does not move events or timers. */
  private now(): number { return this.clockOffset + Math.round(performance.now()) }

  /**
   * JavaScript's steady clock may stand still while the phone sleeps. What it missed is added when the app comes back,
   * and only forwards.
   */
  private catchUp() { this.clockOffset = Math.max(this.clockOffset, Date.now() - Math.round(performance.now())) }

  // Calls

  start(platform: Platform, key: string, options: Options = {}) {
    if (this.state !== 'new') return
    this.state = 'starting'
    this.isDebug = options.debug === true
    this.catchUp()
    this.attempt(() => {
      const makeId = idMaker(platform)
      const endpoint = options.endpoint ?? ENDPOINT
      if (!isKey(key)) return this.refuse('the key must look like mnd_app_…, as shown in the dashboard.')
      if (!ALLOWED_ENDPOINT.test(endpoint)) return this.refuse('the endpoint must use https.')
      if (!makeId) return this.refuse('this app has no secure random numbers. Pass `getRandomValues`, as the guide shows.', true)
      this.platform = platform
      this.key = key
      this.url = `${endpoint.replace(/\/+$/, '')}/app/v1/batch`
      void this.prepare(platform, options, makeId, this.now())
      platform.observe({ foreground: () => this.foreground(), background: () => this.background() })
    })
    if (this.state !== 'starting') this.early = []
  }

  private async prepare(platform: Platform, options: Options, makeId: () => string, now: number) {
    try {
      const store = platform.storage && new Store(platform.storage)
      if (!store && (options.persistQueue || options.activityCounts)) this.explain('persistQueue and activityCounts need a storage, and stay off without one.')
      const settings: EngineOptions = {
        // Anything unexpected here must not record without an answer.
        consentRequired: options.consent !== undefined && options.consent !== 'not_required',
        persistQueue: options.persistQueue === true && !!store,
        activityCounts: options.activityCounts === true && !!store,
        lifecycleEvents: options.lifecycleEvents === true,
      }
      // What an option no longer keeps is deleted, also when an earlier version of the app kept it.
      if (!settings.persistQueue) store?.put(WAITING, null)
      if (!settings.activityCounts) store?.put(USAGE, null)
      const [app, waiting, usage] = await Promise.all([
        platform.describe(),
        settings.persistQueue ? within(STORAGE_WITHIN, store!.read(WAITING, parseWaiting)).catch(() => undefined) : undefined,
        settings.activityCounts ? within(STORAGE_WITHIN, store!.read(USAGE, parseUsage)).catch(() => undefined) : undefined,
      ])
      if (!app) return this.refuse('it runs in iOS and Android apps only. For a website, use Monoid\'s tracker.')

      this.store = store
      this.savedWaiting = waiting
      this.savedUsage = usage
      const engine = new Engine(appInfo(app, platform.sdk), settings, { waiting, usage }, now, makeId)
      // An opt-out given before `start` holds from the first moment.
      for (const { change, at } of this.early) change(engine, at ?? now)
      this.engine = engine
      this.state = 'running'
      this.settle()
    } catch (error) {
      this.fail(error)
      if (!this.engine) this.state = 'off'
    } finally {
      this.early = []
    }
  }

  setConsent(given: boolean) { this.permit(given === true, (engine, now) => engine.setConsent(given === true, now)) }
  setEnabled(enabled: boolean) { this.permit(enabled === true, (engine, now) => engine.setEnabled(enabled === true, now)) }

  private permit(isGiven: boolean, change: Change) {
    this.change((engine, now) => {
      change(engine, now)
      if (isGiven) return
      // Also what could not be read at the start.
      this.store?.put(WAITING, null)
      this.store?.put(USAGE, null)
    }, true)
  }

  screen(name: string) {
    this.change((engine, now) => {
      // The name itself stays out of the log: it was refused because it may hold personal data.
      if (!engine.screen(name, now)) this.explain('A screen name was refused: use letters without accents, digits, spaces and _ . / * -')
    })
  }

  event(name: string, value?: number) {
    this.change((engine, now) => {
      if (!engine.event(name, value ?? undefined, now)) this.explain('An event was refused: names take a-z, 0-9, _ and -, without IDs, and values go from 0 to 9,999,999.99.')
    })
  }

  private foreground() {
    this.catchUp()
    this.change((engine, now) => engine.foreground(now))
  }

  private background() { this.change((engine, now) => engine.background(now)) }

  /** Without `keepsUntilStart`, a change made before `start` is dropped. */
  private change(change: Change, keepsUntilStart = false) {
    const { engine } = this
    if (engine) {
      this.attempt(() => {
        change(engine, this.now())
        this.settle()
      })
    } else if (this.state === 'starting') this.early.push({ change, at: this.now() })
    else if (this.state === 'new' && keepsUntilStart) this.early.push({ change, at: undefined })
  }

  // Behind the calls

  /** Sends what is due, stores what must be kept and sets the next alarm. */
  private settle() {
    const { engine } = this
    if (!engine) return
    const now = this.now()
    const payload = engine.poll(now)
    if (payload) void this.send(payload)
    this.save(engine)
    clearTimeout(this.timer)
    const wake = engine.nextWake(now)
    if (wake !== undefined) this.timer = setTimeout(() => this.attempt(() => this.settle()), Math.max(0, wake - now))
  }

  private async send(payload: Payload) {
    this.explain(`Sending ${payload.events.length} events.`)
    // Whatever goes wrong here counts as no answer; without one, nothing would ever be sent again.
    let answer: Answer = {}
    try { answer = await this.post(JSON.stringify(payload)) } catch { /* No answer. */ }
    this.attempt(() => {
      this.explain(meaning(answer))
      this.engine?.finish(payload.batch_id, answer, this.now(), Math.random())
      this.settle()
    })
  }

  private async post(body: string): Promise<Answer> {
    // Web views older than Chrome 66 have none: there the request only goes on in the background.
    const abort = typeof AbortController === 'function' ? new AbortController() : undefined
    try {
      return await within(ANSWER_WITHIN, (async () => {
        const response = await fetch(this.url, {
          method: 'POST',
          // The system would send the person's list of languages.
          headers: { Authorization: `Bearer ${this.key}`, 'Content-Type': 'application/json', 'Accept-Language': '*', ...this.platform?.headers },
          body,
          credentials: 'omit',
          cache: 'no-store',
          // The key must not follow a redirect to another host.
          redirect: 'error',
          referrerPolicy: 'no-referrer',
          signal: abort?.signal,
        })
        const retryAfter = response.headers.get('Retry-After')
        return {
          status: response.status,
          retryAfter: retryAfter !== null && /^[0-9]{1,9}$/.test(retryAfter) ? Number(retryAfter) : undefined,
          pause: pauseIn(await response.text().catch(() => '')),
        }
      })())
    } finally {
      abort?.abort()
    }
  }

  private save(engine: Engine) {
    const { waiting, usage } = engine
    if (engine.options.persistQueue && waiting !== this.savedWaiting && !(isEmpty(waiting) && isEmpty(this.savedWaiting ?? waiting))) {
      this.store?.put(WAITING, isEmpty(waiting) ? null : JSON.stringify(waiting))
      this.savedWaiting = waiting
    }
    if (engine.options.activityCounts && usage !== this.savedUsage) {
      this.store?.put(USAGE, usage ? JSON.stringify(usage) : null)
      this.savedUsage = usage
    }
  }

  /** Analytics must never be the reason that an app crashes. */
  private attempt(task: () => void) {
    try { task() } catch (error) { this.fail(error) }
  }

  private fail(error: unknown) { this.explain(`Something failed inside the SDK: ${error instanceof Error ? error.name : 'unknown'}`) }

  private refuse(reason: string, always = false) {
    this.state = 'off'
    if (always || this.isDebug) console.warn(`[Monoid] Not started: ${reason}`)
  }

  private explain(message: string) {
    if (this.isDebug) console.info(`[Monoid] ${message}`)
  }
}

function meaning({ status, pause }: Answer): string {
  if (status === undefined) return 'No answer. It will be tried again.'
  if (status === 202 && pause !== undefined) return 'Collection is paused for this app. Look at its dashboard for the reason.'
  if (status === 401) return 'Stopped until the next start: the key is unknown or was revoked.'
  if (status === 451) return 'Stopped until the next start: this app or country may not be recorded yet.'
  return `The server answered ${status}.`
}

function pauseIn(content: string): number | undefined {
  try {
    const pause: unknown = JSON.parse(content).pause_s
    return typeof pause === 'number' && Number.isFinite(pause) ? pause : undefined
  } catch {
    return undefined
  }
}

/** 128 random bits as 32 hexadecimal digits. Undefined without a secure generator that works: weak IDs could collide. */
function idMaker({ getRandomValues }: Platform): (() => string) | undefined {
  // `globalThis` came with Chrome 71 only.
  const hasCrypto = typeof crypto === 'object' && typeof crypto.getRandomValues === 'function'
  const fill = getRandomValues ?? (hasCrypto ? (bytes: Bytes) => crypto.getRandomValues(bytes) : undefined)
  if (!fill) return undefined
  const makeId = () => {
    const bytes = new Uint8Array(16)
    fill(bytes)
    // A generator that did nothing would give every session the same ID.
    if (bytes.every((byte) => byte === 0)) throw new Error('no random numbers')
    return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('')
  }
  try {
    makeId()
    return makeId
  } catch {
    return undefined
  }
}

function within<T>(ms: number, work: Promise<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('too slow')), ms)
    // Not `finally`, which came with Chrome 63 only.
    const stop = () => clearTimeout(timer)
    work.then(resolve, reject).then(stop, stop)
  })
}
