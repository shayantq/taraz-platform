import { describe, expect, it } from 'vitest'
import { createPreviewApi, demoCredentials, getPreviewOverview } from '@/api/preview'
import { MAIN_ORG, seedDemo } from '@/api/seed'

const now = new Date('2026-11-26T15:00:00Z')

describe('phase 1 contract', () => {
  it('serializes monetary amounts, window totals, and recent rows for an organization', () => {
    const seed = seedDemo(now)
    const week = getPreviewOverview(seed, MAIN_ORG, 7, now)
    const month = getPreviewOverview(seed, MAIN_ORG, 30, now)
    expect(week.walletBalance).toBe('128450.00')
    expect(week.currency).toBe('TOMAN')
    expect(week.spendTrend).toHaveLength(7)
    expect(month.spendTrend).toHaveLength(30)
    expect(week.requestCount).toBe(week.spendTrend.reduce((total, day) => total + day.requestCount, 0))
    expect(week.requestCount).toBeLessThan(month.requestCount)
    expect(week.monthlySpend).toBe(month.monthlySpend)
    expect(week.recentRequests).toHaveLength(6)
    expect(week.recentRequests.every(row => row.chargedCost.match(/^\d+\.\d{2}$/))).toBe(true)
    expect(JSON.stringify(week)).not.toMatch(/"(hash|secret|password)"/)
  })

  it('scopes project rows and budget without narrowing the organization wallet or monthly cost', () => {
    const seed = seedDemo(now)
    const org = getPreviewOverview(seed, MAIN_ORG, 30, now)
    const project = getPreviewOverview(seed, MAIN_ORG, 30, now, 'pr-support')
    expect(project.walletBalance).toBe(org.walletBalance)
    expect(project.monthlySpend).toBe(org.monthlySpend)
    expect(project.requestCount).toBeLessThan(org.requestCount)
    expect(project.project).toMatchObject({ id: 'pr-support', budgetCap: '60000.00' })
    expect(project.recentRequests.every(row => row.projectName === project.project?.name)).toBe(true)
    expect(project.recentRequests.every(row => /^\d+\.\d{4}$/.test(row.inputRate))).toBe(true)
  })

  it('returns a genuine empty report for an unused organization', () => {
    const overview = getPreviewOverview(seedDemo(now), 'org-quota', 7, now)
    expect(overview.requestCount).toBe(0)
    expect(overview.recentRequests).toEqual([])
    expect(overview.spendTrend.every(item => item.chargedCost === '0.00')).toBe(true)
  })

  it('requires a valid demo session and drops it at expiry or sign-out', async () => {
    let current = now
    const memory = new Map<string, string>()
    const api = createPreviewApi({
      getItem: key => memory.get(key) ?? null,
      setItem: (key, value) => { memory.set(key, value) },
      removeItem: key => { memory.delete(key) },
    }, () => current)

    await expect(api.listOrganizations()).rejects.toMatchObject({ response: { error: { code: 'AUTH_REQUIRED' } } })
    await expect(api.signIn({ ...demoCredentials, password: 'invalid' })).rejects.toMatchObject({ response: { error: { code: 'AUTH_INVALID' } } })
    const session = await api.signIn(demoCredentials)
    expect(await api.getSession()).toEqual(session)
    expect((await api.listOrganizations()).items).toHaveLength(6)
    current = new Date(session.expiresAt)
    expect(await api.getSession()).toBeNull()
    await api.signIn(demoCredentials)
    await api.signOut()
    expect(await api.getSession()).toBeNull()
    expect(memory.size).toBe(0)
  })
})
