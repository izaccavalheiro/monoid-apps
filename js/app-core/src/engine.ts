import { eventName, screenName } from './names.ts'
import type { Activity, Answer, AppEvent, AppInfo, Batch, Payload } from './protocol.ts'

// At most 450 bytes each, so the queue stays under 256 KB and a batch far under the server's 64 KB.
const LONGEST_QUEUE = 500
const LARGEST_BATCH = 50
const SEND_AT = 20
const SEND_AFTER = 30_000
const DAY = 24 * 60 * 60_000
const NEW_SESSION_AFTER = 30 * 60_000
const LONGEST_STRETCH = 30 * 60_000
const FIRST_RETRY = 5_000
const LAST_RETRY = 15 * 60_000
const LONGEST_WAIT_S = 86_400
const COHORT_WEEKS = 12
const LARGEST_VALUE = 9_999_999.99

export type EngineOptions = {
  consentRequired?: boolean
  persistQueue?: boolean
  activityCounts?: boolean
  lifecycleEvents?: boolean
}

/** What `persistQueue` keeps on the device. */
export type Waiting = { batches: Batch[]; events: AppEvent[] }

/** What `activityCounts` keeps on the device: two dates, and the version, to notice an update. */
export type Usage = { lastDay: number; firstWeek: number; version?: string }

export const isEmpty = (waiting: Waiting) => waiting.batches.length === 0 && waiting.events.length === 0

// Days are counted from 1970-01-01, in UTC.
const dayAt = (time: number) => Math.floor(time / DAY)
/** The Monday of that day's week; 1970-01-01 was a Thursday. */
const mondayOf = (day: number) => day - (day + 3) % 7
const iso = (day: number) => new Date(day * DAY).toISOString().slice(0, 10)

/** 5 seconds, doubling to 15 minutes, spread by a fifth either way. */
export function backoff(failures: number, random: number): number {
  const base = Math.min(FIRST_RETRY * 2 ** Math.min(failures - 1, 10), LAST_RETRY)
  return Math.trunc(base * (0.8 + 0.4 * random))
}

/**
 * Decides what is recorded, when it is sent and what happens to each answer. It has no clock, network, storage or
 * timers: the client gives it the time and does what it says. That is what lets every SDK pass the same scenarios
 * (`spec/scenarios.json`).
 *
 * Times are whole milliseconds since 1970; the server takes no fractions.
 */
export class Engine {
  waiting: Waiting = { batches: [], events: [] }
  usage: Usage | undefined
  readonly options: EngineOptions

  private readonly app: AppInfo
  private readonly makeId: () => string

  private enabled = true
  private consent: boolean | undefined
  private isOver = false // refused until the next app start (401, 451)
  private pausedUntil = -Infinity

  private session: string | undefined
  private sessionReported = false
  /** The screen that is open. Kept while nothing may be recorded, but only this one name and never on the device. */
  private screenName: string | undefined
  private foregroundSince: number | undefined
  private backgroundSince: number | undefined

  private isSending = false
  private flush = false
  private waitingSince: number
  private failures = 0
  private retryAt = -Infinity

  constructor(
    app: AppInfo,
    options: EngineOptions,
    saved: { waiting?: Waiting; usage?: Usage },
    now: number,
    makeId: () => string,
  ) {
    this.app = app
    this.options = options
    this.makeId = makeId
    this.waitingSince = now
    if (options.persistQueue && saved.waiting) this.waiting = saved.waiting
    if (options.activityCounts) this.usage = saved.usage
  }

  // What the app does

  /** Whether the person or the app has said no. Nothing recorded may then stay in memory or on the device. */
  private isRefused() { return !this.enabled || this.consent === false }
  private isAllowed() { return !this.isRefused() && !(this.options.consentRequired && this.consent === undefined) }
  private isRecording(now: number) { return this.isAllowed() && !this.isOver && now >= this.pausedUntil }

  setEnabled(value: boolean, now: number) { this.changePermission(now, () => { this.enabled = value }) }
  setConsent(value: boolean, now: number) { this.changePermission(now, () => { this.consent = value }) }

