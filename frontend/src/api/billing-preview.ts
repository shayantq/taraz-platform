import { DAY_MS, monthKey } from '@/lib/format'
import type { PreviewApi } from './contract'
import { costs, seedDemo } from './seed'
import type {
  AlertKind, ApiKey, BillingApi, DemoState, OrgDraft, Project, RequestErrorCode,
  SimulationInput, SimulationResult, UsageLog,
} from './types'

type StorageAdapter = Pick<Storage, 'getItem' | 'setItem' | 'removeItem'>
type BillingErrorCode = RequestErrorCode | 'AUTH_REQUIRED' | 'NOT_FOUND' | 'RESPONSE_LOST'
  | 'DUPLICATE_EMAIL' | 'DUPLICATE_PROJECT_NAME' | 'STORAGE_UNAVAILABLE' | 'CRYPTO_UNAVAILABLE'

export const billingStorageKey = 'taraz.phase5.billing'
const maxMoney = Number.MAX_SAFE_INTEGER
const maxRate = 999_999_999_999
const maxRpm = 2_147_483_647
const minuteMs = 60_000
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const orgStatuses: OrgDraft['status'][] = ['active', 'suspended', 'closed']

export class BillingPreviewError extends Error {
  readonly code: BillingErrorCode
  readonly response: { error: { code: BillingErrorCode; message: string; retryable: boolean } }

  constructor(code: BillingErrorCode, message: string) {
    super(message)
    this.name = 'BillingPreviewError'
    this.code = code
    this.response = { error: { code, message, retryable: code === 'RESPONSE_LOST' } }
  }
}

function integerIn(value: number, min: number, max: number) {
  return Number.isSafeInteger(value) && value >= min && value <= max
}

function requireItem<T>(item: T | undefined, message: string): T {
  if (item === undefined) throw new BillingPreviewError('NOT_FOUND', message)
  return item
}

function invalid(message: string): never {
  throw new BillingPreviewError('INVALID_INPUT', message)
}

function secureCrypto() {
  if (!globalThis.crypto?.subtle) {
    throw new BillingPreviewError('CRYPTO_UNAVAILABLE', 'برای عملیات کلید، پنل را روی localhost یا HTTPS باز کنید.')
  }
  return globalThis.crypto
}

function hex(bytes: Uint8Array) {
  return Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('')
}

async function digest(value: string) {
  const bytes = new TextEncoder().encode(value)
  return hex(new Uint8Array(await secureCrypto().subtle.digest('SHA-256', bytes)))
}

function newId(kind: string) {
  return kind + '-' + secureCrypto().randomUUID()
}

async function createKeyMaterial() {
  const raw = 'tz_key_' + hex(secureCrypto().getRandomValues(new Uint8Array(32)))
  return { raw, prefix: raw.slice(0, 17), hash: await digest(raw) }
}

function requireAvailableProject(state: DemoState, project: Project) {
  const org = requireItem(state.organizations.find(item => item.id === project.orgId), 'سازمان پروژه پیدا نشد.')
  if (org.status !== 'active') throw new BillingPreviewError('ORG_INACTIVE', 'سازمان این پروژه فعال نیست.')
  if (!project.active) throw new BillingPreviewError('PROJECT_INACTIVE', 'این پروژه فعال نیست.')
}

function keyStatus(key: ApiKey, now: Date) {
  if (key.revoked) return 'KEY_REVOKED'
  if (key.expiresAt && Date.parse(key.expiresAt) <= now.getTime()) return 'KEY_EXPIRED'
  return null
}

function addAlert(state: DemoState, kind: AlertKind, orgId: string, projectId: string | null, month: string, now: Date) {
  if (kind !== 'suspension' && state.alerts.some(alert =>
    alert.kind === kind && alert.orgId === orgId && alert.projectId === projectId && alert.month === month,
  )) return false
  state.alerts.push({ id: newId('alert'), kind, orgId, projectId, month, createdAt: now.toISOString(), read: false })
  return true
}

