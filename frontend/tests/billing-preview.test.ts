import { describe, expect, it } from 'vitest'
import { billingStorageKey, createBillingPreview } from '@/api/billing-preview'
import { MAIN_KEY, MAIN_MODEL, MAIN_ORG } from '@/api/seed'
import type { SimulationInput } from '@/api/types'
import { DAY_MS } from '@/lib/format'

const start = Date.parse('2026-11-26T15:00:00Z')

function fixture() {
  let time = start
  let signedIn = true
  const memory = new Map<string, string>()
  const storage = {
    getItem: (key: string) => memory.get(key) ?? null,
    setItem: (key: string, value: string) => { memory.set(key, value) },
    removeItem: (key: string) => { memory.delete(key) },
  }
  const session = {
    getSession: async () => signedIn
      ? { operator: { id: 'operator-demo', name: 'Test', email: 'demo@taraz.test' }, expiresAt: '2027-11-26T15:00:00Z' }
      : null,
  }
  const open = () => createBillingPreview(session, storage, () => new Date(time))
  return {
    api: open(), open, memory,
    advance: (milliseconds: number) => { time += milliseconds },
    signOut: () => { signedIn = false },
  }
}

function request(overrides: Partial<SimulationInput> = {}): SimulationInput {
  return {
    requestId: crypto.randomUUID(), key: { kind: 'sample', value: MAIN_KEY }, modelId: MAIN_MODEL,
    input: 1_000, output: 250, latency: 220, providerStatus: 200, ...overrides,
  }
}

