import type { DemoSnapshot, UsageLog } from '@/api/types'
import { DAY_MS, dayKey, monthKey, recentDays } from '@/lib/format'

export type ReportPeriod = 'week' | 'month' | '30-days' | 'all'
export type HistoryRow = UsageLog & { archived: boolean }

export function usageHistory(state: DemoSnapshot): HistoryRow[] {
  return [
    ...state.logs.map(log => ({ ...log, archived: false })),
    ...state.archive.map(log => ({ ...log, archived: true })),
  ].sort((a, b) => b.requestedAt.localeCompare(a.requestedAt) || a.id.localeCompare(b.id))
}

export function scopedHistory(history: HistoryRow[], orgId: string, period: ReportPeriod, now: Date) {
  const cutoff = period === 'week' || period === '30-days' ? recentDays(period === 'week' ? 7 : 30, now)[0] : ''
  const currentMonth = monthKey(now)
  const asOf = now.toISOString()

  return history.filter(log => {
    if ((orgId && log.orgId !== orgId) || log.requestedAt > asOf) return false
    if (period === 'all') return true
    const day = dayKey(log.requestedAt)
    return period === 'month' ? day.startsWith(currentMonth) : day >= cutoff
  })
}

function aggregate(logs: UsageLog[]) {
  const totals = { requests: logs.length, input: 0, output: 0, calculated: 0, charged: 0, failures: 0, latency: 0 }
  for (const log of logs) {
    totals.input += log.input
    totals.output += log.output
    totals.calculated += log.calculated
    totals.charged += log.charged
    totals.failures += Number(log.status !== 200)
    totals.latency += log.latency
  }
  return { ...totals, averageLatency: totals.requests ? totals.latency / totals.requests : null }
}

function denseRank<T extends { charged: number }>(rows: T[]) {
  let rank = 0
  let lastAmount = -1
  return rows.sort((a, b) => b.charged - a.charged).map(row => {
    if (row.charged !== lastAmount) {
      rank += 1
      lastAmount = row.charged
    }
    return { ...row, rank }
  })
}

export function ranksByOrganization(state: DemoSnapshot, logs: UsageLog[]) {
  return denseRank(state.organizations.map(org => ({ org, charged: aggregate(logs.filter(log => log.orgId === org.id)).charged })))
}

export function projectRanks(state: DemoSnapshot, logs: UsageLog[], orgId: string) {
  return state.organizations.filter(org => !orgId || org.id === orgId).flatMap(org => denseRank(
    state.projects.filter(project => project.orgId === org.id)
      .map(project => ({ org, project, ...aggregate(logs.filter(log => log.projectId === project.id)) })),
  ))
}

export function projectDetails(state: DemoSnapshot, logs: UsageLog[], projectId: string) {
  const projectLogs = logs.filter(log => log.projectId === projectId)
  return state.models.map(model => ({ model, ...aggregate(projectLogs.filter(log => log.modelId === model.id)) }))
    .filter(row => row.requests > 0).sort((a, b) => b.charged - a.charged)
}

export function modelReports(state: DemoSnapshot, logs: UsageLog[]) {
  const total = aggregate(logs).charged
  return denseRank(state.models.map(model => ({ model, ...aggregate(logs.filter(log => log.modelId === model.id)) })))
    .map(row => {
      const errorRate = row.requests > 0 ? row.failures / row.requests : null
      let health: 'empty' | 'degraded' | 'slow' | 'healthy' = 'empty'
      if (row.requests > 0) {
        health = 'healthy'
        if (row.failures * 10 >= row.requests) health = 'degraded'
        else if (row.averageLatency !== null && row.averageLatency >= 1500) health = 'slow'
      }
      return { ...row, share: total > 0 ? row.charged / total : null, errorRate, health, smallSample: row.requests > 0 && row.requests < 20 }
    })
}

