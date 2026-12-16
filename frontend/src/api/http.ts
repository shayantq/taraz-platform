import type { OperatorSession, SignInInput } from './contract'
import { sampleSecret } from './demo-fixtures'
import type {
  AlertKind, BillingApi, CreditEntry, DemoSnapshot, Model, Organization, PriceChange,
  Project, QuotaAlert, RequestErrorCode, SimulationResult, UsageLog,
} from './types'
import { fixedUnits } from '@/lib/format'

type WireMoney<T, Fields extends keyof T> = Omit<T, Fields> & Record<Fields, string>
type WireOrg = Omit<Organization, 'wallet' | 'budget'> & { wallet: string; budget: string | null }
type WireLog = WireMoney<UsageLog, 'inputRate' | 'outputRate' | 'calculated' | 'charged'> & { archived: boolean }
type WireSnapshot = Omit<DemoSnapshot, 'organizations' | 'projects' | 'models' | 'ledger' | 'alerts' | 'pricing' | 'logs' | 'archive'> & {
  organizations: WireOrg[]
  projects: WireMoney<Project, 'budget'>[]
  models: WireMoney<Model, 'inputRate' | 'outputRate'>[]
  ledger: WireMoney<CreditEntry, 'amount' | 'balance'>[]
  alerts: (Omit<QuotaAlert, 'spend' | 'budget'> & { spend: string; budget: string | null })[]
  pricing: WireMoney<PriceChange, 'beforeInput' | 'beforeOutput' | 'afterInput' | 'afterOutput'>[]
}

type APIProblem = { code: string; message: string; retryable: boolean; requestId?: string }

export class ApiRequestError extends Error {
  constructor(readonly status: number, readonly code: string, message: string, readonly retryable = false) {
    super(message)
    this.name = 'ApiRequestError'
    this.response = { error: { code, message, retryable } }
  }

  readonly response: { error: APIProblem }
}

async function fetchAPI(path: string, options: RequestInit = {}) {
  let response: Response
  try {
    response = await fetch('/api/v1' + path, { ...options, credentials: 'same-origin', cache: 'no-store' })
  } catch (error) {
    if (options.signal?.aborted) throw error
    throw new ApiRequestError(503, 'SERVICE_UNAVAILABLE', 'ارتباط با سرویس برقرار نشد.', true)
  }
  if (!response.ok) {
    const body: { error?: APIProblem } | null = await response.json().catch(() => null)
    const error = body?.error
    throw new ApiRequestError(response.status, error?.code ?? 'SERVICE_UNAVAILABLE',
      error?.message ?? 'سرویس موقتاً در دسترس نیست.', error?.retryable ?? response.status >= 500)
  }
  return response
}

async function read<T>(path: string, signal?: AbortSignal): Promise<T> {
  return (await fetchAPI(path, { signal })).json()
}

