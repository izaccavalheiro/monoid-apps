import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { afterEach, beforeEach, mock, test } from 'node:test'
import { Client, type Options, type Platform } from '../src/client.ts'
import { USAGE, WAITING } from '../src/storage.ts'
import { fakeServer, fakeStorage, KEY, settled } from './support.ts'

const START = Date.UTC(2026, 11, 23, 12)
let server: ReturnType<typeof fakeServer>
let uptime = 0
/** Time passes, for the timers and both clocks. */
const pass = async (seconds: number) => {
  uptime += seconds * 1_000
  mock.timers.tick(seconds * 1_000)
  await settled()
}

beforeEach(() => {
  mock.timers.enable({ apis: ['Date', 'setTimeout'], now: START })
  uptime = 1_234.567
  mock.method(performance, 'now', () => uptime)
  server = fakeServer()
})
afterEach(() => {
  mock.timers.reset()
  mock.restoreAll()
})

function launch(options: Options = {}, extra: Partial<Platform> = {}, { key = KEY, client = new Client(), onScreen = true } = {}) {
  let app!: { foreground(): void; background(): void }
  client.start({
    sdk: 'test/0.1.0',
    describe: () => ({ platform: 'ios', device: 'phone', os: '18', version: '2.4.1', build: '318', lang: 'pt' }),
    observe(observed) {
      app = observed
      if (onScreen) app.foreground()
    },
    ...extra,
  }, key, options)
  return { client, app }
}

test('sends what the server expects, without anything that describes the phone', async () => {
  const { client } = launch({}, { headers: { 'User-Agent': 'monoid-test' } })
  client.screen('Pricing')
  client.event('purchase', 9.9)
  await settled()
  assert.equal(server.sent.length, 0)
  await pass(30)

  const [{ url, init, body }] = server.sent as [typeof server.sent[0]]
  assert.equal(url, 'https://api.monoid.website/app/v1/batch')
  assert.deepEqual(init.headers, { Authorization: `Bearer ${KEY}`, 'Content-Type': 'application/json', 'Accept-Language': '*', 'User-Agent': 'monoid-test' })
  assert.deepEqual([init.method, init.credentials, init.cache, init.redirect, init.referrerPolicy], ['POST', 'omit', 'no-store', 'error', 'no-referrer'])
  assert.deepEqual(body.app, { platform: 'ios', device: 'phone', os: '18', version: '2.4.1', build: '318', lang: 'pt', sdk: 'test/0.1.0' })
  assert.match(body.batch_id, /^[0-9a-f]{32}$/)
  assert.equal(body.sent_at, START + 30_000)
  const session = body.events[0]!.session
  assert.match(session, /^[0-9a-f]{32}$/)
  assert.deepEqual(body.events, [
    { type: 'session_start', session, at: START },
    { type: 'screen', session, at: START, name: 'Pricing' },
    { type: 'event', session, at: START, name: 'purchase', value: 9.9, screen: 'Pricing' },
  ])
})

test('records nothing before the start, and starts once', async () => {
  const client = new Client()
  client.screen('Early')
  launch({}, {}, { client })
  launch({ endpoint: 'https://elsewhere.example' }, {}, { client })
  await pass(30)
  assert.deepEqual(server.types(), ['session_start'])
  assert.equal(server.sent.length, 1)
})

test('an opt-out given before the start holds from the first moment', async () => {
  const { items, storage } = fakeStorage({ [USAGE]: '{"lastDay":20000,"firstWeek":19995}', [WAITING]: 'broken' })
  const client = new Client()
  client.setEnabled(false)
  launch({ persistQueue: true, activityCounts: true }, { storage }, { client })
  client.screen('Home')
  await pass(60)
  assert.equal(server.sent.length, 0)
  assert.equal(items.size, 0)
})

test('with consent required, nothing is sent or stored before the answer', async () => {
  const { items, storage } = fakeStorage()
  const { client } = launch({ consent: 'required', persistQueue: true, activityCounts: true }, { storage })
  client.screen('Home')
  await pass(60)
  assert.deepEqual([server.sent.length, items.size], [0, 0])
  client.setConsent(true)
  client.screen('Pricing')
  await pass(30)
  assert.deepEqual(server.types(), ['session_start', 'app_install', 'Home', 'Pricing'])
  client.setConsent(false)
  await settled()
  assert.equal(items.size, 0)
})

test('an unknown consent option or answer never records', async () => {
  const { client } = launch({ consent: 'requird' as 'required' })
  client.setConsent('no' as unknown as boolean)
  client.screen('Home')
  await pass(60)
  assert.equal(server.sent.length, 0)
})

test('without an opt-in, nothing is stored, and what an earlier version stored is deleted', async () => {
  const { items, storage } = fakeStorage({ [USAGE]: '{}', [WAITING]: '{}', other: 'stays' })
  const { client } = launch({}, { storage })
  client.screen('Home')
  await settled()
  assert.deepEqual([...items.keys()], ['other'])
})

test('a kept queue is sent after a restart, and deleted once it arrived', async () => {
  const { items, storage } = fakeStorage()
  launch({ persistQueue: true }, { storage }).client.screen('Home')
  await settled()
  assert.ok(items.has(WAITING))
  // The process dies here: its timer never fires.
  mock.timers.reset()
  mock.timers.enable({ apis: ['Date', 'setTimeout'], now: START + 60_000 })
  launch({ persistQueue: true }, { storage }, { onScreen: false })
  await settled()
  await pass(30)
  assert.deepEqual(server.types(), ['session_start', 'Home'])
  assert.equal(items.has(WAITING), false)
})

