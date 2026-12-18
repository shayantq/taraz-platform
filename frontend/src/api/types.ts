export type OrgStatus = 'active' | 'suspended' | 'closed'

export interface Organization {
  id: string
  name: string
  parentId: string | null
  email: string
  phone: string
  wallet: number
  budget: number | null
  status: OrgStatus
  suspensionReason: 'credit' | 'manual' | null
  createdAt: string
}

export interface Project {
  id: string
  orgId: string
  name: string
  budget: number
  active: boolean
}

export interface ApiKey {
  id: string
  projectId: string
  name: string
  prefix: string
  hash: string
  rpm: number
  expiresAt: string | null
  revoked: boolean
  createdAt: string
  scopes?: KeyScope[]
}

export type KeyScope = 'gateway:invoke' | 'models:read'

export interface Model {
  id: string
  code: string
  name: string
  provider: string
  inputRate: number
  outputRate: number
  deprecated: boolean
  tone: 'violet' | 'mint' | 'blue' | 'amber' | 'rose'
}

export interface UsageLog {
  id: string
  requestId: string
  keyId: string
  keyPrefix?: string
  projectId: string
  orgId: string
  modelId: string
  input: number
  output: number
  inputRate: number
  outputRate: number
  calculated: number
  charged: number
  latency: number
  status: number
  requestedAt: string
}

export interface CreditEntry {
  id: string
  orgId: string
  logId: string | null
  kind: 'top_up' | 'deduction'
  type?: 'TopUp' | 'UsageDeduction' | 'Refund' | 'ManualAdjustment'
  amount: number
  balance: number
  note: string
  createdAt: string
}

export type AlertKind = 'threshold_80' | 'threshold_100' | 'project_budget' | 'org_budget' | 'suspension'

export interface QuotaAlert {
  id: string
  kind: AlertKind
  orgId: string
  projectId: string | null
  month: string
  createdAt: string
  read: boolean
  spend?: number
  budget?: number | null
}

export interface PriceChange {
  id: string
  modelId: string
  beforeInput: number
  beforeOutput: number
  afterInput: number
  afterOutput: number
  createdAt: string
}

export type RequestErrorCode =
  | 'INVALID_INPUT' | 'KEY_NOT_FOUND' | 'KEY_REVOKED' | 'KEY_EXPIRED'
  | 'ORG_INACTIVE' | 'PROJECT_INACTIVE' | 'MODEL_INACTIVE' | 'RATE_LIMITED'
  | 'INSUFFICIENT_CREDIT' | 'PROJECT_BUDGET_EXCEEDED' | 'ORG_BUDGET_EXCEEDED'
  | 'IDEMPOTENCY_CONFLICT'

export interface SimulationInput {
  requestId: string
  key: { kind: 'sample' | 'raw'; value: string; prefix?: string }
  modelId: string
  modelCode?: string
  input: number
  output: number
  latency: number
  providerStatus: 200 | 429 | 500
}

export type SimulationResult =
  | { kind: 'rejected'; requestId: string; code: RequestErrorCode; replayed: boolean }
  | {
      kind: 'charged' | 'provider_error'
      requestId: string
      log: UsageLog
      walletBefore: number
      walletAfter: number
      projectRemaining: number
      alertKinds: AlertKind[]
      replayed: boolean
    }

export interface DemoSnapshot {
  organizations: Organization[]
  projects: Project[]
  keys: Omit<ApiKey, 'hash'>[]
  models: Model[]
  logs: UsageLog[]
  archive: UsageLog[]
  ledger: CreditEntry[]
  alerts: QuotaAlert[]
  pricing: PriceChange[]
}

export interface DemoState extends Omit<DemoSnapshot, 'keys'> {
  version: 1
  keys: ApiKey[]
  receipts: Record<string, { signature: string; result: SimulationResult }>
}

export type OrgDraft = Pick<Organization, 'name' | 'email' | 'phone' | 'parentId' | 'budget' | 'status'>
export type ProjectDraft = Pick<Project, 'name' | 'orgId' | 'budget' | 'active'>
export type KeyDraft = Pick<ApiKey, 'name' | 'projectId' | 'rpm' | 'expiresAt' | 'scopes'>

export interface BillingApi {
  getSnapshot(signal?: AbortSignal): Promise<DemoSnapshot>
  saveOrganization(draft: OrgDraft, id?: string): Promise<string>
  saveProject(draft: ProjectDraft, id?: string): Promise<string>
  topUp(orgId: string, amount: number, note: string, operationId?: string): Promise<void>
  issueKey(draft: KeyDraft): Promise<{ id: string; raw: string }>
  rotateKey(id: string): Promise<{ id: string; raw: string }>
  revokeKey(id: string): Promise<void>
  updateModel(id: string, pricing: Pick<Model, 'inputRate' | 'outputRate' | 'deprecated'>): Promise<void>
  simulate(input: SimulationInput, loseResponse?: boolean): Promise<SimulationResult>
  markAlertRead(id: string): Promise<void>
  archiveOldLogs(): Promise<number>
}