describe('billing preview', () => {
  it('rounds calculated and charged amounts independently and preserves historical rates', async () => {
    const { api } = fixture()
    const original = await api.getSnapshot()
    await api.updateModel(MAIN_MODEL, { inputRate: 49_999, outputRate: 0, deprecated: false })
    const first = await api.simulate(request({ input: 1, output: 0 }))
    expect(first).toMatchObject({ kind: 'charged', log: { calculated: 50, charged: 0, inputRate: 49_999 } })

    await api.updateModel(MAIN_MODEL, { inputRate: 50_000, outputRate: 0, deprecated: false })
    const second = await api.simulate(request({ input: 1, output: 0 }))
    expect(second).toMatchObject({ kind: 'charged', log: { calculated: 50, charged: 1, inputRate: 50_000 } })
    await api.updateModel(MAIN_MODEL, { inputRate: 50_000, outputRate: 0, deprecated: true })
    expect(await api.simulate(request())).toMatchObject({ kind: 'rejected', code: 'MODEL_INACTIVE' })

    const current = await api.getSnapshot()
    expect(current.logs.slice(-2).map(log => [log.inputRate, log.charged])).toEqual([[49_999, 0], [50_000, 1]])
    expect(current.pricing.slice(original.pricing.length)).toMatchObject([
      { modelId: MAIN_MODEL, beforeInput: 880_000, afterInput: 49_999 },
      { modelId: MAIN_MODEL, beforeInput: 49_999, afterInput: 50_000 },
    ])
  })

  it('persists hashes only, revokes the old key on rotation, and preserves its usage record', async () => {
    const { api, open, memory } = fixture()
    const draft = { projectId: 'pr-support', name: 'Test', rpm: 60, expiresAt: null }
    await expect(api.issueKey({ ...draft, expiresAt: new Date(start).toISOString() })).rejects.toMatchObject({ code: 'INVALID_INPUT' })
    await expect(api.rotateKey('key-expired')).rejects.toMatchObject({ code: 'KEY_EXPIRED' })
    const issued = await api.issueKey(draft)
    const beforeRotation = request({ key: { kind: 'raw', value: issued.raw } })
    expect(await api.simulate(beforeRotation)).toMatchObject({ kind: 'charged', log: { keyId: issued.id } })
    expect(await api.simulate(request({ key: { kind: 'sample', value: issued.id } }))).toMatchObject({ code: 'KEY_NOT_FOUND' })

    const otherTab = open()
    const rotated = await otherTab.rotateKey(issued.id)
    expect(rotated.raw).not.toBe(issued.raw)
    expect(await api.simulate(beforeRotation)).toMatchObject({ code: 'KEY_REVOKED' })
    await expect(api.rotateKey(issued.id)).rejects.toMatchObject({ code: 'KEY_REVOKED' })
    const rotatedRequest = request({ key: { kind: 'raw', value: rotated.raw } })
    expect(await api.simulate(rotatedRequest)).toMatchObject({ kind: 'charged', log: { keyId: rotated.id } })
    await api.revokeKey(rotated.id)
    await api.revokeKey(rotated.id)
    expect(await otherTab.simulate(rotatedRequest)).toMatchObject({ code: 'KEY_REVOKED' })

    const stored = [...memory.values()].join()
    expect(stored).not.toContain(issued.raw)
    expect(stored).not.toContain(rotated.raw)
    const rawHash = Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(issued.raw))))
      .map(byte => byte.toString(16).padStart(2, '0')).join('')
    expect(stored).toContain(rawHash)
    const snapshot = await otherTab.getSnapshot()
    expect(JSON.stringify(snapshot)).not.toContain('"hash"')
    expect(snapshot.logs.some(log => log.keyId === issued.id)).toBe(true)
    expect(snapshot.keys.find(key => key.id === issued.id)).toMatchObject({ revoked: true, projectId: draft.projectId })
  })

  it('commits one log and deduction if a reply is lost or the same request runs concurrently', async () => {
    const { api, open } = fixture()
    const input = request()
    const initial = await api.getSnapshot()
    await expect(api.simulate(input, true)).rejects.toMatchObject({ code: 'RESPONSE_LOST' })
    const replay = await open().simulate(input)
    expect(replay).toMatchObject({ kind: 'charged', replayed: true, log: { requestId: input.requestId, charged: 16_800 } })
    expect(await api.simulate({ ...input, latency: input.latency + 1 })).toMatchObject({ code: 'IDEMPOTENCY_CONFLICT' })
    const simultaneous = request()
    const results = await Promise.all([api.simulate(simultaneous), open().simulate(simultaneous)])
    expect(results.map(result => result.replayed)).toEqual([false, true])

    const current = await api.getSnapshot()
    expect(current.logs).toHaveLength(initial.logs.length + 2)
    expect(current.ledger).toHaveLength(initial.ledger.length + 2)
    expect(current.organizations.find(org => org.id === MAIN_ORG)?.wallet).toBe(12_845_000 - 2 * 16_800)
  })

  it('counts logged provider errors toward RPM and reopens capacity at the fixed minute boundary', async () => {
    const { api, advance } = fixture()
    const initial = await api.getSnapshot()
    const input = request({ key: { kind: 'sample', value: 'key-rate' }, providerStatus: 429 })
    expect(await api.simulate(input)).toMatchObject({ kind: 'provider_error', log: { status: 429, calculated: 0, charged: 0 } })
    expect((await api.getSnapshot()).ledger).toHaveLength(initial.ledger.length)
    advance(59_999)
    const next = { ...input, requestId: crypto.randomUUID(), providerStatus: 200 as const }
    expect(await api.simulate(input)).toMatchObject({ kind: 'provider_error', replayed: true })
    expect(await api.simulate(next)).toMatchObject({ code: 'RATE_LIMITED' })
    advance(1)
    expect(await api.simulate(next)).toMatchObject({ kind: 'charged', replayed: false })
  })

  it('enforces independent budgets and records each project threshold and quota rejection once per month', async () => {
    const { api } = fixture()
    const initial = await api.getSnapshot()
    const org = initial.organizations.find(item => item.id === 'org-quota')!
    const project = initial.projects.find(item => item.id === 'pr-quota')!
    await api.updateModel(MAIN_MODEL, { inputRate: 100_000, outputRate: 0, deprecated: false })
    const key = { kind: 'sample', value: 'key-quota' } as const
    expect(await api.simulate(request({ key, input: 4_000 }))).toMatchObject({ kind: 'charged', alertKinds: ['threshold_80'] })
    expect(await api.simulate(request({ key, input: 1_000 }))).toMatchObject({ kind: 'charged', alertKinds: ['threshold_100'] })
    expect(await api.simulate(request({ key, input: 0 }))).toMatchObject({ kind: 'charged', alertKinds: [] })
    for (const input of [1, 2]) {
      expect(await api.simulate(request({ key, input }))).toMatchObject({ code: 'PROJECT_BUDGET_EXCEEDED' })
    }
    await api.saveProject({ ...project, budget: 10_000 }, project.id)
    await api.saveOrganization({ ...org, budget: 5_000 }, org.id)
    for (const input of [1, 2]) {
      expect(await api.simulate(request({ key, input }))).toMatchObject({ code: 'ORG_BUDGET_EXCEEDED' })
    }
    const snapshot = await api.getSnapshot()
    const alerts = snapshot.alerts.filter(alert => alert.orgId === org.id)
    expect(alerts.map(alert => alert.kind)).toEqual(['threshold_80', 'threshold_100', 'project_budget', 'org_budget'])
    expect(snapshot.logs).toHaveLength(initial.logs.length + 3)
    expect(snapshot.ledger).toHaveLength(initial.ledger.length + 3)
    await api.markAlertRead(alerts[0].id)
    expect((await api.getSnapshot()).alerts.find(alert => alert.id === alerts[0].id)?.read).toBe(true)
  })

  it('starts a new quota period at midnight in Tehran', async () => {
    const { api, advance } = fixture()
    advance(Date.parse('2026-11-30T20:29:59.999Z') - start)
    await api.updateModel(MAIN_MODEL, { inputRate: 100_000, outputRate: 0, deprecated: false })
    const key = { kind: 'sample', value: 'key-quota' } as const
    const fullCap = request({ key, input: 5_000 })
    expect(await api.simulate(fullCap)).toMatchObject({ kind: 'charged', projectRemaining: 0 })
    expect(await api.simulate(request({ key, input: 1 }))).toMatchObject({ code: 'PROJECT_BUDGET_EXCEEDED' })

    advance(1)
    expect(await api.simulate(request({ ...fullCap, requestId: crypto.randomUUID() })))
      .toMatchObject({ kind: 'charged', projectRemaining: 0 })
    const alerts = (await api.getSnapshot()).alerts.filter(alert => alert.projectId === 'pr-quota' && alert.kind === 'threshold_100')
    expect(alerts.map(alert => alert.month)).toEqual(['2026-11', '2026-12'])
  })

  it('suspends only a zero balance and resumes only credit suspension after one idempotent top-up', async () => {
    const { api } = fixture()
    const key = { kind: 'sample', value: 'key-credit' } as const
    await api.updateModel(MAIN_MODEL, { inputRate: 100_000, outputRate: 0, deprecated: false })
    expect(await api.simulate(request({ key, input: 1_201 }))).toMatchObject({ code: 'INSUFFICIENT_CREDIT' })
    const lastRequest = request({ key, input: 1_200 })
    expect(await api.simulate(lastRequest)).toMatchObject({ kind: 'charged', walletAfter: 0, alertKinds: ['suspension'] })
    expect(await api.simulate(request({ key }))).toMatchObject({ code: 'ORG_INACTIVE' })
    const topUpId = crypto.randomUUID()
    await api.topUp('org-credit', 2_500, 'resume', topUpId)
    await api.topUp('org-credit', 2_500, 'resume', topUpId.toUpperCase())
    await expect(api.topUp('org-credit', 2_501, 'resume', topUpId)).rejects.toMatchObject({ code: 'IDEMPOTENCY_CONFLICT' })
    const snapshot = await api.getSnapshot()
    const org = snapshot.organizations.find(item => item.id === 'org-credit')!
    expect(org).toMatchObject({ status: 'active', wallet: 2_500, suspensionReason: null })
    expect(snapshot.ledger.filter(item => item.orgId === org.id && item.note === 'resume')).toHaveLength(1)
    expect(await api.simulate(lastRequest)).toMatchObject({ kind: 'charged', replayed: true, walletAfter: 0 })

    await api.saveOrganization({ ...org, status: 'suspended' }, org.id)
    await api.topUp(org.id, 1, 'manual suspension')
    expect((await api.getSnapshot()).organizations.find(item => item.id === org.id))
      .toMatchObject({ status: 'suspended', wallet: 2_501, suspensionReason: 'manual' })
  })

  it('keeps parent and team wallets separate and rejects organization cycles and project moves', async () => {
    const { api } = fixture()
    const initial = await api.getSnapshot()
    const parent = initial.organizations.find(org => org.id === MAIN_ORG)!
    const childId = await api.saveOrganization({
      name: 'Test team', email: 'team-x@taraz.test', phone: '', budget: 2_000, parentId: MAIN_ORG, status: 'active',
    })
    await expect(api.saveOrganization({ ...parent, parentId: childId }, parent.id)).rejects.toMatchObject({ code: 'INVALID_INPUT' })
    await expect(api.saveOrganization({ ...parent, email: parent.email.toUpperCase() })).rejects.toMatchObject({ code: 'DUPLICATE_EMAIL' })
    const projectId = await api.saveProject({ orgId: childId, name: 'New project', budget: 1_000, active: true })
    await expect(api.saveProject({ orgId: MAIN_ORG, name: 'New project', budget: 1_000, active: true }, projectId))
      .rejects.toMatchObject({ code: 'INVALID_INPUT' })
    await api.topUp(childId, 1_000, '')
    const snapshot = await api.getSnapshot()
    expect(snapshot.organizations.find(org => org.id === childId)?.wallet).toBe(1_000)
    expect(snapshot.organizations.find(org => org.id === parent.id)?.wallet).toBe(parent.wallet)
  })

  it('archives only records older than 90 days, preserves receipt replay, and resets local edits', async () => {
    const { api, advance, open, signOut, memory } = fixture()
    const input = request({ key: { kind: 'sample', value: 'key-idle' } })
    const result = await api.simulate(input)
    expect(result.kind).toBe('charged')
    advance(90 * DAY_MS)
    expect(await api.archiveOldLogs()).toBeGreaterThan(0)
    let snapshot = await open().getSnapshot()
    expect(snapshot.logs.some(log => log.requestId === input.requestId)).toBe(true)
    expect(snapshot.archive.some(log => log.requestId === input.requestId)).toBe(false)
    const logsAtCutoff = snapshot.logs.filter(log => Date.parse(log.requestedAt) === start)
    advance(1)
    expect(await api.archiveOldLogs()).toBe(logsAtCutoff.length)
    expect(await api.archiveOldLogs()).toBe(0)
    snapshot = await open().getSnapshot()
    expect(snapshot.logs.some(log => log.requestId === input.requestId)).toBe(false)
    expect(snapshot.archive.some(log => log.requestId === input.requestId)).toBe(true)
    expect(await api.simulate(input)).toMatchObject({ kind: 'charged', replayed: true })

    memory.set(billingStorageKey, '{"version":1}')
    await expect(api.getSnapshot()).rejects.toMatchObject({ code: 'STORAGE_UNAVAILABLE' })
    await api.reset()
    expect((await open().getSnapshot()).archive).toEqual([])
    expect((await open().getSnapshot()).organizations.find(org => org.id === MAIN_ORG)?.wallet).toBe(12_845_000)
    signOut()
    await expect(api.getSnapshot()).rejects.toMatchObject({ code: 'AUTH_REQUIRED' })
    await expect(api.reset()).rejects.toMatchObject({ code: 'AUTH_REQUIRED' })
  })

  it('matches the Avand blueprint example to the toman and rejects a fresh request that would exceed the budget', async () => {
    const { api } = fixture()
    const first = request({
      key: { kind: 'sample', value: 'key-reference' }, modelId: 'model-reference',
      input: 1500, output: 250, latency: 240,
    })
    expect(await api.simulate(first)).toMatchObject({
      kind: 'charged', walletBefore: 500000, walletAfter: 475000, projectRemaining: 15000,
      log: { calculated: 2500000, charged: 25000 }, alertKinds: ['threshold_80'],
    })
    expect(await api.simulate(first)).toMatchObject({ kind: 'charged', replayed: true })
    expect(await api.simulate({ ...first, requestId: crypto.randomUUID() })).toMatchObject({
      kind: 'rejected', code: 'PROJECT_BUDGET_EXCEEDED',
    })
    const snapshot = await api.getSnapshot()
    expect(snapshot.organizations.find(org => org.id === 'org-reference')?.wallet).toBe(475000)
    expect(snapshot.logs.filter(log => log.requestId === first.requestId)).toHaveLength(1)
    expect(snapshot.alerts.filter(alert => alert.orgId === 'org-reference').map(alert => alert.kind))
      .toEqual(['threshold_80', 'project_budget'])
  })

  it('distinguishes an optional organization cap from a zero cap', async () => {
    const { api } = fixture()
    const org = (await api.getSnapshot()).organizations.find(item => item.id === MAIN_ORG)!
    const input = request()
    await api.saveOrganization({ ...org, budget: 0 }, org.id)
    expect(await api.simulate(input)).toMatchObject({ kind: 'rejected', code: 'ORG_BUDGET_EXCEEDED' })
    await api.saveOrganization({ ...org, budget: null }, org.id)
    expect(await api.simulate(input)).toMatchObject({ kind: 'charged' })
  })
})