  private changePermission(now: number, change: () => void) {
    const before = this.isAllowed()
    change()
    if (this.isRefused()) {
      this.forgetEverything()
      this.usage = undefined
    } else if (this.isAllowed() && !before && this.foregroundSince !== undefined) {
      // The time before the permission is nobody's business. A yes counts from now on, for the screen that is open too.
      this.foregroundSince = undefined
      this.foreground(now)
      if (this.screenName !== undefined && this.isRecording(now)) this.add({ type: 'screen', name: this.screenName }, now)
    }
  }

  foreground(now: number) {
    if (this.foregroundSince !== undefined) return
    if (this.backgroundSince !== undefined && now - this.backgroundSince >= NEW_SESSION_AFTER) {
      this.endSession()
      this.screenName = undefined
    }
    this.foregroundSince = now
    this.backgroundSince = undefined
    if (!this.isRecording(now)) return
    this.openSession(now)
    if (this.options.lifecycleEvents) this.add({ type: 'event', name: 'app_open' }, now)
  }

  background(now: number) {
    const since = this.foregroundSince
    if (since === undefined) return
    this.foregroundSince = undefined
    this.backgroundSince = now
    if (!this.isRecording(now)) return
    if (this.options.lifecycleEvents) this.add({ type: 'event', name: 'app_background' }, now)
    // A session nobody was told about has no time either.
    if (this.sessionReported && now > since) {
      this.add({ type: 'session_time', duration_ms: Math.min(now - since, LONGEST_STRETCH) }, now)
    }
    this.flush = true
  }

  /** False when the name is refused. */
  screen(name: unknown, now: number): boolean {
    const sent = screenName(name)
    if (sent === undefined) return false
    this.screenName = sent
    if (!this.isRecording(now)) return true
    this.add({ type: 'screen', name: sent }, now)
    return true
  }

  /** False when the name or the value is refused. */
  event(name: unknown, value: unknown, now: number): boolean {
    const sent = eventName(name)
    if (sent === undefined) return false
    if (value !== undefined && !(typeof value === 'number' && value >= 0 && value <= LARGEST_VALUE)) return false
    if (this.isRecording(now)) this.add({ type: 'event', name: sent, value, screen: this.screenName }, now)
    return true
  }

  // Sessions

  /**
   * Reports the session once the app is on screen. What a push or a background task records before that carries the
   * session's ID, but does not count as somebody opening the app.
   */
  private openSession(now: number) {
    if (this.foregroundSince === undefined || this.sessionReported) return
    this.sessionReported = true
    const before = this.usage
    const append = (event: Omit<AppEvent, 'session' | 'at'>) => this.append({ ...event, session: this.sessionId(), at: now }, now)
    if (!this.options.activityCounts) return append({ type: 'session_start' })
    append({ type: 'session_start', active: this.countActivity(now) })
    if (!before) append({ type: 'event', name: 'app_install' })
    else if (before.version && this.app.version && before.version !== this.app.version) append({ type: 'event', name: 'app_update' })
  }

  /**
   * The phone works out whether this is its first session of the day, week and month, so the server never has to
   * recognise it.
   */
  private countActivity(now: number): Activity {
    const today = dayAt(now)
    const last = this.usage?.lastDay
    const firstWeek = this.usage?.firstWeek ?? mondayOf(today)
    this.usage = { lastDay: today, firstWeek, version: this.app.version ?? this.usage?.version }
    const isNewWeek = last === undefined || mondayOf(last) !== mondayOf(today)
    const age = (mondayOf(today) - firstWeek) / 7
    return {
      day: last !== today,
      week: isNewWeek,
      month: last === undefined || iso(last).slice(0, 7) !== iso(today).slice(0, 7),
      cohort: isNewWeek && age >= 0 && age <= COHORT_WEEKS ? iso(firstWeek) : undefined,
    }
  }

  private sessionId(): string { return this.session ??= this.makeId() }

  private endSession() {
    this.session = undefined
    this.sessionReported = false
  }

  // The queue

  private add(event: Omit<AppEvent, 'session' | 'at'>, now: number) {
    this.openSession(now)
    this.append({ ...event, session: this.sessionId(), at: now }, now)
  }

