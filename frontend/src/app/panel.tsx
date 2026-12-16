import * as Dialog from '@radix-ui/react-dialog'
import { useQueryClient } from '@tanstack/react-query'
import { LayoutDashboard, LoaderCircle, LogOut, Menu, X } from 'lucide-react'
import { Suspense, useEffect, useState, type ReactNode } from 'react'
import { Navigate, NavLink, Route, Routes, useLocation } from 'react-router-dom'
import { ApiRequestError, billingApi as api } from '@/api/http'
import type { OperatorSession } from '@/api/contract'
import { Brand } from '@/shared/ui/brand'
import { Button } from '@/shared/ui/button'

import { usePanelData } from './panel-data'
import { findPanelRoute, panelRoutes } from './panel-routes'

function PanelNavigation({ mobile = false }: { mobile?: boolean }) {
  return <nav className="panel-nav" aria-label="بخش‌های داشبورد">
    {panelRoutes.map(({ path, label, icon: Icon }) => {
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

export default function Panel({ session, onSignOut, appearance }: {
  session: OperatorSession
  onSignOut: () => Promise<void>
  appearance: ReactNode
}) {
  const [logoutError, setLogoutError] = useState(false)
  const query = useQueryClient()
  const { pathname, hash } = useLocation()
  const page = findPanelRoute(pathname.toLowerCase())
  const { state, error, refresh } = usePanelData(session.operator.id, page?.history ?? true)

  useEffect(() => {
    if (!hash) window.scrollTo(0, 0)
  }, [pathname, hash])

  useEffect(() => {
    if (error instanceof ApiRequestError && error.code === 'AUTH_REQUIRED') {
      void query.invalidateQueries({ queryKey: ['session'] })
    }
  }, [error, query])

  async function signOut() {
    setLogoutError(false)
    try {
      await onSignOut()
    } catch {
      setLogoutError(true)
    }
  }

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
                <PanelNavigation mobile />
              </Dialog.Content>
            </Dialog.Portal>
          </Dialog.Root>
        </div>
      </header>
      <main className="dashboard-main" id="panel-main" tabIndex={-1}>
        {logoutError && <p className="notice notice-error snapshot-warning" role="alert">ارتباط برای خروج برقرار نشد. دوباره تلاش کنید.</p>}
        {error && !state ? <div className="panel report-state" role="alert">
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
                  const content = <Screen api={api} state={state} refresh={refresh} />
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
