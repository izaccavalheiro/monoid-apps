import type { Usage, Waiting } from './engine.ts'
import type { AppEvent, Batch } from './protocol.ts'

/** Where the opt-ins keep their two entries. Async Storage has this shape. */
export type KeyValueStorage = {
  getItem(key: string): Promise<string | null>
  setItem(key: string, value: string): Promise<unknown>
  removeItem(key: string): Promise<unknown>
}

export const WAITING = 'website.monoid.queue'
export const USAGE = 'website.monoid.usage'

/**
 * Writes one entry after another, and only the newest value of each, so that a slow write can never bring back what a
 * later opt-out deleted. Every failure is ignored: the app must never notice this.
 */
export class Store {
  private readonly storage: KeyValueStorage
  private readonly next = new Map<string, string | null>()
  private isWriting = false

  constructor(storage: KeyValueStorage) { this.storage = storage }

  /** `null` deletes the entry. */
  put(key: string, value: string | null) {
    this.next.set(key, value)
    if (!this.isWriting) void this.write()
  }

  private async write() {
    this.isWriting = true
    for (let entry = this.take(); entry; entry = this.take()) {
      const [key, value] = entry
      try {
        await (value === null ? this.storage.removeItem(key) : this.storage.setItem(key, value))
      } catch { /* Nothing useful can be done about it. */ }
    }
    this.isWriting = false
  }

  private take(): [string, string | null] | undefined {
    const entry = this.next.entries().next().value
    if (entry) this.next.delete(entry[0])
    return entry
  }

  /** What was stored, or undefined when there is nothing, or nothing that makes sense. */
  async read<T>(key: string, parse: (value: unknown) => T | undefined): Promise<T | undefined> {
    try {
      const text = await this.storage.getItem(key)
      return text ? parse(JSON.parse(text)) : undefined
    } catch {
      return undefined
    }
  }
}

type Fields = Record<string, unknown>
const isObject = (value: unknown): value is Fields => typeof value === 'object' && value !== null
const isEvent = (value: unknown): value is AppEvent =>
  isObject(value) && typeof value.type === 'string' && typeof value.session === 'string' && Number.isInteger(value.at)
const areEvents = (value: unknown): value is AppEvent[] => Array.isArray(value) && value.every(isEvent)
const isBatch = (value: unknown): value is Batch => isObject(value) && typeof value.id === 'string' && areEvents(value.events)

export const parseWaiting = (value: unknown): Waiting | undefined =>
  isObject(value) && Array.isArray(value.batches) && value.batches.every(isBatch) && areEvents(value.events)
    ? { batches: value.batches, events: value.events }
    : undefined

export const parseUsage = (value: unknown): Usage | undefined =>
  isObject(value) && Number.isInteger(value.lastDay) && Number.isInteger(value.firstWeek)
    ? {
        lastDay: value.lastDay as number,
        firstWeek: value.firstWeek as number,
        version: typeof value.version === 'string' ? value.version : undefined,
      }
    : undefined