test('a slow write cannot bring back what an opt-out deleted', async () => {
  const { items, storage } = fakeStorage()
  const slow = { ...storage, setItem: async (key: string, value: string) => { await settled(); items.set(key, value) } }
  const { client } = launch({ persistQueue: true, activityCounts: true }, { storage: slow })
  await Promise.resolve()
  client.screen('Home')
  client.setEnabled(false)
  for (let turn = 0; turn < 10; turn++) await settled()
  assert.equal(items.size, 0)
})

test('a storage that fails or never answers does not stop anything', async () => {
  const fails = { getItem: () => Promise.reject(new Error()), setItem: () => { throw new Error() }, removeItem: () => Promise.reject(new Error()) }
  launch({ persistQueue: true, activityCounts: true }, { storage: fails })
  await pass(30)
  assert.equal(server.sent.length, 1)

  launch({ persistQueue: true }, { storage: { ...fakeStorage().storage, getItem: () => new Promise(() => {}) } })
  await pass(5)
  await pass(30)
  assert.equal(server.sent.length, 2)
})

test('tries again after a failure or a silent server, with the same batch', async () => {
  mock.method(Math, 'random', () => 0.5)
  server.answer = () => { throw new TypeError('no network') }
  launch()
  await settled()
  await pass(30)
  server.answer = () => new Promise(() => {})
  await pass(5)
  assert.equal(server.sent.length, 2)
  server.answer = () => new Response(null, { status: 503, headers: { 'Retry-After': '60' } })
  await pass(15)
  await pass(10)
  assert.equal(server.sent.length, 3)
  await pass(59)
  assert.equal(server.sent.length, 3)
  await pass(1)
  assert.equal(server.sent.length, 4)
  assert.equal(new Set(server.sent.map(({ body }) => body.batch_id)).size, 1)
})

test('stays quiet when the server says so', async () => {
  server.answer = () => Response.json({ accepted: 0, dropped: 1, pause_s: 3600 }, { status: 202 })
  const { client } = launch()
  await settled()
  await pass(30)
  client.screen('Home')
  await pass(3_599)
  assert.equal(server.sent.length, 1)

  server.answer = () => Response.json({ error: 'invalid key' }, { status: 401 })
  await pass(1)
  client.screen('Home')
  await pass(30)
  assert.equal(server.sent.length, 2)
  client.screen('Home')
  await pass(86_400)
  assert.equal(server.sent.length, 2)
})

test('counts the time the phone slept, and ignores a clock that is set back', async () => {
  const { app } = launch()
  await settled()
  await pass(10)
  app.background()
  await settled()
  // 40 minutes pass, which the steady clock misses.
  mock.timers.setTime(START + 10_000 + 40 * 60_000)
  app.foreground()
  await pass(30)
  const [first, second] = server.sent.map(({ body }) => body.events)
  assert.deepEqual(first!.map(({ type, duration_ms }) => [type, duration_ms]), [['session_start', undefined], ['session_time', 10_000]])
  assert.equal(second![0]!.type, 'session_start')
  assert.notEqual(second![0]!.session, first![0]!.session)
  assert.equal(second![0]!.at, START + 10_000 + 40 * 60_000)

  app.background()
  await settled()
  mock.timers.setTime(START - 86_400_000)
  app.foreground()
  await settled()
  await pass(30)
  assert.ok(server.sent.every(({ body }, index, all) => index === 0 || body.sent_at >= all[index - 1]!.body.sent_at))
})

test('does not start with a wrong key, an open endpoint, weak random numbers or on a website', async () => {
  const warnings = mock.method(console, 'warn', () => {})
  const attempts: Array<[Options, Partial<Platform>, string?]> = [
    [{}, {}, 'mnd_live_x'],
    [{ endpoint: 'http://api.example.com' }, {}],
    [{ endpoint: 'http://localhost.example.com' }, {}],
    [{ endpoint: 'https://user@example.com' }, {}],
    [{}, { getRandomValues: () => {} }],
    [{}, { getRandomValues: () => { throw new Error() } }],
    [{}, { describe: () => undefined }],
    [{}, { describe: () => { throw new Error() } }],
  ]
  for (const [options, platform, key] of attempts) {
    const { client } = launch(options, platform, { key })
    client.screen('Home')
    await pass(60)
  }
  assert.equal(server.sent.length, 0)
  // Without `debug`, only the missing generator is worth a warning: it needs a line of code.
  assert.equal(warnings.mock.callCount(), 2)
})

test('a server on this computer may answer over http', async () => {
  launch({ endpoint: 'http://10.0.2.2:8787/' })
  await settled()
  await pass(30)
  assert.equal(server.sent[0]!.url, 'http://10.0.2.2:8787/app/v1/batch')
})

test('debug never repeats a refused name', async () => {
  const lines = mock.method(console, 'info', () => {})
  const { client } = launch({ debug: true })
  client.screen('ana@example.com')
  client.event('Ana Silva')
  await settled()
  await pass(30)
  const log = lines.mock.calls.map(({ arguments: [line] }) => String(line)).join('\n')
  assert.match(log, /A screen name was refused/)
  assert.match(log, /An event was refused/)
  assert.match(log, /Sending 1 events/)
  assert.doesNotMatch(log, /ana/i)
})

test('no package reads an identifier of the device', () => {
  const js = new URL('../../', import.meta.url)
  for (const name of ['app-core', 'react-native', 'capacitor']) {
    for (const file of readdirSync(new URL(`${name}/src/`, js))) {
      const code = readFileSync(new URL(`${name}/src/${file}`, js), 'utf8')
      assert.doesNotMatch(code, /getId\(|identifierForVendor|idfa|androidId|advertising(?! ID)|userAgent|localStorage|indexedDB|document\.cookie|canvas/i, file)
    }
  }
})