function requestIsValid(input: SimulationInput) {
  return uuid.test(input.requestId)
    && (input.key.kind === 'sample' || input.key.kind === 'raw')
    && input.key.value.length > 0 && input.key.value.length <= 256
    && input.modelId.length > 0 && input.modelId.length <= 100
    && integerIn(input.input, 0, 1_000_000) && integerIn(input.output, 0, 1_000_000)
    && integerIn(input.latency, 0, 120_000) && [200, 429, 500].includes(input.providerStatus)
}

function evaluateSimulation(
  state: DemoState, now: Date, input: SimulationInput, hash: string | null, commit: () => void,
): SimulationResult {
  const requestId = input.requestId.toLowerCase()
  const reject = (code: RequestErrorCode): SimulationResult => ({ kind: 'rejected', requestId, code, replayed: false })

  const key = state.keys.find(item => hash === null
    ? item.prefix.startsWith('tz_demo_') && item.id === input.key.value
    : item.hash === hash)
  if (!key) return reject('KEY_NOT_FOUND')
  const unavailable = keyStatus(key, now)
  if (unavailable) return reject(unavailable)
  const project = state.projects.find(item => item.id === key.projectId)
  const org = state.organizations.find(item => item.id === project?.orgId)
  if (!org || org.status !== 'active') return reject('ORG_INACTIVE')
  if (!project?.active) return reject('PROJECT_INACTIVE')

  const receiptId = key.id + ':' + requestId
  const signature = JSON.stringify([input.modelId, input.input, input.output, input.latency, input.providerStatus])
  const receipt = state.receipts[receiptId]
  if (receipt) {
    return receipt.signature === signature ? { ...receipt.result, replayed: true } : reject('IDEMPOTENCY_CONFLICT')
  }

  const model = state.models.find(item => item.id === input.modelId)
  if (!model || model.deprecated) return reject('MODEL_INACTIVE')
  const nowMs = now.getTime()
  const minuteStart = Math.floor(nowMs / minuteMs) * minuteMs
  const minuteCount = state.logs.filter(log => {
    if (log.keyId !== key.id) return false
    const time = Date.parse(log.requestedAt)
    return time >= minuteStart && time < minuteStart + minuteMs
  }).length
  if (minuteCount >= key.rpm) return reject('RATE_LIMITED')

  const month = monthKey(now)
  let orgSpent = 0
  let projectSpent = 0
  for (const log of [...state.logs, ...state.archive]) {
    if (log.orgId !== org.id || log.charged === 0
      || Date.parse(log.requestedAt) > nowMs || monthKey(log.requestedAt) !== month) continue
    orgSpent += log.charged
    if (log.projectId === project.id) projectSpent += log.charged
  }

  const succeeded = input.providerStatus === 200
  const { calculated, charged } = succeeded
    ? costs(input.input, input.output, model.inputRate, model.outputRate)
    : { calculated: 0, charged: 0 }
  const walletBefore = org.wallet

  if (succeeded && walletBefore < charged) return reject('INSUFFICIENT_CREDIT')
  if (succeeded && projectSpent > project.budget - charged) {
    if (addAlert(state, 'project_budget', org.id, project.id, month, now)) commit()
    return reject('PROJECT_BUDGET_EXCEEDED')
  }
  if (succeeded && org.budget !== null && orgSpent > org.budget - charged) {
    if (addAlert(state, 'org_budget', org.id, null, month, now)) commit()
    return reject('ORG_BUDGET_EXCEEDED')
  }

  const log: UsageLog = {
    id: newId('log'), requestId, keyId: key.id, projectId: project.id, orgId: org.id, modelId: model.id,
    input: input.input, output: input.output, inputRate: model.inputRate, outputRate: model.outputRate,
    calculated, charged, latency: input.latency, status: input.providerStatus, requestedAt: now.toISOString(),
  }
  const alertKinds: AlertKind[] = []
  const updatedSpend = projectSpent + charged
  state.logs.push(log)
  if (succeeded) {
    org.wallet -= charged
    state.ledger.push({
      id: newId('credit'), orgId: org.id, logId: log.id, kind: 'deduction', amount: charged,
      balance: org.wallet, note: 'هزینهٔ مصرف API', createdAt: log.requestedAt,
    })
    if (BigInt(updatedSpend) * 5n >= BigInt(project.budget) * 4n
      && addAlert(state, 'threshold_80', org.id, project.id, month, now)) alertKinds.push('threshold_80')
    if (updatedSpend >= project.budget
      && addAlert(state, 'threshold_100', org.id, project.id, month, now)) alertKinds.push('threshold_100')
    if (charged > 0 && org.wallet === 0) {
      org.status = 'suspended'
      org.suspensionReason = 'credit'
      addAlert(state, 'suspension', org.id, null, month, now)
      alertKinds.push('suspension')
    }
  }

  const result: SimulationResult = {
    kind: succeeded ? 'charged' : 'provider_error', requestId, log, walletBefore, walletAfter: org.wallet,
    projectRemaining: project.budget - updatedSpend, alertKinds, replayed: false,
  }
  state.receipts[receiptId] = { signature, result }
  commit()
  return result
}

