import { mock } from 'node:test'
import type { KeyValueStorage } from '../src/storage.ts'
import type { AppInfo, AppEvent } from '../src/protocol.ts'

export const KEY = `mnd_app_${'k'.repeat(32)}`

export type Sent = { url: string; init: RequestInit; body: { batch_id: string; sent_at: number; app: AppInfo; events: AppEvent[] } }

/** A server that notes what arrives. `answer` may be changed between requests. */
export function fakeServer() {
  const server = {
    sent: [] as Sent[],
    answer: (): Response | Promise<Response> => Response.json({ accepted: 1, dropped: 0 }, { status: 202 }),
    types: () => server.sent.flatMap(({ body }) => body.events.map(({ type, name }) => name ?? type)),
  }
  mock.method(globalThis, 'fetch', async (url: string, init: RequestInit) => {
    server.sent.push({ url, init, body: JSON.parse(String(init.body)) })
    return server.answer()
  })
  return server
}

export function fakeStorage(entries: Record<string, string> = {}) {
  const items = new Map(Object.entries(entries))
  const storage: KeyValueStorage = {
    getItem: async (key) => items.get(key) ?? null,
    setItem: async (key, value) => { items.set(key, value) },
    removeItem: async (key) => { items.delete(key) },
  }
  return { items, storage }
}

/** Lets every promise that can settle do so. */
export const settled = async () => { for (let turn = 0; turn < 50; turn++) await Promise.resolve() }
