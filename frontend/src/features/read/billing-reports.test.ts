import { describe, expect, it } from 'vitest'
import { MAIN_KEY, MAIN_MODEL, MAIN_ORG, seedDemo } from '@/api/seed'
import type { UsageLog } from '@/api/types'
import { hierarchySpend, idleKeys, modelReports, projectRanks, scopedHistory, spendSpikes, usageHistory } from './billing-reports'
import { DAY_MS } from '@/lib/format'

const now = new Date('2026-01-01T12:00:00Z')

function log(id: string, requestedAt: string, charged: number, fields: Partial<UsageLog> = {}): UsageLog {
  return {
    id, requestId: id, keyId: MAIN_KEY, projectId: 'pr-support', orgId: MAIN_ORG, modelId: MAIN_MODEL,
    input: 100, output: 100, inputRate: 880000, outputRate: 3200000, calculated: charged * 100,
    charged, latency: 300, status: 200, requestedAt, ...fields,
  }
}

describe('local billing reports', () => {
  it('uses Tehran month boundaries and preserves active and archived costs in ranks', () => {
    const state = seedDemo(now)
    state.logs = [
      log('previous-month', '2025-12-31T20:29:59Z', 50),
      log('current-month', '2025-12-31T20:30:00Z', 100),
      log('failure', '2026-01-01T07:00:00Z', 0, { status: 500, latency: 3200 }),
    ]
    state.archive = [log('archive', '2026-01-01T01:00:00Z', 100, { projectId: 'pr-content', modelId: 'model-claude', latency: 1500 })]

    const history = usageHistory(state)
    const current = scopedHistory(history, MAIN_ORG, 'month', now)
    expect(current.map(row => [row.id, row.archived])).toEqual([['failure', false], ['archive', true], ['current-month', false]])
    expect(projectRanks(state, current, MAIN_ORG).map(row => row.rank)).toEqual([1, 1, 2, 2])
    const models = modelReports(state, current)
    expect(models[0]).toMatchObject({ share: 0.5, rank: 1, health: 'degraded', smallSample: true })
    expect(models[1]).toMatchObject({ share: 0.5, rank: 1, health: 'slow', smallSample: true })
    expect(models[2]).toMatchObject({ share: 0, rank: 2, health: 'empty', smallSample: false })
    expect(modelReports(state, [current[0]])[0].share).toBeNull()
  })

  it('counts deeper descendants once, including when an accidental cycle exists', () => {
    const state = seedDemo(now)
    state.organizations.find(org => org.id === 'org-lab')!.parentId = 'org-platform'
    state.organizations.find(org => org.id === MAIN_ORG)!.parentId = 'org-lab'
    state.logs = [log('direct', '2026-01-01T06:00:00Z', 100)]
    state.archive = [log('grandchild', '2026-01-01T06:00:00Z', 200, { orgId: 'org-lab' })]

    expect(hierarchySpend(state, usageHistory(state), MAIN_ORG, now)[0]).toMatchObject({ direct: 100, subtotal: 300 })
  })

  it('requires a strict spike with an observed baseline and counts usage at the idle cutoff', () => {
    const state = seedDemo(now)
    const cutoff = new Date(now.getTime() - 30 * DAY_MS).toISOString()
    state.logs = [log('today', '2026-01-01T07:00:00Z', 100, { keyId: 'key-rate' })]
    state.archive = [log('previous', cutoff, 100)]
    const history = usageHistory(state)

    expect(spendSpikes(state, history, MAIN_ORG, now)).toEqual([])
    expect(spendSpikes(state, history.filter(row => !row.archived), MAIN_ORG, now)).toEqual([])
    state.logs[0].charged = 101
    expect(spendSpikes(state, usageHistory(state), MAIN_ORG, now)[0]).toMatchObject({ current: 101, peak: 100, observedDays: 1 })
    const idle = idleKeys(state, history, MAIN_ORG, now)
    expect(idle.map(row => row.key.id)).not.toContain(MAIN_KEY)
    expect(idle.find(row => row.key.id === 'key-idle')).toMatchObject({ review: true })
  })
})
