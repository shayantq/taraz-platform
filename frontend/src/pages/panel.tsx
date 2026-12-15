import * as Dialog from '@radix-ui/react-dialog'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { Activity, Building2, Cpu, FlaskConical, KeyRound, LayoutDashboard, LoaderCircle, LogOut, Menu, Wallet, X } from 'lucide-react'
import { lazy, Suspense, useEffect, useState } from 'react'
import { Navigate, NavLink, Route, Routes, useLocation } from 'react-router-dom'
import { ApiRequestError, billingApi as api } from '@/api/http'
import type { OperatorSession } from '@/api/contract'
import { Brand } from '@/ui/brand'
import { Button } from '@/ui/button'

const Dashboard = lazy(() => import('./dashboard'))
const Organizations = lazy(() => import('./management/organizations-page').then(module => ({ default: module.OrganizationsPage })))
const Keys = lazy(() => import('./management/keys-page').then(module => ({ default: module.KeysPage })))
const Models = lazy(() => import('./management/models-page').then(module => ({ default: module.ModelsPage })))
const WalletPage = lazy(() => import('./management/wallet-page').then(module => ({ default: module.WalletPage })))
const Simulator = lazy(() => import('./simulator').then(module => ({ default: module.SimulatorPage })))
const Monitoring = lazy(() => import('./monitoring').then(module => ({ default: module.MonitoringPage })))

const navigation = [
  { path: '/dashboard', label: 'نمای کلی', icon: LayoutDashboard },
  { path: '/dashboard/organizations', label: 'سازمان‌ها و پروژه‌ها', icon: Building2 },
  { path: '/dashboard/keys', label: 'کلیدهای API', icon: KeyRound },
  { path: '/dashboard/models', label: 'مدل‌ها و تعرفه‌ها', icon: Cpu },
  { path: '/dashboard/wallet', label: 'کیف پول', icon: Wallet },
  { path: '/dashboard/simulator', label: 'شبیه‌ساز درخواست', icon: FlaskConical },
  { path: '/dashboard/monitoring', label: 'گزارش‌ها و هشدارها', icon: Activity },
] as const

function PanelNavigation({ mobile = false }: { mobile?: boolean }) {
  return <nav className="panel-nav" aria-label="بخش‌های داشبورد">
    {navigation.map(({ path, label, icon: Icon }) => {
      const link = <NavLink to={path} end key={path}><Icon size={19} aria-hidden />{label}</NavLink>
      return mobile ? <Dialog.Close key={path} asChild>{link}</Dialog.Close> : link
    })}
  </nav>
}

function Loading() {
  return <div className="panel report-state" role="status">
    <LoaderCircle className="spinner" aria-hidden /> در حال آماده‌سازی این بخش…
  </div>
}

export default function Panel({ session, onSignOut }: {
  session: OperatorSession
  onSignOut: () => Promise<void>
}) {
  const [logoutError, setLogoutError] = useState(false)
  const query = useQueryClient()
  const { pathname, hash } = useLocation()
  const queryKey = ['billing-snapshot', session.operator.id] as const
  const { data: state, error, isError, refetch } = useQuery({ queryKey, queryFn: ({ signal }) => api.getSnapshot(signal) })

  useEffect(() => {
    if (!hash) window.scrollTo(0, 0)
  }, [pathname, hash])

  useEffect(() => {
    if (error instanceof ApiRequestError && error.code === 'AUTH_REQUIRED') {
      void query.invalidateQueries({ queryKey: ['session'] })
    }
  }, [error, query])

  async function refresh() {
    await query.invalidateQueries({ queryKey, exact: true }, { throwOnError: true })
  }

  async function signOut() {
    setLogoutError(false)
    try {
      await onSignOut()
    } catch {
      setLogoutError(true)
    }
  }

  const page = navigation.find(item => item.path === pathname || item.path + '/' === pathname)
  const PageIcon = page?.icon ?? LayoutDashboard

  return <div className="dashboard">
    <a className="skip-link" href="#panel-main">رفتن به محتوای اصلی</a>
    <aside className="sidebar">
      <Brand />
      <PanelNavigation />
      <div className="sidebar-user">
        <span aria-hidden className="avatar">م</span>
        <div><strong>{session.operator.name}</strong><small>نشست آزمایشی</small></div>
        <Button variant="ghost" size="icon" aria-label="خروج از پنل" onClick={() => { void signOut() }}>
          <LogOut size={19} aria-hidden />
        </Button>
      </div>
    </aside>
    <div className="workspace">
      <header className="dashboard-top">
        <div className="desktop-context"><PageIcon size={19} aria-hidden /> {page?.label ?? 'پنل مدیریت مصرف'}</div>
        <div className="mobile-brand"><Brand /></div>
        <div className="top-actions">
          <span className="demo-label">SQL Server</span>
          <Button variant="ghost" size="icon" className="mobile-exit" aria-label="خروج از پنل" onClick={() => { void signOut() }}>
            <LogOut size={19} aria-hidden />
          </Button>
          <Dialog.Root>
            <Dialog.Trigger asChild>
              <Button variant="ghost" size="icon" className="mobile-menu" aria-label="منوی داشبورد">
                <Menu size={22} aria-hidden />
              </Button>
            </Dialog.Trigger>
            <Dialog.Portal>
              <Dialog.Overlay className="dialog-overlay" />
              <Dialog.Content className="dialog-content menu-dialog" aria-describedby={undefined}>
                <div className="dialog-head">
                  <Dialog.Title>بخش‌های داشبورد</Dialog.Title>
                  <Dialog.Close asChild><Button variant="ghost" size="icon" aria-label="بستن منو"><X size={20} aria-hidden /></Button></Dialog.Close>
                </div>
                <PanelNavigation mobile />
              </Dialog.Content>
            </Dialog.Portal>
          </Dialog.Root>
        </div>
      </header>
      <main className="dashboard-main" id="panel-main" tabIndex={-1}>
        {logoutError && <p className="notice notice-error snapshot-warning" role="alert">ارتباط برای خروج برقرار نشد. دوباره تلاش کنید.</p>}
        {isError && !state ? <div className="panel report-state" role="alert">
          دریافت اطلاعات از سرویس تراز ممکن نشد.
          <Button variant="outline" onClick={() => { void refetch() }}>تلاش دوباره</Button>
        </div> : !state ? <Loading /> : (
          <>
            {isError && <p className="notice notice-error snapshot-warning" role="alert">
              داده‌ها تازه نشدند. آخرین اطلاعات خوانده‌شده نمایش داده می‌شود.
            </p>}
            <Suspense fallback={<Loading />}>
              <Routes>
                <Route index element={<Dashboard state={state} />} />
                <Route path="organizations" element={<Organizations api={api} state={state} refresh={refresh} />} />
                <Route path="keys" element={<Keys api={api} state={state} refresh={refresh} />} />
                <Route path="models" element={<Models api={api} state={state} refresh={refresh} />} />
                <Route path="wallet" element={<WalletPage api={api} state={state} refresh={refresh} />} />
                <Route path="simulator" element={<Simulator api={api} state={state} refresh={refresh} />} />
                <Route path="monitoring" element={<Monitoring api={api} state={state} refresh={refresh} />} />
                <Route path="*" element={<Navigate to="/dashboard" replace />} />
              </Routes>
            </Suspense>
          </>
        )}
      </main>
    </div>
  </div>
}