function send(path: string, method: 'POST' | 'PATCH', body?: object, headers?: Record<string, string>) {
  return fetchAPI(path, {
    method, headers: { ...headers, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  })
}

function units(value: string, scale = 2) {
  const [whole, fraction = ''] = value.split('.')
  if (!/^\d+$/.test(whole) || !/^\d*$/.test(fraction) || fraction.length > scale) {
    throw new Error('Invalid financial amount in the API response')
  }
  const number = Number(whole + fraction.padEnd(scale, '0'))
  if (!Number.isSafeInteger(number)) throw new Error('Financial amount exceeds the demo presentation range')
  return number
}

function usage(row: WireLog): UsageLog {
  return {
    ...row, inputRate: units(row.inputRate, 4), outputRate: units(row.outputRate, 4),
    calculated: units(row.calculated, 4), charged: units(row.charged),
  }
}

export async function getDemoUsageHistory(signal?: AbortSignal): Promise<Pick<DemoSnapshot, 'logs' | 'archive'>> {
  const logs: UsageLog[] = []
  const archive: UsageLog[] = []
  const to = new Date().toISOString()
  let cursor: string | null = null
  do {
    const params = new URLSearchParams({ limit: '500', to })
    if (cursor) params.set('cursor', cursor)
    const page: { items: WireLog[]; nextCursor: string | null } = await read('/reports/usage-logs?' + params, signal)
    for (const row of page.items) (row.archived ? archive : logs).push(usage(row))
    cursor = page.nextCursor
  } while (cursor)
  return { logs, archive }
}

export const operatorApi = {
  async getSession(): Promise<OperatorSession | null> {
    try {
      return await read<OperatorSession>('/sessions/current')
    } catch (error) {
      if (error instanceof ApiRequestError && error.code === 'AUTH_REQUIRED') return null
      throw error
    }
  },
  async signIn(input: SignInInput): Promise<OperatorSession> {
    return (await send('/sessions', 'POST', input)).json()
  },
  async signOut() {
    await fetchAPI('/sessions/current', { method: 'DELETE' })
  },
}

const requestErrors: Record<string, RequestErrorCode> = {
  INVALID_INPUT: 'INVALID_INPUT', KEY_INVALID: 'KEY_NOT_FOUND', KEY_REVOKED: 'KEY_REVOKED', KEY_EXPIRED: 'KEY_EXPIRED',
  SCOPE_INACTIVE: 'PROJECT_INACTIVE', MODEL_UNAVAILABLE: 'MODEL_INACTIVE', RATE_LIMITED: 'RATE_LIMITED',
  CREDIT_INSUFFICIENT: 'INSUFFICIENT_CREDIT', PROJECT_BUDGET_EXCEEDED: 'PROJECT_BUDGET_EXCEEDED',
  ORG_BUDGET_EXCEEDED: 'ORG_BUDGET_EXCEEDED', IDEMPOTENCY_CONFLICT: 'IDEMPOTENCY_CONFLICT',
}

type WireReceipt = {
  outcome: 'processed' | 'upstream_failed'
  requestId: string
  log: WireLog
  walletBalance: string
  periodSpend: string
  budgetCap: string
  replayed: boolean
}

function nextReceipt(receipt: WireReceipt): SimulationResult {
  const log = usage(receipt.log)
  const walletAfter = units(receipt.walletBalance)
  const spend = units(receipt.periodSpend)
  const cap = units(receipt.budgetCap)
  const alerts: AlertKind[] = []
  if (receipt.outcome === 'processed' && !receipt.replayed) {
    const before = BigInt(spend - log.charged)
    if (before * 5n < BigInt(cap) * 4n && BigInt(spend) * 5n >= BigInt(cap) * 4n) alerts.push('threshold_80')
    if (spend - log.charged < cap && spend >= cap) alerts.push('threshold_100')
    if (log.charged > 0 && walletAfter === 0) alerts.push('suspension')
  }
  return {
    kind: receipt.outcome === 'processed' ? 'charged' : 'provider_error', requestId: receipt.requestId,
    log, walletBefore: walletAfter + log.charged, walletAfter, projectRemaining: spend < cap ? cap - spend : 0,
    alertKinds: alerts, replayed: receipt.replayed,
  }
}

export async function getDemoMetadata(signal?: AbortSignal): Promise<Omit<DemoSnapshot, 'logs' | 'archive'>> {
  const snapshot = await read<WireSnapshot>('/dashboard/snapshot', signal)
  return {
    ...snapshot,
    organizations: snapshot.organizations.map(org => ({ ...org, wallet: units(org.wallet), budget: org.budget === null ? null : units(org.budget) })),
    projects: snapshot.projects.map(project => ({ ...project, budget: units(project.budget) })),
    models: snapshot.models.map(model => ({ ...model, inputRate: units(model.inputRate, 4), outputRate: units(model.outputRate, 4) })),
    ledger: snapshot.ledger.map(entry => ({ ...entry, amount: units(entry.amount), balance: units(entry.balance) })),
    alerts: snapshot.alerts.map(alert => ({ ...alert, spend: units(alert.spend), budget: alert.budget === null ? null : units(alert.budget) })),
    pricing: snapshot.pricing.map(entry => ({
      ...entry, beforeInput: units(entry.beforeInput, 4), beforeOutput: units(entry.beforeOutput, 4),
      afterInput: units(entry.afterInput, 4), afterOutput: units(entry.afterOutput, 4),
    })),
  }
}

export const billingApi: BillingApi = {
  async getSnapshot(signal) {
    const [metadata, history] = await Promise.all([getDemoMetadata(signal), getDemoUsageHistory(signal)])
    return { ...metadata, ...history }
  },
  async saveOrganization(draft, id) {
    const body = { ...draft, budget: draft.budget === null ? null : fixedUnits(draft.budget) }
    const response = await send(id ? '/organizations/' + id : '/organizations', id ? 'PATCH' : 'POST', body)
    return (await response.json()).id
  },
  async saveProject(draft, id) {
    const path = id ? '/projects/' + id : '/organizations/' + draft.orgId + '/projects'
    const response = await send(path, id ? 'PATCH' : 'POST', { name: draft.name, budget: fixedUnits(draft.budget), active: draft.active })
    return (await response.json()).id
  },
  async topUp(orgId, amount, note, operationId = crypto.randomUUID()) {
    try {
      await send('/organizations/' + orgId + '/top-ups', 'POST', { amount: fixedUnits(amount), description: note },
        { 'Idempotency-Key': operationId })
    } catch (error) {
      if (error instanceof ApiRequestError && error.status >= 500) throw new ApiRequestError(error.status, 'RESPONSE_LOST', error.message, true)
      throw error
    }
  },
  async issueKey({ projectId, ...body }) {
    const response = await send('/projects/' + projectId + '/keys', 'POST', body)
    const { id, secret } = await response.json()
    return { id, raw: secret }
  },
  async rotateKey(id) {
    const response = await send('/keys/' + id + '/rotate', 'POST')
    const data = await response.json()
    return { id: data.id, raw: data.secret }
  },
  async revokeKey(id) {
    await send('/keys/' + id + '/revoke', 'POST')
  },
  async updateModel(id, pricing) {
    await send('/models/' + id + '/pricing', 'PATCH', {
      inputCostPer1K: fixedUnits(pricing.inputRate, 4), outputCostPer1K: fixedUnits(pricing.outputRate, 4), deprecated: pricing.deprecated,
    })
  },
  async simulate(input, loseResponse) {
    const secret = input.key.kind === 'sample' ? sampleSecret(input.key.prefix ?? '') : input.key.value
    if (!secret) return { kind: 'rejected', requestId: input.requestId, code: 'KEY_NOT_FOUND', replayed: false }
    const headers: Record<string, string> = { Authorization: 'Bearer ' + secret, 'Idempotency-Key': input.requestId }
    if (loseResponse) headers['X-Taraz-Simulate-Response-Loss'] = '1'
    try {
      const response = await send('/simulator/requests', 'POST', {
        modelCode: input.modelCode ?? input.modelId, promptTokens: input.input, completionTokens: input.output,
        latencyMs: input.latency, simulatedStatus: input.providerStatus,
      }, headers)
      return nextReceipt(await response.json())
    } catch (error) {
      if (error instanceof ApiRequestError) {
        const code = requestErrors[error.code]
        if (code) return { kind: 'rejected', requestId: input.requestId, code, replayed: false }
        if (error.status >= 500) throw new ApiRequestError(error.status, 'RESPONSE_LOST', error.message, true)
      }
      throw error
    }
  },
  async markAlertRead(id) {
    await send('/alerts/' + id + '/read', 'POST')
  },
  async archiveOldLogs() {
    return (await (await send('/maintenance/archive', 'POST')).json()).moved
  },
}

export async function downloadUsageReport(format: 'xlsx' | 'pdf', filters: Record<string, string>) {
  const params = new URLSearchParams(Object.entries(filters).filter(([, value]) => value !== ''))
  const response = await fetchAPI('/reports/usage-logs/export/' + format + '?' + params)
  const suggestedName = response.headers.get('Content-Disposition')?.match(/filename="(taraz-usage-[0-9.-]+\.(?:pdf|xlsx))"/)?.[1]
  const url = URL.createObjectURL(await response.blob())
  const link = document.createElement('a')
  link.href = url
  link.download = suggestedName ?? 'taraz-usage.' + format
  document.body.append(link)
  link.click()
  link.remove()
  window.setTimeout(() => URL.revokeObjectURL(url), 2000)
}
