import * as Dialog from '@radix-ui/react-dialog'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { LoaderCircle, LogOut, Menu, X } from 'lucide-react'
import { lazy, Suspense, useEffect, useMemo, useState, type ReactNode } from 'react'
import { Navigate, NavLink, Route, Routes, useLocation } from 'react-router-dom'
import { ApiRequestError, createBillingApi, platformApi } from '@/api/http'
import type { OperatorSession } from '@/api/contract'
import { Brand } from '@/shared/ui/brand'
import { Button } from '@/shared/ui/button'

import { usePanelData } from './panel-data'
import { findPanelRoute, panelRoutes, platformPanelRoutes, routeAllowed } from './panel-routes'
import { hasPermission, isAccessError, isOperator, sessionIdentity } from '@/api/permissions'
import { panelQueryKey } from './panel-data'

const AccessPage = lazy(() => import('@/features/iam/access-page'))
const GatewayCheckPage = lazy(() => import('@/features/iam/gateway-check'))

const navigationGroups = [
  { id: 'workspace', label: 'مدیریت فضای کار' },
  { id: 'operations', label: 'مصرف و اعتبار' },
] as const

function PanelNavigation({ session, mobile = false }: { session: OperatorSession; mobile?: boolean }) {
  return <nav className="panel-nav" aria-label="بخش‌های داشبورد">
    {navigationGroups.map(group => <div className="nav-group" key={group.id}>
      <span className="nav-group-label">{group.label}</span>
      {[...panelRoutes, ...platformPanelRoutes].filter(route => route.group === group.id && routeAllowed(session, route.path)).map(({ path, label, icon: Icon }) => {
        const link = <NavLink to={path} end key={path}><Icon size={18} strokeWidth={1.8} aria-hidden /><span>{label}</span></NavLink>
        return mobile ? <Dialog.Close key={path} asChild>{link}</Dialog.Close> : link
      })}
    </div>)}
  </nav>
}

function Loading() {
  return <div className="panel report-state" role="status">
    <LoaderCircle className="spinner" aria-hidden /> در حال آماده‌سازی این بخش…
  </div>
}

