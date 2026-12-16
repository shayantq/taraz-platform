import { describe, expect, it } from 'vitest'
import { getDemoMetadata, getDemoUsageHistory } from '@/api/http'
import { panelRoutes, resumePanelPath } from '@/app/panel-routes'
import { localeLayout, parseAppearance, resolveAppearance } from '@/shared/ui/appearance'

describe('demo panel foundation', () => {
  it('preserves panel URLs and opens allowed deep links after sign-in', () => {
    expect(panelRoutes.map(route => route.path)).toEqual([
      '/dashboard',
      '/dashboard/organizations',
      '/dashboard/keys',
      '/dashboard/models',
      '/dashboard/wallet',
      '/dashboard/simulator',
      '/dashboard/monitoring',
    ])
    const receiptLink = '/dashboard/monitoring?tab=history&request=fixture#history-title'
    expect(resumePanelPath(receiptLink)).toBe(receiptLink)
    expect(resumePanelPath('//example.test/dashboard')).toBe('/dashboard')
    expect(resumePanelPath('/dashboard/future-product')).toBe('/dashboard')
  })

  it('loads metadata independently and follows usage cursors on the same cutoff', async () => {
    const originalFetch = globalThis.fetch
    const requests: string[] = []
    const metadata = { organizations: [], projects: [], keys: [], models: [], ledger: [], alerts: [], pricing: [] }
    globalThis.fetch = async (input) => {
      const path = String(input)
      requests.push(path)
      if (path === '/api/v1/dashboard/snapshot') return Response.json(metadata)
      const secondPage = new URL(path, 'https://taraz.test').searchParams.has('cursor')
      return Response.json({ items: [], nextCursor: secondPage ? null : 'next' })
    }
    try {
      expect(await getDemoMetadata()).toEqual(metadata)
      expect(requests).toEqual(['/api/v1/dashboard/snapshot'])
      expect(await getDemoUsageHistory()).toEqual({ logs: [], archive: [] })
      const [first, second] = requests.slice(1).map(path => new URL(path, 'https://taraz.test'))
      expect(first.pathname).toBe('/api/v1/reports/usage-logs')
      expect(first.searchParams.get('to')).toBeTruthy()
      expect(second.searchParams.get('to')).toBe(first.searchParams.get('to'))
      expect(second.searchParams.get('cursor')).toBe('next')
    } finally {
      globalThis.fetch = originalFetch
    }
  })

  it('uses the system appearance unless explicitly overridden and defines both directions', () => {
    expect(parseAppearance(null)).toBe('system')
    expect(parseAppearance('unknown')).toBe('system')
    expect(resolveAppearance('system', true)).toBe('dark')
    expect(resolveAppearance('system', false)).toBe('light')
    expect(resolveAppearance('light', true)).toBe('light')
    expect(resolveAppearance('dark', false)).toBe('dark')
    expect(localeLayout.fa.direction).toBe('rtl')
    expect(localeLayout.en.direction).toBe('ltr')
  })
})
