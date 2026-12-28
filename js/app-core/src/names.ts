/** The rules for names, the same as the server's. `spec/names.json` holds the cases both must pass. */

// Matches count as somebody's ID and become "*". The order matters: a UUID is also a long token.
const IDS = [
  /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi,
  /(?=[A-Za-z0-9_-]*[0-9])[A-Za-z0-9_-]{20,}/g,
  /(?=[a-f]*[0-9])[0-9a-f]{8,}/gi,
  /[0-9](?:[ ._/-]*[0-9]){4,}/g,
]
const SCREEN = /^(?=[ _.-]*[A-Za-z0-9/*])[A-Za-z0-9 _./*-]{1,128}$/
const EVENT = /^[a-z0-9_][a-z0-9_-]{0,63}$/
const REFUSED_IN_EVENT = /^js_(error|rejection|warning)_|[0-9]{5}|(?=[a-f]*[0-9])[0-9a-f]{8}|(?=[a-z]*[0-9])[a-z0-9]{20}/
const KEY = /^mnd_app_[A-Za-z0-9_-]{32}$/

/** The screen name to send, or undefined when the server would refuse it. */
export function screenName(name: unknown): string | undefined {
  if (typeof name !== 'string') return undefined
  const trimmed = name.trim()
  // Checked first, so that no pattern below runs on a text of unlimited length.
  if (!SCREEN.test(trimmed)) return undefined
  return IDS.reduce((text, id) => text.replace(id, '*'), trimmed)
}

/** The event name to send, or undefined when the server would refuse it. */
export function eventName(name: unknown): string | undefined {
  if (typeof name !== 'string') return undefined
  const lower = name.toLowerCase()
  return EVENT.test(lower) && !REFUSED_IN_EVENT.test(lower) ? lower : undefined
}

export const isKey = (key: unknown): key is string => typeof key === 'string' && KEY.test(key)

/**
 * A screen name from a router's pattern, never from the filled-in address: `/user/[id]` and `/user/:id` become
 * `/user/*`. Takes Expo Router's segments too, whose groups, such as `(tabs)`, are left out.
 */
export function routeName(pattern: string | readonly string[]): string {
  const isPath = typeof pattern !== 'string' || pattern.startsWith('/')
  const parts = (typeof pattern === 'string' ? pattern.split('/') : pattern)
    .filter((part) => part !== '' && !/^\(.*\)$/.test(part))
    .map((part) => /^[:*[]/.test(part) ? '*' : part.replace(/^\+/, ''))
  return (isPath ? '/' : '') + parts.join('/')
}
