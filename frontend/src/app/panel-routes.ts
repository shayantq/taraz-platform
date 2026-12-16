import { Activity, Building2, Cpu, FlaskConical, KeyRound, LayoutDashboard, Wallet } from 'lucide-react'
import { lazy } from 'react'

export const panelRoutes = [
  { path: '/dashboard', segment: null, label: 'نمای کلی', icon: LayoutDashboard, history: true,
    Screen: lazy(() => import('@/features/read/dashboard')) },
  { path: '/dashboard/organizations', segment: 'organizations', label: 'سازمان‌ها و پروژه‌ها', icon: Building2, history: true,
    Screen: lazy(() => import('@/features/org/organizations-page').then(module => ({ default: module.OrganizationsPage }))) },
  { path: '/dashboard/keys', segment: 'keys', label: 'کلیدهای API', icon: KeyRound, history: false,
    Screen: lazy(() => import('@/features/iam/keys-page').then(module => ({ default: module.KeysPage }))) },
  { path: '/dashboard/models', segment: 'models', label: 'مدل‌ها و تعرفه‌ها', icon: Cpu, history: false,
    Screen: lazy(() => import('@/features/models/models-page').then(module => ({ default: module.ModelsPage }))) },
  { path: '/dashboard/wallet', segment: 'wallet', label: 'کیف پول', icon: Wallet, history: false,
    Screen: lazy(() => import('@/features/funds/wallet-page').then(module => ({ default: module.WalletPage }))) },
  { path: '/dashboard/simulator', segment: 'simulator', label: 'شبیه‌ساز درخواست', icon: FlaskConical, history: false,
    Screen: lazy(() => import('@/features/meter/simulator').then(module => ({ default: module.SimulatorPage }))) },
  { path: '/dashboard/monitoring', segment: 'monitoring', label: 'گزارش‌ها و هشدارها', icon: Activity, history: true,
    Screen: lazy(() => import('@/features/read/monitoring').then(module => ({ default: module.MonitoringPage }))) },
] as const

export function findPanelRoute(pathname: string) {
  return panelRoutes.find(route => route.path === pathname.replace(/\/$/, ''))
}

export function resumePanelPath(value: unknown) {
  if (typeof value !== 'string') return '/dashboard'
  return findPanelRoute(value.split(/[?#]/, 1)[0]) ? value : '/dashboard'
}
