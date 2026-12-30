import { Device } from '@capacitor/device'
import { Preferences } from '@capacitor/preferences'
import { Monoid, routeName } from '@monoid-analytics/capacitor'

// Put the key of an app of yours here. The endpoint is only for a server on this computer.
const KEY = 'mnd_app_00000000000000000000000000000000'
const ENDPOINT: string | undefined = undefined

Monoid.start(KEY, { device: Device, preferences: Preferences, debug: true, endpoint: ENDPOINT })
Monoid.screen('Home')

const actions: Record<string, () => void> = {
  order: () => Monoid.screen(routeName('/order/:id')),
  buy: () => Monoid.event('purchase', 9.9),
  allow: () => Monoid.setEnabled(true),
  stop: () => Monoid.setEnabled(false),
}
for (const [id, action] of Object.entries(actions)) document.getElementById(id)?.addEventListener('click', action)
