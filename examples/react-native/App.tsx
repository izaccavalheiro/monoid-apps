import AsyncStorage from '@react-native-async-storage/async-storage'
import { Monoid, routeName } from '@monoid-analytics/react-native'
import * as Application from 'expo-application'
import { getRandomValues } from 'expo-crypto'
import { Pressable, StyleSheet, Text, View } from 'react-native'

// Put the key of an app of yours here. The endpoint is only for a server on this computer.
const KEY = 'mnd_app_00000000000000000000000000000000'
const ENDPOINT: string | undefined = undefined

Monoid.start(KEY, {
  version: Application.nativeApplicationVersion,
  build: Application.nativeBuildVersion,
  getRandomValues,
  storage: AsyncStorage,
  debug: true,
  endpoint: ENDPOINT,
})
Monoid.screen('Home')

const ACTIONS = [
  ['Open an order', () => Monoid.screen(routeName('/order/[id]'))],
  ['Buy', () => Monoid.event('purchase', 9.9)],
  ['Allow analytics', () => Monoid.setEnabled(true)],
  ['Stop analytics', () => Monoid.setEnabled(false)],
] as const

export default function App() {
  return (
    <View style={styles.page}>
      <Text accessibilityRole="header" style={styles.title}>Example</Text>
      {ACTIONS.map(([label, action]) => (
        <Pressable key={label} accessibilityRole="button" onPress={action} style={styles.button}>
          <Text style={styles.label}>{label}</Text>
        </Pressable>
      ))}
    </View>
  )
}

const styles = StyleSheet.create({
  page: { flex: 1, justifyContent: 'center', padding: 24, gap: 12, backgroundColor: '#fff' },
  title: { fontSize: 28, fontWeight: '600', color: '#111' },
  button: { minHeight: 44, justifyContent: 'center', paddingHorizontal: 16, borderRadius: 8, backgroundColor: '#e8e8e8' },
  label: { fontSize: 17, color: '#111' },
})
