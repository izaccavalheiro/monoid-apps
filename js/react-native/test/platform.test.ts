import assert from 'node:assert/strict'
import { test } from 'node:test'
import { navigationTracker, platform, type Options, type ReactNative } from '../src/platform.ts'

function reactNative(os: Partial<ReactNative['Platform']>, { width = 390, height = 844, state = 'active' as string | null } = {}) {
  const listeners: Array<(state: string) => void> = []
  const native: ReactNative = {
    AppState: { currentState: state, addEventListener: (_, listener) => { listeners.push(listener) } },
    Dimensions: { get: () => ({ width, height }) },
    Platform: { OS: 'ios', Version: '18.2', constants: {}, ...os },
  }
  return { native, say: (state: string) => { for (const listener of listeners) listener(state) } }
}
const describe = (os: Partial<ReactNative['Platform']>, options: Options = { language: 'pt-BR' }, size = {}) =>
  platform(reactNative(os, size).native, options).describe()

test('describes an iPhone and an iPad', () => {
  assert.deepEqual(describe({}, { version: '2.4.1', build: '318', language: 'pt_BR' }), { platform: 'ios', device: 'phone', os: '18', version: '2.4.1', build: '318', lang: 'pt' })
  assert.deepEqual(describe({ isPad: true }), { platform: 'ios', device: 'tablet', os: '18', version: undefined, build: undefined, lang: 'pt' })
})

test('describes Android by its version, not its API level', () => {
  const android = (constants: object, size = {}) => describe({ OS: 'android', Version: 34, constants }, undefined, size)
  assert.deepEqual(android({ Release: '14' }), { platform: 'android', device: 'phone', os: '14', version: undefined, build: undefined, lang: 'pt' })
  assert.equal((android({ Release: '8.1.0' }) as { os: string }).os, '8')
  assert.equal((android({ Release: '14' }, { width: 1280, height: 800 }) as { device: string }).device, 'tablet')
  assert.equal((android({ Release: '14', uiMode: 'tv' }) as { device: string }).device, 'tv')
  assert.equal((android({ Release: '14', uiMode: 'watch' }) as { device: string }).device, 'watch')
})

test('takes the language of the phone without the region', () => {
  assert.match((describe({}, {}) as { lang: string }).lang, /^[a-z]{2,3}$/)
})

test('does not describe a website', () => assert.equal(describe({ OS: 'web' }), undefined))

test('follows the app, and takes a covered app for one on screen', () => {
  const { native, say } = reactNative({}, { state: 'unknown' })
  const calls: string[] = []
  platform(native, {}).observe({ foreground: () => calls.push('foreground'), background: () => calls.push('background') })
  assert.deepEqual(calls, [])
  for (const state of ['active', 'inactive', 'background', 'active']) say(state)
  assert.deepEqual(calls, ['foreground', 'background', 'foreground'])
})

test('reports a screen of React Navigation once, by its name', () => {
  const names: string[] = []
  let route: { key: string; name: string } | undefined
  const track = navigationTracker({ getCurrentRoute: () => route }, (name) => names.push(name))
  track()
  for (const next of [{ key: 'a', name: 'Home' }, { key: 'a', name: 'Home' }, { key: 'b', name: 'Order' }, { key: 'c', name: 'Order' }, { key: 'a', name: 'Home' }]) {
    route = next
    track()
  }
  assert.deepEqual(names, ['Home', 'Order', 'Order', 'Home'])
})
