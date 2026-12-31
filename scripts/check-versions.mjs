// Every SDK is released under one version, written in several files. This fails when they differ, or when they are not
// the version given: `node scripts/check-versions.mjs 0.1.0`.
import { readFileSync } from 'node:fs'

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8')
const files = {
  'Sources/Monoid/Version.swift': /"(.+)"/,
  'android/monoid/src/main/kotlin/website/monoid/Version.kt': /"(.+)"/,
  'js/app-core/package.json': /"version": "(.+)"/,
  'js/react-native/package.json': /"version": "(.+)"/,
  'js/react-native/package.json (app-core)': /"@monoid-analytics\/app-core": "(.+)"/,
  'js/react-native/src/platform.ts': /SDK = 'react-native\/(.+)'/,
  'js/capacitor/package.json': /"version": "(.+)"/,
  'js/capacitor/package.json (app-core)': /"@monoid-analytics\/app-core": "(.+)"/,
  'js/capacitor/src/platform.ts': /SDK = 'capacitor\/(.+)'/,
  'flutter/pubspec.yaml': /^version: (.+)$/m,
  'flutter/lib/src/flutter_platform.dart': /sdkVersion = '(.+)'/,
  'flutter/CHANGELOG.md': /^## (.+)$/m,
}

const found = Object.entries(files).map(([file, pattern]) => [file, read(file.split(' ')[0]).match(pattern)?.[1]])
const expected = process.argv[2] ?? found[0][1]
const wrong = found.filter(([, version]) => version !== expected)

for (const [file, version] of wrong) console.error(`${file}: ${version ?? 'no version found'}, expected ${expected}`)
if (wrong.length > 0) process.exit(1)
console.log(`All ${found.length} places say ${expected}.`)
