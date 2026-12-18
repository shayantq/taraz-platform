import { useEffect, useState } from 'react'
import { Monitor, Moon, Sun } from 'lucide-react'

export const localeLayout = {
  fa: { language: 'fa', direction: 'rtl' },
  en: { language: 'en', direction: 'ltr' },
} as const

export type Appearance = 'system' | 'light' | 'dark'
const appearanceKey = 'taraz.appearance'
const prefersDark = '(prefers-color-scheme: dark)'

export function parseAppearance(value: unknown): Appearance {
  return value === 'light' || value === 'dark' ? value : 'system'
}

export function resolveAppearance(preference: Appearance, systemDark: boolean): 'light' | 'dark' {
  return preference === 'system' ? (systemDark ? 'dark' : 'light') : preference
}

export function useAppearance() {
  const [preference, setPreference] = useState<Appearance>(() => {
    try {
      return parseAppearance(window.localStorage.getItem(appearanceKey))
    } catch {
      return 'system'
    }
  })

  useEffect(() => {
    const media = window.matchMedia(prefersDark)
    function syncAppearance() {
      const theme = resolveAppearance(preference, media.matches)
      document.documentElement.dataset.theme = theme
      document.querySelector('meta[name="theme-color"]')?.setAttribute('content', theme === 'dark' ? '#101522' : '#F5F7FC')
    }
    syncAppearance()
    media.addEventListener('change', syncAppearance)
    return () => media.removeEventListener('change', syncAppearance)
  }, [preference])

  function selectPreference(value: Appearance) {
    setPreference(value)
    try {
      window.localStorage.setItem(appearanceKey, value)
    } catch {
      // The preference remains usable for the current page with storage disabled.
    }
  }

  return { preference, selectPreference }
}

export function AppearanceSelect({ preference, selectPreference }: ReturnType<typeof useAppearance>) {
  return (
    <label className="appearance-control">
      {preference === 'dark' ? <Moon size={16} aria-hidden /> : preference === 'light' ? <Sun size={16} aria-hidden /> : <Monitor size={16} aria-hidden />}
      <span className="sr-only">تم نمایش</span>
      <select value={preference} onChange={event => selectPreference(parseAppearance(event.target.value))}>
        <option value="system">تم سیستم</option>
        <option value="light">روشن</option>
        <option value="dark">تاریک</option>
      </select>
    </label>
  )
}