export function hierarchySpend(state: DemoSnapshot, history: HistoryRow[], orgId: string, now: Date) {
  const monthlyHistory = scopedHistory(history, '', 'month', now)
  const direct = new Map(state.organizations.map(org => [org.id, aggregate(monthlyHistory.filter(log => log.orgId === org.id)).charged]))

  return state.organizations.filter(org => !orgId || org.id === orgId).map(org => {
    const seen = new Set<string>()
    const pending = [org.id]
    while (pending.length) {
      const id = pending.pop()!
      if (seen.has(id)) continue
      seen.add(id)
      pending.push(...state.organizations.filter(child => child.parentId === id).map(child => child.id))
    }
    const subtotal = [...seen].reduce((sum, id) => sum + (direct.get(id) ?? 0), 0)
    return { org, parentName: state.organizations.find(parent => parent.id === org.parentId)?.name ?? 'ریشه', direct: direct.get(org.id) ?? 0, subtotal }
  })
}

export function monthlyCreditFlow(state: DemoSnapshot, orgId: string, now: Date) {
  const groups = new Map<string, { orgName: string; month: string; topUp: number; deductions: number }>()
  const asOf = now.toISOString()
  for (const entry of state.ledger) {
    if ((orgId && entry.orgId !== orgId) || entry.createdAt > asOf) continue
    if (entry.type === 'Refund' || entry.type === 'ManualAdjustment') continue
    const month = monthKey(entry.createdAt)
    const key = `${entry.orgId}/${month}`
    const orgName = state.organizations.find(org => org.id === entry.orgId)?.name ?? entry.orgId
    const group = groups.get(key) ?? { orgName, month, topUp: 0, deductions: 0 }
    if (entry.kind === 'top_up') group.topUp += entry.amount
    else group.deductions += entry.amount
    groups.set(key, group)
  }
  return [...groups.entries()].sort(([, a], [, b]) => b.month.localeCompare(a.month) || a.orgName.localeCompare(b.orgName, 'fa'))
}

export function spendSpikes(state: DemoSnapshot, history: HistoryRow[], orgId: string, now: Date) {
  const [cutoff, ...days] = recentDays(31, now)
  const today = days.at(-1)
  const asOf = now.toISOString()

  return state.organizations.filter(org => !orgId || org.id === orgId).flatMap(org => {
    const daily = new Map<string, number>()
    for (const log of history) {
      if (log.orgId !== org.id || log.requestedAt >= asOf) continue
      const day = dayKey(log.requestedAt)
      if (day >= cutoff) daily.set(day, (daily.get(day) ?? 0) + log.charged)
    }
    const current = today ? daily.get(today) ?? 0 : 0
    const baseline = [...daily.entries()].flatMap(([day, charged]) => day === today ? [] : [charged])
    const peak = Math.max(...baseline)
    return current > 0 && baseline.length > 0 && current > peak ? [{ org, current, peak, observedDays: baseline.length }] : []
  })
}

export function idleKeys(state: DemoSnapshot, history: HistoryRow[], orgId: string, now: Date) {
  const asOf = now.toISOString()
  const cutoff = new Date(now.getTime() - 30 * DAY_MS).toISOString()
  const recent = new Set(history.filter(log => log.requestedAt >= cutoff && log.requestedAt < asOf).map(log => log.keyId))

  return state.keys.flatMap(key => {
    if (key.revoked || key.createdAt > asOf || (key.expiresAt && key.expiresAt <= asOf) || recent.has(key.id)) return []
    const project = state.projects.find(item => item.id === key.projectId)
    if (!project?.active || (orgId && project.orgId !== orgId)) return []
    const org = state.organizations.find(item => item.id === project.orgId)
    return org?.status === 'active' ? [{ key, project, org, review: key.createdAt <= cutoff }] : []
  }).sort((a, b) => Number(b.review) - Number(a.review) || a.key.createdAt.localeCompare(b.key.createdAt))
}
