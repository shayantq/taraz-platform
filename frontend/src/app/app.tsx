import { QueryClient, QueryClientProvider, useQuery, useQueryClient } from '@tanstack/react-query'
import { LoaderCircle } from 'lucide-react'
import { DirectionProvider } from '@radix-ui/react-direction'
import { lazy, Suspense, useEffect, useRef, type ReactNode } from 'react'
import { BrowserRouter, Navigate, Route, Routes, useLocation } from 'react-router-dom'
import type { SignInInput } from '@/api/contract'
import { operatorApi as api, platformApi } from '@/api/http'
import { sessionIdentity } from '@/api/permissions'
import { LoginPage } from '@/features/iam/login'
import { Button } from '@/shared/ui/button'

import { AppearanceSelect, useAppearance, localeLayout } from '@/shared/ui/appearance'
import { panelQueryKey } from './panel-data'
import { resumePanelPath } from './panel-routes'

const Panel = lazy(() => import('./panel'))
const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
const sessionQuery = ['session'] as const

function ScreenLoading() {
  return <div className="screen-status" role="status"><LoaderCircle className="spinner" aria-hidden /> در حال آماده‌سازی پنل…</div>
}

function AppRoutes({ appearance }: { appearance: ReactNode }) {
  const query = useQueryClient()
  const location = useLocation()
  const { data: session, isPending, isError, refetch } = useQuery({ queryKey: sessionQuery, queryFn: api.getSession, refetchInterval: 30000 })
  const identity = session ? sessionIdentity(session) : null
  const previous = useRef<string | null>(null)

  useEffect(() => {
    const old = previous.current
    previous.current = identity
    if (old && old !== identity) {
      const key = [...panelQueryKey, old]
      void query.cancelQueries({ queryKey: key }).then(() => query.removeQueries({ queryKey: key }))
    }
  }, [identity, query])

  useEffect(() => {
    if (!session) return
    const remaining = Date.parse(session.expiresAt) - Date.now()
    const timer = window.setTimeout(() => { void query.invalidateQueries({ queryKey: sessionQuery }) }, Math.max(0, remaining))
    return () => window.clearTimeout(timer)
  }, [session, query])

  async function signIn(input: SignInInput) {
    const next = await api.signIn(input)
    await query.cancelQueries({ queryKey: panelQueryKey })
    query.removeQueries({ queryKey: panelQueryKey })
    query.setQueryData(sessionQuery, next)
  }

  async function signOut() {
    await api.signOut()
    await query.cancelQueries({ queryKey: panelQueryKey })
    query.setQueryData(sessionQuery, null)
    query.removeQueries({ queryKey: panelQueryKey })
  }

  async function switchScope(orgId: string) {
    await query.cancelQueries({ queryKey: panelQueryKey })
    await query.cancelQueries({ queryKey: sessionQuery })
    const next = await platformApi.switchScope(orgId)
    query.removeQueries({ queryKey: panelQueryKey })
    query.setQueryData(sessionQuery, next)
  }

  if (isPending) return <ScreenLoading />
  if (isError) return <div className="screen-status" role="alert">
    دسترسی به سرویس ورود برقرار نشد.
    <Button variant="outline" onClick={() => { void refetch() }}>تلاش دوباره</Button>
  </div>

  const dashboardPath = resumePanelPath(location.state?.next)
  return (
    <Routes>
      <Route path="/login" element={session ? <Navigate to={dashboardPath} replace /> : <LoginPage onSignIn={signIn} appearance={appearance} />} />
      <Route path="/dashboard/*" element={session ? (
        <Suspense fallback={<ScreenLoading />}><Panel key={identity ?? undefined} session={session} onSignOut={signOut} onSwitchScope={switchScope} appearance={appearance} /></Suspense>
      ) : <Navigate to="/login" replace state={{ next: location.pathname + location.search + location.hash }} />} />
      <Route path="*" element={<Navigate to={session ? '/dashboard' : '/login'} replace />} />
    </Routes>
  )
}

export function App({ locale = 'fa' }: { locale?: keyof typeof localeLayout }) {
  const appearance = useAppearance()
  const { language, direction } = localeLayout[locale]
  useEffect(() => {
    document.documentElement.lang = language
    document.documentElement.dir = direction
  }, [language, direction])
  return (
    <DirectionProvider dir={direction}>
      <BrowserRouter>
        <QueryClientProvider client={client}><AppRoutes appearance={<AppearanceSelect {...appearance} />} /></QueryClientProvider>
      </BrowserRouter>
    </DirectionProvider>
  )
}