export default function Panel({ session, onSignOut, onSwitchScope, appearance }: {
  session: OperatorSession
  onSignOut: () => Promise<void>
  onSwitchScope: (orgId: string) => Promise<void>
  appearance: ReactNode
}) {
  const [logoutError, setLogoutError] = useState(false)
  const [scopeError, setScopeError] = useState('')
  const [switching, setSwitching] = useState(false)
  const query = useQueryClient()
  const { pathname, hash } = useLocation()
  const page = findPanelRoute(pathname.toLowerCase())
  const operator = isOperator(session)
  const allowed = page ? routeAllowed(session, page.path) : false
  const accessPage = page?.path === '/dashboard/access'
  const checkPage = page?.path === '/dashboard/gateway-check'
  const workspace = hasPermission(session, 'workspace.read')
  const api = useMemo(() => createBillingApi(session.scope?.orgId), [session.scope?.orgId])
  const { state, error, refresh } = usePanelData(session, page?.history ?? true, workspace && allowed && !accessPage && !checkPage)
  const memberships = useQuery({ queryKey: [...panelQueryKey, sessionIdentity(session), 'memberships'],
    queryFn: ({ signal }) => platformApi.listScopes(signal), enabled: !operator })

  useEffect(() => {
    if (!hash) window.scrollTo(0, 0)
  }, [pathname, hash])

  useEffect(() => {
    if (isAccessError(error) || isAccessError(memberships.error)) {
      void query.invalidateQueries({ queryKey: ['session'] })
    }
  }, [error, memberships.error, query])

  async function changeScope(orgId: string) {
    setScopeError('')
    setSwitching(true)
    try { await onSwitchScope(orgId) }
    catch (cause) {
      setScopeError(cause instanceof ApiRequestError ? cause.message : 'تغییر سازمان انجام نشد.')
      void query.invalidateQueries({ queryKey: ['session'] })
    } finally { setSwitching(false) }
  }

  async function signOut() {
    setLogoutError(false)
    try {
      await onSignOut()
    } catch {
      setLogoutError(true)
    }
  }

  return <div className="dashboard">
    <a className="skip-link" href="#panel-main">رفتن به محتوای اصلی</a>
    <aside className="sidebar">
      <div className="sidebar-brand"><Brand /></div>
      <div className="workspace-label">
        <span className="workspace-avatar" aria-hidden>ت</span>
        <span><strong>کنسول تراز</strong><small>{operator ? 'فضای کار آزمایشی' : 'AI Gateway'}</small></span>
      </div>
      <PanelNavigation session={session} />
      <div className="sidebar-user">
        <span aria-hidden className="avatar">{session.operator.name.trim().slice(0, 1) || "م"}</span>
        <div><strong>{session.operator.name}</strong><small>{operator ? 'نشست آزمایشی' : session.scope?.role ?? 'بدون عضویت'}</small></div>
        <Button variant="ghost" size="icon" aria-label="خروج از پنل" onClick={() => { void signOut() }}>
          <LogOut size={19} aria-hidden />
        </Button>
      </div>
    </aside>
    <div className="workspace">
      <header className="dashboard-top">
        <div className="desktop-context" aria-label="مسیر صفحه">
          <span>کنسول تراز</span><span className="breadcrumb-divider" aria-hidden>/</span><strong>{page?.label ?? 'پنل مدیریت مصرف'}</strong>
        </div>
        <div className="mobile-brand"><Brand /></div>
        <div className="top-actions">
          <span className="environment-label"><span aria-hidden /> {operator ? 'دموی محلی' : 'Gateway'}</span>
          {appearance}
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
                <PanelNavigation session={session} mobile />
              </Dialog.Content>
            </Dialog.Portal>
          </Dialog.Root>
        </div>
      </header>
      <main className="dashboard-main" id="panel-main" tabIndex={-1}>
        {logoutError && <p className="notice notice-error snapshot-warning" role="alert">ارتباط برای خروج برقرار نشد. دوباره تلاش کنید.</p>}
        {!operator && <section className="scope-toolbar" aria-label="سازمان نشست">
          <label className="field toolbar-field"><span>سازمان فعال نشست</span><select value={session.scope?.orgId ?? ''} disabled={switching || memberships.isPending}
            onChange={event => { if (event.target.value) void changeScope(event.target.value) }}>
            <option value="" disabled>سازمان را انتخاب کنید</option>
            {memberships.data?.map(item => <option key={item.orgId} value={item.orgId}>{item.tenantName} · {item.organizationName}</option>)}
          </select></label>
          {scopeError && <p className="notice-error" role="alert">{scopeError}</p>}
        </section>}
        {switching ? <Loading /> : !page ? <Navigate to="/dashboard" replace /> : !allowed ? <section className="panel report-state" role="status">
          {workspace ? 'برای این صفحه مجوز ندارید.' : 'برای سازمان منتخب دسترسی Gateway فعال نیست یا عضویت ندارید.'}
          {routeAllowed(session, '/dashboard/access') && <Button asChild><NavLink to="/dashboard/access">اعضا و تیم‌ها</NavLink></Button>}
        </section> : accessPage || checkPage ? <Suspense fallback={<Loading />}>
          {accessPage ? <AccessPage session={session} /> : <GatewayCheckPage session={session} />}
        </Suspense> : (error && !state) || isAccessError(error) ? <div className="panel report-state" role="alert">
          دریافت اطلاعات از سرویس تراز ممکن نشد.
          <Button variant="outline" onClick={() => { void refresh().catch(() => undefined) }}>تلاش دوباره</Button>
        </div> : !state ? <Loading /> : (
          <>
            {error && <p className="notice notice-error snapshot-warning" role="alert">
              داده‌ها تازه نشدند. آخرین اطلاعات خوانده‌شده نمایش داده می‌شود.
            </p>}
            <Suspense fallback={<Loading />}>
              <Routes>
                {panelRoutes.map(({ path, segment, Screen }) => {
                  const content = routeAllowed(session, path) ? <Screen api={api} state={state} refresh={refresh} session={session} /> : <Navigate to="/dashboard" replace />
                  return segment === null
                    ? <Route key={path} index element={content} />
                    : <Route key={path} path={segment} element={content} />
                })}
                <Route path="*" element={<Navigate to="/dashboard" replace />} />
              </Routes>
            </Suspense>
          </>
        )}
      </main>
    </div>
  </div>
}