export function createBillingPreview(
  sessionApi: Pick<PreviewApi, 'getSession'>, storage: StorageAdapter, clock = () => new Date(),
): BillingApi & { reset(): Promise<void> } {
  const seed = JSON.stringify(seedDemo(clock()))

  async function requireSession() {
    if (!(await sessionApi.getSession())) throw new BillingPreviewError('AUTH_REQUIRED', 'برای مشاهدهٔ پنل وارد شوید.')
  }

  function readState(): DemoState {
    try {
      const state: DemoState = JSON.parse(storage.getItem(billingStorageKey) ?? seed)
      const collections = [
        state.organizations, state.projects, state.keys, state.models, state.logs, state.archive,
        state.ledger, state.alerts, state.pricing,
      ]
      if (state.version === 1 && collections.every(Array.isArray)
        && state.receipts && typeof state.receipts === 'object' && !Array.isArray(state.receipts)) return state
    } catch {
      // A broken snapshot can still be recovered through reset.
    }
    throw new BillingPreviewError('STORAGE_UNAVAILABLE', 'دادهٔ دمو خوانده نشد. فضای مرورگر یا گزینهٔ بازنشانی دمو را بررسی کنید.')
  }

  function writeState(state: DemoState) {
    try {
      storage.setItem(billingStorageKey, JSON.stringify(state))
    } catch {
      throw new BillingPreviewError('STORAGE_UNAVAILABLE', 'مرورگر نتوانست تغییرات دمو را ذخیره کند.')
    }
  }

  async function exclusively<T>(run: () => Promise<T>): Promise<T> {
    const locks = globalThis.navigator?.locks
    return locks ? await locks.request(billingStorageKey, run) : run()
  }

  function transaction<T>(apply: (state: DemoState, now: Date, commit: () => void) => T) {
    return exclusively(async () => {
      await requireSession()
      // Read, modify and persist one snapshot without yielding during the mutation.
      const state = readState()
      return apply(state, clock(), () => writeState(state))
    })
  }

  function mutate<T>(apply: (state: DemoState, now: Date) => T) {
    return transaction((state, now, commit) => {
      const result = apply(state, now)
      commit()
      return result
    })
  }

  return {
    async getSnapshot() {
      await requireSession()
      const state = readState()
      const { organizations, projects, models, logs, archive, ledger, alerts, pricing } = state
      const keys = state.keys.map(({ hash: _hash, ...metadata }) => metadata)
      return { organizations, projects, keys, models, logs, archive, ledger, alerts, pricing }
    },

    saveOrganization(draft, id) {
      return mutate((state, now) => {
        const name = draft.name.trim()
        const email = draft.email.trim().toLowerCase()
        const phone = draft.phone.trim()
        const { budget, parentId, status } = draft
        if (!name || name.length > 160 || phone.length > 32 || !orgStatuses.includes(status)
          || (budget !== null && !integerIn(budget, 0, maxMoney))) invalid('نام، تلفن، وضعیت و سقف بودجهٔ سازمان را بررسی کنید.')
        if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) invalid('یک ایمیل معتبر وارد کنید.')
        if (state.organizations.some(item => item.id !== id && item.email.toLowerCase() === email)) {
          throw new BillingPreviewError('DUPLICATE_EMAIL', 'این ایمیل برای سازمان دیگری ثبت شده است.')
        }

        const existing = id ? requireItem(state.organizations.find(item => item.id === id), 'سازمان پیدا نشد.') : null
        for (let ancestorId = parentId; ancestorId !== null;) {
          if (ancestorId === id) invalid('انتخاب این والد یک چرخه در ساختار سازمان‌ها ایجاد می‌کند.')
          const ancestor = requireItem(state.organizations.find(item => item.id === ancestorId), 'سازمان والد پیدا نشد.')
          ancestorId = ancestor.parentId
        }
        const suspensionReason = status === 'suspended' ? existing?.suspensionReason ?? 'manual' : null
        const fields = { name, email, phone, budget, parentId, status, suspensionReason }
        if (existing) {
          Object.assign(existing, fields)
          return existing.id
        }
        const createdId = newId('org')
        state.organizations.push({ id: createdId, ...fields, wallet: 0, createdAt: now.toISOString() })
        return createdId
      })
    },

    saveProject(draft, id) {
      return mutate(state => {
        const name = draft.name.trim()
        const { orgId, budget, active } = draft
        if (!name || name.length > 160 || !integerIn(budget, 1, maxMoney) || typeof active !== 'boolean') {
          invalid('نام، وضعیت و سقف مثبت بودجهٔ پروژه را بررسی کنید.')
        }
        requireItem(state.organizations.find(item => item.id === orgId), 'سازمان پروژه پیدا نشد.')
        const existing = id ? requireItem(state.projects.find(item => item.id === id), 'پروژه پیدا نشد.') : null
        if (existing && existing.orgId !== orgId) invalid('برای حفظ سوابق مصرف، سازمان پروژه قابل تغییر نیست.')
        if (state.projects.some(item => item.id !== id && item.orgId === orgId && item.name.toLowerCase() === name.toLowerCase())) {
          throw new BillingPreviewError('DUPLICATE_PROJECT_NAME', 'این نام برای پروژه‌ای در همین سازمان ثبت شده است.')
        }
        if (existing) {
          Object.assign(existing, { name, budget, active })
          return existing.id
        }
        const createdId = newId('pr')
        state.projects.push({ id: createdId, name, orgId, budget, active })
        return createdId
      })
    },

    topUp(orgId, amount, note, operationId) {
      return mutate((state, now) => {
        const memo = note.trim()
        if (!integerIn(amount, 1, maxMoney) || memo.length > 320 || (operationId !== undefined && !uuid.test(operationId))) {
          invalid('مبلغ مثبت، توضیح و شناسهٔ شارژ را بررسی کنید.')
        }
        const org = requireItem(state.organizations.find(item => item.id === orgId), 'سازمان پیدا نشد.')
        if (org.status === 'closed') throw new BillingPreviewError('ORG_INACTIVE', 'سازمان بسته امکان دریافت شارژ ندارد.')
        const id = operationId ? 'credit:' + orgId + ':' + operationId.toLowerCase() : newId('credit')
        const previous = state.ledger.find(entry => entry.id === id)
        if (previous) {
          if (previous.amount !== amount || previous.note !== memo) {
            throw new BillingPreviewError('IDEMPOTENCY_CONFLICT', 'این شناسهٔ شارژ قبلاً برای مبلغ یا توضیح دیگری ثبت شده است.')
          }
          return
        }
        if (org.wallet > maxMoney - amount) invalid('ماندهٔ کیف پول از محدودهٔ مبلغ پشتیبانی‌شده بیشتر می‌شود.')
        org.wallet += amount
        if (org.suspensionReason === 'credit') {
          org.status = 'active'
          org.suspensionReason = null
        }
        state.ledger.push({
          id, orgId, logId: null, kind: 'top_up', amount, balance: org.wallet, note: memo, createdAt: now.toISOString(),
        })
      })
    },

    async issueKey(draft) {
      await requireSession()
      const { raw, hash, prefix } = await createKeyMaterial()
      return mutate((state, now) => {
        const name = draft.name.trim()
        const { projectId, rpm } = draft
        const expiry = draft.expiresAt === null ? null : Date.parse(draft.expiresAt)
        if (!name || name.length > 160 || !integerIn(rpm, 1, maxRpm)
          || (expiry !== null && (!Number.isFinite(expiry) || expiry <= now.getTime()))) {
          invalid('نام، محدودیت درخواست و تاریخ انقضای آینده را بررسی کنید.')
        }
        const project = requireItem(state.projects.find(item => item.id === projectId), 'پروژه پیدا نشد.')
        requireAvailableProject(state, project)
        const id = newId('key')
        state.keys.push({
          id, projectId, name, prefix, hash, rpm, expiresAt: expiry === null ? null : new Date(expiry).toISOString(),
          revoked: false, createdAt: now.toISOString(),
        })
        return { id, raw }
      })
    },

    async rotateKey(id) {
      await requireSession()
      const { raw, hash, prefix } = await createKeyMaterial()
      return mutate((state, now) => {
        const old = requireItem(state.keys.find(item => item.id === id), 'کلید پیدا نشد.')
        const unavailable = keyStatus(old, now)
        if (unavailable === 'KEY_REVOKED') throw new BillingPreviewError(unavailable, 'کلید ابطال‌شده قابل چرخش نیست.')
        if (unavailable === 'KEY_EXPIRED') throw new BillingPreviewError(unavailable, 'کلید منقضی‌شده قابل چرخش نیست.')
        const project = requireItem(state.projects.find(item => item.id === old.projectId), 'پروژه پیدا نشد.')
        requireAvailableProject(state, project)
        const replacement = { ...old, id: newId('key'), prefix, hash, createdAt: now.toISOString(), revoked: false }
        old.revoked = true
        state.keys.push(replacement)
        return { id: replacement.id, raw }
      })
    },

    revokeKey(id) {
      return mutate(state => {
        const key = requireItem(state.keys.find(item => item.id === id), 'کلید پیدا نشد.')
        key.revoked = true
      })
    },

    updateModel(id, { inputRate, outputRate, deprecated }) {
      return mutate((state, now) => {
        if (!integerIn(inputRate, 0, maxRate) || !integerIn(outputRate, 0, maxRate) || typeof deprecated !== 'boolean') {
          invalid('نرخ ورودی، نرخ خروجی و وضعیت مدل را بررسی کنید.')
        }
        const model = requireItem(state.models.find(item => item.id === id), 'مدل پیدا نشد.')
        if (model.inputRate !== inputRate || model.outputRate !== outputRate) {
          state.pricing.push({
            id: newId('price'), modelId: id, beforeInput: model.inputRate, beforeOutput: model.outputRate,
            afterInput: inputRate, afterOutput: outputRate, createdAt: now.toISOString(),
          })
        }
        Object.assign(model, { inputRate, outputRate, deprecated })
      })
    },

    async simulate(input, loseResponse = false) {
      await requireSession()
      if (!requestIsValid(input)) return { kind: 'rejected', requestId: input.requestId, code: 'INVALID_INPUT', replayed: false }
      const hash = input.key.kind === 'raw' ? await digest(input.key.value.trim()) : null
      const result = await transaction((state, now, commit) => evaluateSimulation(state, now, input, hash, commit))
      if (loseResponse && result.kind !== 'rejected' && !result.replayed) {
        throw new BillingPreviewError('RESPONSE_LOST', 'پاسخ شبیه‌سازی به پنل نرسید. نتیجه را با همان شناسهٔ درخواست بررسی کنید.')
      }
      return result
    },

    markAlertRead(id) {
      return mutate(state => {
        const alert = requireItem(state.alerts.find(item => item.id === id), 'هشدار پیدا نشد.')
        alert.read = true
      })
    },

    archiveOldLogs() {
      return mutate((state, now) => {
        const cutoff = now.getTime() - 90 * DAY_MS
        const eligible = state.logs.filter(log => Date.parse(log.requestedAt) < cutoff)
        state.logs = state.logs.filter(log => Date.parse(log.requestedAt) >= cutoff)
        state.archive.push(...eligible)
        return eligible.length
      })
    },

    reset() {
      return exclusively(async () => {
        await requireSession()
        writeState(seedDemo(clock()))
      })
    },
  }
}
