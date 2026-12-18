export const dashboardPeriods = [7, 30] as const
export type DashboardPeriod = (typeof dashboardPeriods)[number]

export interface SignInInput {
  email: string
  password: string
}

export interface OperatorSession {
  operator: { id: string; name: string; email: string }
  expiresAt: string
  platformOperator?: boolean
  scope?: { tenantId: string; orgId: string; role: MemberRole; permissions: string[] } | null
}

export type MemberRole = 'admin' | 'developer' | 'finance' | 'viewer'

export interface OrganizationMembership {
  tenantId: string
  orgId: string
  tenantName: string
  organizationName: string
  role: MemberRole
}

export interface OrganizationOption {
  id: string
  name: string
}

export interface UsageEntry {
  id: string
  requestId: string
  modelName: string
  modelCode: string
  projectName: string
  keyPrefix: string
  promptTokens: number
  completionTokens: number
  latencyMs: number
  statusCode: number
  inputRate: string
  outputRate: string
  calculatedCost: string
  chargedCost: string
  requestedAt: string
}

export interface DashboardOverview {
  organization: OrganizationOption
  currency: 'TOMAN'
  asOf: string
  month: string
  days: DashboardPeriod
  walletBalance: string
  monthlySpend: string
  budgetCap: string | null
  remainingBudget: string | null
  project?: {
    id: string
    name: string
    budgetCap: string
    monthlySpend: string
    remainingBudget: string
  }
  requestCount: number
  periodChargedCost: string
  spendTrend: { day: string; chargedCost: string; requestCount: number }[]
  recentRequests: UsageEntry[]
}

export type PreviewErrorCode = 'AUTH_INVALID' | 'AUTH_REQUIRED' | 'INVALID_INPUT' | 'NOT_FOUND'

export interface ErrorBody {
  error: { code: PreviewErrorCode; message: string; retryable: boolean }
}

export interface PreviewApi {
  signIn(input: SignInInput): Promise<OperatorSession>
  getSession(): Promise<OperatorSession | null>
  signOut(): Promise<void>
  listOrganizations(): Promise<{ items: OrganizationOption[]; nextCursor: null }>
  getOverview(organizationId: string, days: DashboardPeriod): Promise<DashboardOverview>
}
