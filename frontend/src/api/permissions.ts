import type { OperatorSession } from './contract'

export const panelQueryKey = ['demo-panel'] as const

export function isOperator(session?: OperatorSession) {
  return session?.platformOperator ?? session?.operator.id === 'operator-demo'
}

export function hasPermission(session: OperatorSession | undefined, permission: string) {
  return isOperator(session) || Boolean(session?.scope?.permissions.includes(permission))
}

export function sessionIdentity(session: OperatorSession) {
  return [session.operator.id, session.scope?.tenantId ?? '', session.scope?.orgId ?? '', session.scope?.role ?? '',
    [...(session.scope?.permissions ?? [])].sort().join(','), String(isOperator(session))].join(':')
}

export function isAccessError(error: unknown) {
  return typeof error === 'object' && error !== null && 'code' in error &&
    ['AUTH_REQUIRED', 'SCOPE_CHANGED', 'ACCESS_DENIED'].includes(String(error.code))
}
