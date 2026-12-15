import { QueryClient, QueryClientProvider, useQuery, useQueryClient } from '@tanstack/react-query'
import { LoaderCircle } from 'lucide-react'
import { DirectionProvider } from '@radix-ui/react-direction'
import { lazy, Suspense, useEffect } from 'react'
import { BrowserRouter, Navigate, Route, Routes, useLocation } from 'react-router-dom'
import type { SignInInput } from './api/contract'
import { operatorApi as api } from './api/http'
import { LoginPage } from './pages/login'
import { Button } from './ui/button'

const Panel = lazy(() => import('./pages/panel'))
const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
const sessionQuery = ['session'] as const

function ScreenLoading() {
  return <div className="screen-status" role="status"><LoaderCircle className="spinner" aria-hidden /> در حال آماده‌سازی پنل…</div>
}

function AppRoutes() {
  const query = useQueryClient()
  const location = useLocation()
  const { data: session, isPending, isError, refetch } = useQuery({ queryKey: sessionQuery, queryFn: api.getSession })

  useEffect(() => {
    if (!session) return
    const remaining = Date.parse(session.expiresAt) - Date.now()
    const timer = window.setTimeout(() => { void query.invalidateQueries({ queryKey: sessionQuery }) }, Math.max(0, remaining))
    return () => window.clearTimeout(timer)
  }, [session, query])

  async function signIn(input: SignInInput) {
    const next = await api.signIn(input)
    query.setQueryData(sessionQuery, next)
  }

  async function signOut() {
    await api.signOut()
    query.setQueryData(sessionQuery, null)
    query.removeQueries({ queryKey: ['billing-snapshot'] })
  }

  if (isPending) return <ScreenLoading />
  if (isError) return <div className="screen-status" role="alert">
    دسترسی به سرویس ورود برقرار نشد.
    <Button variant="outline" onClick={() => { void refetch() }}>تلاش دوباره</Button>
  </div>

  const nextPath: unknown = location.state?.next
  const dashboardPath = typeof nextPath === 'string' && /^\/dashboard(?:\/(?:organizations|keys|models|wallet|simulator|monitoring))?(?:[?#]|$)/.test(nextPath)
    ? nextPath
    : '/dashboard'

  return (
    <Routes>
      <Route path="/login" element={session ? <Navigate to={dashboardPath} replace /> : <LoginPage onSignIn={signIn} />} />
      <Route path="/dashboard/*" element={session ? (
        <Suspense fallback={<ScreenLoading />}><Panel session={session} onSignOut={signOut} /></Suspense>
      ) : <Navigate to="/login" replace state={{ next: location.pathname + location.search + location.hash }} />} />
      <Route path="*" element={<Navigate to={session ? '/dashboard' : '/login'} replace />} />
    </Routes>
  )
}

export function App() {
  return (
    <DirectionProvider dir="rtl">
      <BrowserRouter>
        <QueryClientProvider client={client}><AppRoutes /></QueryClientProvider>
      </BrowserRouter>
    </DirectionProvider>
  )
}
