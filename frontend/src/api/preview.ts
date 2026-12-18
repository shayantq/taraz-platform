import { dayKey, fixedUnits as decimal, monthKey, recentDays } from '@/lib/format'
import { dashboardPeriods } from './contract'
import type { DashboardOverview, DashboardPeriod, ErrorBody, OperatorSession, PreviewApi } from './contract'
import { seedDemo } from './seed'
import type { DemoSnapshot, UsageLog } from './types'

export const demoCredentials = { email: 'demo@taraz.test', password: 'preview-fixture-only' }
const demoOperator = { id: 'operator-demo', name: 'مدیر دمو', email: demoCredentials.email }
const sessionKey = 'taraz.phase1.session-expiry'
const sessionDuration = 4 * 60 * 60 * 1000

class PreviewError extends Error {
  readonly response: ErrorBody

  constructor(code: ErrorBody['error']['code'], message: string) {
    super(message)
    this.name = 'PreviewError'
    this.response = { error: { code, message, retryable: false } }
  }
}

function chargedTotal(logs: UsageLog[]) {
  return logs.reduce((total, log) => total + log.charged, 0)
}

export function getPreviewOverview(state: DemoSnapshot, organizationId: string, days: DashboardPeriod, now: Date, projectId?: string): DashboardOverview {
  const organization = state.organizations.find(org => org.id === organizationId)
  if (!organization) throw new PreviewError('NOT_FOUND', 'این سازمان در محیط دمو پیدا نشد.')
  if (!dashboardPeriods.includes(days)) throw new PreviewError('INVALID_INPUT', 'بازهٔ گزارش باید ۷ یا ۳۰ روز باشد.')

  const month = monthKey(now)
  const orgLogs = [...state.logs, ...state.archive].filter(log => log.orgId === organizationId && Date.parse(log.requestedAt) <= now.getTime())
  const monthlyLogs = orgLogs.filter(log => monthKey(log.requestedAt) === month)
  const monthlySpend = chargedTotal(monthlyLogs)
  const project = state.projects.find(item => item.id === projectId && item.orgId === organizationId)
  const projectSpend = project ? chargedTotal(monthlyLogs.filter(log => log.projectId === project.id)) : 0
  const scopedLogs = project ? orgLogs.filter(log => log.projectId === project.id) : orgLogs
  const dailyLogs = new Map(recentDays(days, now).map(day => [day, [] as UsageLog[]]))

  for (const log of scopedLogs) dailyLogs.get(dayKey(log.requestedAt))?.push(log)

  const periodLogs = Array.from(dailyLogs.values()).flat()
  const recentRequests = periodLogs.sort((a, b) => b.requestedAt.localeCompare(a.requestedAt) || b.id.localeCompare(a.id))
    .slice(0, 6).map(log => {
      const model = state.models.find(item => item.id === log.modelId)
      const project = state.projects.find(item => item.id === log.projectId)
      const key = state.keys.find(item => item.id === log.keyId)
      return {
        id: log.id, requestId: log.requestId,
        modelName: model?.name ?? 'مدل نامشخص', modelCode: model?.code ?? '—',
        projectName: project?.name ?? 'پروژهٔ نامشخص', keyPrefix: log.keyPrefix ?? key?.prefix ?? '—',
        promptTokens: log.input, completionTokens: log.output, latencyMs: log.latency, statusCode: log.status,
        inputRate: decimal(log.inputRate, 4), outputRate: decimal(log.outputRate, 4),
        calculatedCost: decimal(log.calculated, 4), chargedCost: decimal(log.charged), requestedAt: log.requestedAt,
      }
    })

  return {
    organization: { id: organization.id, name: organization.name }, currency: 'TOMAN', asOf: now.toISOString(), month, days,
    walletBalance: decimal(organization.wallet), monthlySpend: decimal(monthlySpend),
    budgetCap: organization.budget === null ? null : decimal(organization.budget),
    remainingBudget: organization.budget === null ? null : decimal(Math.max(0, organization.budget - monthlySpend)),
    requestCount: periodLogs.length,
    project: project && {
      id: project.id, name: project.name, monthlySpend: decimal(projectSpend),
      budgetCap: decimal(project.budget), remainingBudget: decimal(Math.max(0, project.budget - projectSpend)),
    },
    periodChargedCost: decimal(chargedTotal(periodLogs)),
    spendTrend: Array.from(dailyLogs, ([day, logs]) => ({ day, chargedCost: decimal(chargedTotal(logs)), requestCount: logs.length })),
    recentRequests,
  }
}

export function createPreviewApi(storage: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'>, clock = () => new Date()): PreviewApi {
  const state = seedDemo(clock())

  function readSession(): OperatorSession | null {
    const expiry = storage.getItem(sessionKey)
    if (expiry && Date.parse(expiry) > clock().getTime()) return { operator: demoOperator, expiresAt: expiry }
    if (expiry) storage.removeItem(sessionKey)
    return null
  }

  function requireSession() {
    if (!readSession()) throw new PreviewError('AUTH_REQUIRED', 'برای مشاهدهٔ پنل وارد شوید.')
  }

  return {
    async signIn(input) {
      if (input.email.trim().toLowerCase() !== demoCredentials.email || input.password !== demoCredentials.password) {
        throw new PreviewError('AUTH_INVALID', 'ایمیل یا رمز عبور دمو درست نیست.')
      }

      const expiresAt = new Date(clock().getTime() + sessionDuration).toISOString()
      storage.setItem(sessionKey, expiresAt)
      return { operator: demoOperator, expiresAt }
    },
    async getSession() { return readSession() },
    async signOut() { storage.removeItem(sessionKey) },
    async listOrganizations() {
      requireSession()
      return { items: state.organizations.map(({ id, name }) => ({ id, name })), nextCursor: null }
    },
    async getOverview(organizationId, days) {
      requireSession()
      return getPreviewOverview(state, organizationId, days, clock())
    },
  }
}