  private append(event: AppEvent, now: number) {
    if (this.waiting.events.length === 0) this.waitingSince = now
    let { batches, events } = this.waiting
    events = [...events, event]
    // The oldest go first, but never out of a batch that is on its way.
    const held = this.isSending ? 1 : 0
    while (events.length + batches.reduce((sum, batch) => sum + batch.events.length, 0) > LONGEST_QUEUE) {
      const oldest = batches[held]
      if (!oldest) events = events.slice(1)
      else {
        const rest = { ...oldest, events: oldest.events.slice(1) }
        batches = [...batches.slice(0, held), ...(rest.events.length > 0 ? [rest] : []), ...batches.slice(held + 1)]
      }
    }
    this.waiting = { batches, events }
  }

  private forgetEverything() {
    this.endSession()
    this.waiting = { batches: [], events: [] }
    this.isSending = false
    this.flush = false
    this.failures = 0
    this.retryAt = -Infinity
  }

  private dropExpired(now: number) {
    const isFresh = (event: AppEvent) => event.at >= now - DAY
    const { batches, events } = this.waiting
    if (events.every(isFresh) && batches.every((batch) => batch.events.every(isFresh))) return
    this.waiting = {
      batches: batches.map((batch) => ({ ...batch, events: batch.events.filter(isFresh) })).filter((batch) => batch.events.length > 0),
      events: events.filter(isFresh),
    }
  }

  // Sending

  /** The batch to send now, if any. Call it after every change and at `nextWake`. */
  poll(now: number): Payload | undefined {
    if (!this.isRecording(now) || this.isSending) return undefined
    this.dropExpired(now)
    if (now < this.retryAt) return undefined
    if (this.waiting.batches.length === 0) {
      const { events } = this.waiting
      if (events.length === 0) {
        this.flush = false
        return undefined
      }
      if (!this.flush && events.length < SEND_AT && now < this.waitingSince + SEND_AFTER) return undefined
      this.waiting = { batches: [{ id: this.makeId(), events: events.slice(0, LARGEST_BATCH) }], events: events.slice(LARGEST_BATCH) }
      this.waitingSince = now
    }
    this.isSending = true
    const batch = this.waiting.batches[0]!
    return { batch_id: batch.id, sent_at: now, app: this.app, events: batch.events }
  }

  /** When `poll` should be called again if nothing else happens. */
  nextWake(now: number): number | undefined {
    if (!this.isRecording(now) || this.isSending || isEmpty(this.waiting)) return undefined
    const due = this.waiting.batches.length === 0 && !this.flush ? this.waitingSince + SEND_AFTER : now
    return Math.max(this.retryAt, due)
  }

  /** `random` is between 0 and 1. It spreads the retries of many phones. */
  finish(id: string, { status, retryAfter, pause }: Answer, now: number, random: number) {
    const batch = this.waiting.batches[0]
    // An answer to a batch that was forgotten in the meantime says nothing about the present.
    if (!this.isSending || batch?.id !== id) return
    this.isSending = false
    const rest = this.waiting.batches.slice(1)
    if (status === 401 || status === 451) {
      this.forgetEverything()
      this.isOver = true
    } else if (status === 413 && batch.events.length > 1) {
      const half = Math.ceil(batch.events.length / 2)
      const halves = [batch.events.slice(0, half), batch.events.slice(half)].map((events) => ({ id: this.makeId(), events }))
      this.waiting = { ...this.waiting, batches: [...halves, ...rest] }
    } else if (status === undefined || status === 408 || status === 429 || status >= 500) {
      this.failures += 1
      this.retryAt = now + (retryAfter === undefined
        ? backoff(this.failures, random)
        : Math.max(FIRST_RETRY, Math.min(retryAfter, LONGEST_WAIT_S) * 1_000))
    } else {
      this.waiting = { ...this.waiting, batches: rest }
      this.failures = 0
      this.retryAt = -Infinity
      if (pause !== undefined && pause > 0) {
        this.forgetEverything()
        this.pausedUntil = now + Math.min(pause, LONGEST_WAIT_S) * 1_000
      }
    }
  }
}
