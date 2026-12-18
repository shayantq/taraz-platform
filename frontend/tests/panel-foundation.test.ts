import { describe, expect, it } from 'vitest'
import { createBillingApi, getDemoMetadata, getDemoUsageHistory } from '@/api/http'
import { panelRoutes, resumePanelPath, routeAllowed } from '@/app/panel-routes'
import type { OperatorSession } from '@/api/contract'
import { sessionIdentity } from '@/api/permissions'
import { localeLayout, parseAppearance, resolveAppearance } from '@/shared/ui/appearance'
import { matchesSearch } from '@/shared/ui/management'

describe('demo panel foundation', () => {
  it('isolates scoped query identity and rejects unavailable product routes', () => {
    const viewer: OperatorSession = { operator: { id: '42', email: 'viewer@example.test', name: 'Viewer' }, expiresAt: '2027-01-01T00:00:00Z',
      platformOperator: false, scope: { tenantId: '1', orgId: '11', role: 'viewer', permissions: ['workspace.read'] } }
    expect(routeAllowed(viewer, '/dashboard')).toBe(true)
    expect(routeAllowed(viewer, '/dashboard/wallet')).toBe(false)
    expect(routeAllowed(viewer, '/dashboard/access')).toBe(false)
    expect(routeAllowed(viewer, '/dashboard/simulator')).toBe(false)
    expect(sessionIdentity({ ...viewer, scope: { ...viewer.scope!, orgId: '12' } })).not.toBe(sessionIdentity(viewer))
    const disabled = { ...viewer, scope: { ...viewer.scope!, permissions: [] } }
    expect(routeAllowed(disabled, '/dashboard')).toBe(false)
    expect(sessionIdentity(disabled)).not.toBe(sessionIdentity(viewer))
  })

  it('binds API commands to the original organization rather than a mutable browser scope', async () => {
    const originalFetch = globalThis.fetch
    const scopes: (string | null)[] = []
    globalThis.fetch = async (_, options) => {
      scopes.push(new Headers(options?.headers).get('X-Taraz-Organization'))
      return Response.json({ id: '7', secret: 'test-fixture' })
    }
    try {
      const first = createBillingApi('11')
      const second = createBillingApi('12')
      await first.rotateKey('1')
      await second.rotateKey('2')
      await first.rotateKey('1')
      expect(scopes).toEqual(['11', '12', '11'])
    } finally { globalThis.fetch = originalFetch }
  })
  it('searches case-insensitively across visible catalog and resource values', () => {
    expect(matchesSearch('  GPT  ', 'gpt-demo-mini', 'OpenAI (Demo)')).toBe(true)
    expect(matchesSearch('پشتیبانی', 'آوند', 'تیم پشتیبانی')).toBe(true)
    expect(matchesSearch('tz_sample', undefined, 'tz_sample_product')).toBe(true)
    expect(matchesSearch('unknown', null, 'gpt-demo-mini')).toBe(false)
    expect(matchesSearch('   ', undefined)).toBe(true)
  })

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
