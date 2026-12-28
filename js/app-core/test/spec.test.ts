// `spec/README.md` explains the format of these files.
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { backoff, Engine, type EngineOptions, type Usage, type Waiting } from '../src/engine.ts'
import { eventName, routeName, screenName } from '../src/names.ts'
import { appInfo, type Payload } from '../src/protocol.ts'
import { parseUsage, parseWaiting } from '../src/storage.ts'

const spec = (name: string) => JSON.parse(readFileSync(new URL(`../../../spec/${name}.json`, import.meta.url), 'utf8'))
const names = spec('names')
const makeId = () => randomUUID().replaceAll('-', '')
const app = (version = '1.0.0') => appInfo({ platform: 'android', device: 'phone', os: '14', version, build: '1', lang: 'en' }, 'test/0.1.0')
/** What arrives: fields without a value are not sent. */
const sent = <T>(value: T): T => JSON.parse(JSON.stringify(value))

test('screen names', () => {
  for (const { name, sent } of names.screens) assert.equal(screenName(name) ?? null, sent, name)
  for (const name of [undefined, null, 5, {}]) assert.equal(screenName(name), undefined)
})

test('event names', () => {
  for (const { name, sent } of names.events) assert.equal(eventName(name) ?? null, sent, name)
  assert.equal(eventName(undefined), undefined)
})

test('event values', () => {
  const isTaken = (value: unknown) => new Engine(app(), {}, {}, 0, makeId).event('total', value, 0)
  for (const { value, sent } of names.values) assert.equal(isTaken(value), sent, String(value))
  for (const value of [NaN, Infinity, '9.9', null]) assert.equal(isTaken(value), false, String(value))
})

test('app details', () => {
  for (const { field, value, sent } of names.app) {
    const info: Record<string, unknown> = appInfo({ platform: 'ios', device: 'phone', [field]: value }, 'test/0.1.0')
    assert.equal(info[field] ?? null, sent, `${field} ${value}`)
  }
})

test('backoff', () => {
  for (const { failures, random, ms } of spec('backoff')) assert.equal(backoff(failures, random), ms)
})

test('names from the patterns of a router', () => {
  const cases: Array<[string | string[], string]> = [
    ['Pricing', 'Pricing'], ['/user/:id/edit', '/user/*/edit'], ['/files/*', '/files/*'], ['/', '/'],
    [['(tabs)', 'user', '[id]'], '/user/*'], [['docs', '[...rest]'], '/docs/*'], [[], '/'], [['+not-found'], '/not-found'],
  ]
  for (const [pattern, name] of cases) {
    assert.equal(routeName(pattern), name)
    assert.equal(screenName(name), name)
  }
})

const scenarios: Scenario[] = spec('scenarios')
test('there are scenarios', () => assert.ok(scenarios.length > 30))
for (const scenario of scenarios) test(scenario.name, () => play(scenario))

type Step = Record<string, any>
type Scenario = { name: string; options?: Record<string, unknown>; steps: Step[] }

/** Plays a scenario against the engine, asking after every step whether something is to be sent. */
function play({ options = {}, steps }: Scenario) {
  const settings: EngineOptions = {
    consentRequired: options.consent === 'required', persistQueue: !!options.persist_queue,
    activityCounts: !!options.activity_counts, lifecycleEvents: !!options.lifecycle_events,
  }
  let now = Date.UTC(2026, 11, 23)
  const start = (version?: string, saved: { waiting?: Waiting; usage?: Usage } = {}) => new Engine(app(version), settings, saved, now, makeId)
  let engine = start()
  let batch: Payload | undefined
  let onItsWay: string | undefined
  const sessions = new Map<string, string>()
  const batches = new Map<string, string>()

  const perform = (step: Step, place: string) => {
    const actions: Record<string, () => void> = {
      foreground: () => engine.foreground(now),
      background: () => engine.background(now),
      screen: () => engine.screen(step.name, now),
      event: () => engine.event(step.name, step.value, now),
      consent: () => engine.setConsent(step.value, now),
      enabled: () => engine.setEnabled(step.value, now),
      wait: () => { now += step.s * 1_000 },
      answer: () => {
        assert.ok(onItsWay, `${place}: nothing is on its way`)
        engine.finish(onItsWay, { status: step.status ?? undefined, retryAfter: step.retry_after, pause: step.pause_s }, now, 0.5)
        onItsWay = undefined
      },
      // Through JSON, as in the storage.
      restart: () => {
        const usage = engine.usage && parseUsage(sent(engine.usage))
        engine = start(step.version, { waiting: parseWaiting(sent(engine.waiting)), usage })
      },
    }
    const action = actions[step.do]
    assert.ok(action, `${place}: unknown step ${step.do}`)
    action()
  }

  const check = (step: Step, place: string) => {
    if (step.expect === 'nothing') return assert.equal(batch, undefined, place)
    if (step.expect === 'wake') {
      const wake = engine.nextWake(now)
      return assert.equal(wake === undefined ? null : (wake - now) / 1_000, step.in_s, place)
    }
    assert.equal(step.expect, 'send', `${place}: unknown expectation`)
    assert.ok(batch, `${place}: nothing was sent`)
    const { batch_id, sent_at, events } = sent(batch)
    batch = undefined
    assert.equal(sent_at, now, place)
    if (step.count !== undefined) assert.equal(events.length, step.count, place)
    if (step.batch) same(batches, step.batch, batch_id, place)
    if (step.all_named) assert.ok(events.every(({ name }) => name === step.all_named), place)
    if (!step.events) return
    assert.deepEqual(events.map(({ type }) => type), step.events.map(({ type }: Step) => type), place)
    events.forEach((event, index) => {
      const { ago_s, session, ...fields } = step.events[index]
      same(sessions, session, event.session, place)
      assert.deepEqual(event, { ...fields, session: event.session, at: now - ago_s * 1_000 }, place)
    })
  }

  steps.forEach((step, index) => {
    const place = `step ${index + 1}`
    if (!step.do) return check(step, place)
    assert.equal(batch, undefined, `${place}: a batch was sent that the scenario does not mention`)
    for (let time = 0; time < (step.times ?? 1); time++) {
      perform(step, place)
      const next = engine.poll(now)
      if (!next) continue
      assert.equal(batch, undefined, `${place}: two batches at once`)
      batch = next
      onItsWay = next.batch_id
    }
  })
  assert.equal(batch, undefined, 'a batch was sent after the last step')
}

/** The same label must always mean the same ID, and another label another one. */
function same(known: Map<string, string>, label: string, id: string, place: string) {
  const before = known.get(label)
  if (before !== undefined) return assert.equal(id, before, `${place}: ${label} changed`)
  assert.ok(![...known.values()].includes(id), `${place}: ${label} should be new`)
  known.set(label, id)
}
