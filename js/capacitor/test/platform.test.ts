import assert from 'node:assert/strict'
import { after, before, mock, test } from 'node:test'
import { platform, type Native, type Options } from '../src/platform.ts'

before(() => {
  Object.assign(globalThis, { screen: { width: 390, height: 844 } })
  mock.getter(navigator, 'language', () => 'pt-BR')
})
after(() => mock.restoreAll())

function capacitor(os: string, { isActive = true } = {}) {
  const listeners = new Map<string, (state: { isActive: boolean }) => void>()
  const native: Native = {
    Capacitor: { getPlatform: () => os },
    App: {
      getInfo: async () => ({ version: '2.4.1', build: '318' }),
      getState: async () => ({ isActive }),
      addListener: async (event: string, listener: (state: { isActive: boolean }) => void) => { listeners.set(event, listener) },
    },
  }
  return { native, listeners }
}
const describe = (os: string, options: Options = {}) => platform(capacitor(os).native, options).describe()

test('describes the app, and the system only when given the plugin', async () => {
  const app = { platform: 'ios', device: 'phone', os: undefined, version: '2.4.1', build: '318', lang: 'pt' }
  assert.deepEqual(await describe('ios'), app)
  assert.deepEqual(await describe('ios', { language: 'en', device: { getInfo: async () => ({ osVersion: '18.2' }) } }), { ...app, os: '18', lang: 'en' })
  assert.deepEqual(await describe('ios', { device: { getInfo: () => Promise.reject(new Error()) } }), app)
})

test('does not describe a website', async () => assert.equal(await describe('web'), undefined))

for (const os of ['ios', 'android']) {
  test(`follows the app on ${os}`, async () => {
    // At a cold start the app may not be active yet.
    const { native, listeners } = capacitor(os, { isActive: false })
    const calls: string[] = []
    platform(native, {}).observe({ foreground: () => calls.push('foreground'), background: () => calls.push('background') })
    await new Promise(setImmediate)
    assert.deepEqual(calls, [])
    listeners.get('appStateChange')!({ isActive: true })
    // On an iPhone this may be a call that covers the app.
    listeners.get('appStateChange')!({ isActive: false })
    assert.deepEqual(calls, os === 'ios' ? ['foreground'] : ['foreground', 'background'])
    listeners.get('pause')?.({ isActive: false })
    assert.deepEqual(calls, ['foreground', 'background'])
  })
}

test('an app that is on screen already is told at once', async () => {
  const calls: string[] = []
  platform(capacitor('ios').native, {}).observe({ foreground: () => calls.push('foreground'), background: () => calls.push('background') })
  await new Promise(setImmediate)
  assert.deepEqual(calls, ['foreground'])
})

test('keeps its data in Preferences', async () => {
  const items = new Map<string, string>()
  const { storage } = platform(capacitor('ios').native, {
    preferences: {
      get: async ({ key }) => ({ value: items.get(key) ?? null }),
      set: async ({ key, value }) => { items.set(key, value) },
      remove: async ({ key }) => { items.delete(key) },
    },
  })
  await storage!.setItem('a', '1')
  assert.equal(await storage!.getItem('a'), '1')
  await storage!.removeItem('a')
  assert.equal(await storage!.getItem('a'), null)
  assert.equal(platform(capacitor('ios').native, {}).storage, undefined)
})
