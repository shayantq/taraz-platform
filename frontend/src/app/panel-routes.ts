import { Activity, Building2, Cpu, FlaskConical, KeyRound, LayoutDashboard, Wallet, UsersRound, ShieldCheck } from 'lucide-react'
import { lazy } from 'react'
import type { OperatorSession } from '@/api/contract'
import { hasPermission, isOperator } from '@/api/permissions'

export const panelRoutes = [
  { path: '/dashboard', segment: null, label: 'نمای کلی', icon: LayoutDashboard, history: true, group: 'workspace',
    Screen: lazy(() => import('@/features/read/dashboard')) },
  { path: '/dashboard/organizations', segment: 'organizations', label: 'سازمان‌ها و پروژه‌ها', icon: Building2, history: true, group: 'workspace',
    Screen: lazy(() => import('@/features/org/organizations-page').then(module => ({ default: module.OrganizationsPage }))) },
  { path: '/dashboard/keys', segment: 'keys', label: 'کلیدهای API', icon: KeyRound, history: false, group: 'workspace',
    Screen: lazy(() => import('@/features/iam/keys-page').then(module => ({ default: module.KeysPage }))) },
  { path: '/dashboard/models', segment: 'models', label: 'مدل‌ها و تعرفه‌ها', icon: Cpu, history: false, group: 'workspace',
    Screen: lazy(() => import('@/features/models/models-page').then(module => ({ default: module.ModelsPage }))) },
  { path: '/dashboard/wallet', segment: 'wallet', label: 'کیف پول', icon: Wallet, history: false, group: 'operations',
    Screen: lazy(() => import('@/features/funds/wallet-page').then(module => ({ default: module.WalletPage }))) },
  { path: '/dashboard/simulator', segment: 'simulator', label: 'شبیه‌ساز درخواست', icon: FlaskConical, history: false, group: 'operations',
    Screen: lazy(() => import('@/features/meter/simulator').then(module => ({ default: module.SimulatorPage }))) },
  { path: '/dashboard/monitoring', segment: 'monitoring', label: 'گزارش‌ها و هشدارها', icon: Activity, history: true, group: 'operations',
    Screen: lazy(() => import('@/features/read/monitoring').then(module => ({ default: module.MonitoringPage }))) },
] as const

export const platformPanelRoutes = [
  { path: '/dashboard/access', label: 'اعضا و تیم‌ها', icon: UsersRound, history: false, group: 'workspace' },
  { path: '/dashboard/gateway-check', label: 'بررسی دسترسی Gateway', icon: ShieldCheck, history: false, group: 'operations' },
] as const

export function routeAllowed(session: OperatorSession, path: string) {
  if (path === '/dashboard/access') return !isOperator(session) && hasPermission(session, 'members.manage')
  if (path === '/dashboard/gateway-check') return !isOperator(session) && hasPermission(session, 'gateway.test')
  if (isOperator(session)) return true
  if (path === '/dashboard/simulator') return false
  if (path === '/dashboard/wallet') return hasPermission(session, 'finance.read')
  return hasPermission(session, 'workspace.read')
}

export function findPanelRoute(pathname: string) {
  return [...panelRoutes, ...platformPanelRoutes].find(route => route.path === pathname.replace(/\/$/, ''))
}

export function resumePanelPath(value: unknown) {
  if (typeof value !== 'string') return '/dashboard'
  return findPanelRoute(value.split(/[?#]/, 1)[0]) ? value : '/dashboard'
}
