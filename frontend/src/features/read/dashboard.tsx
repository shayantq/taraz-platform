import * as Dialog from '@radix-ui/react-dialog'
import { Activity, Building2, CalendarDays, ChartNoAxesCombined, ChevronDown, Cpu, FileText, FlaskConical, FolderKanban, Gauge, Wallet, X } from 'lucide-react'
import { useEffect, useMemo } from 'react'
import type { ReactNode } from 'react'
import { Link, useLocation, useSearchParams } from 'react-router-dom'
import { Bar, BarChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts'
import type { DashboardOverview, DashboardPeriod, UsageEntry, OperatorSession } from '@/api/contract'
import { hasPermission, isOperator } from '@/api/permissions'
import { getPreviewOverview } from '@/api/preview'
import { MAIN_ORG } from '@/api/seed'
import type { DemoSnapshot } from '@/api/types'
import { compact, date, monthLabel, n, time } from '@/lib/format'
import { Button } from '@/shared/ui/button'
import { Badge, EmptyState, Identity } from '@/shared/ui/management'

const localDay = new Intl.DateTimeFormat('fa-IR', { month: 'short', day: 'numeric', timeZone: 'Asia/Tehran' })
const dayLabel = (value: string) => localDay.format(new Date(value + 'T12:00:00Z'))

function displayAmount(value: string, precise = false) {
  const [whole, fraction] = value.split('.')
  const localized = new Intl.NumberFormat('fa-IR').format(BigInt(whole))
  if (!fraction || (!precise && Number(fraction) === 0)) return localized
  return localized + '٫' + Array.from(fraction, digit => n(Number(digit))).join('')
}

function Currency({ value, precise = false }: { value: string; precise?: boolean }) {
  return <span className="amount"><bdi>{displayAmount(value, precise)}</bdi> <small>تومان</small></span>
}

function Stat({ label, value, icon, note, className = '' }: { label: string; value: ReactNode; icon: ReactNode; note: string; className?: string }) {
  return (
    <div className={'stat-card ' + className}>
      <div className="stat-heading"><span>{label}</span><span className="stat-icon">{icon}</span></div>
      <div className="stat-value">{value}</div>
      <div className="stat-note">{note}</div>
    </div>
  )
}

function SpendingChart({ overview, onPeriodChange }: { overview: DashboardOverview; onPeriodChange: (days: DashboardPeriod) => void }) {
  const chart = overview.spendTrend.map(point => ({ ...point, amount: Number(point.chargedCost) }))

  return (
    <section id="usage" className="panel chart-panel" aria-labelledby="usage-title">
      <div className="panel-head">
        <div><h2 id="usage-title">روند مصرف</h2><p>برداشت ثبت‌شده در هر روز</p></div>
        <div className="period-control" aria-label="بازهٔ گزارش" role="group">
          <button type="button" aria-pressed={overview.days === 7} onClick={() => onPeriodChange(7)}>۷ روز</button>
          <button type="button" aria-pressed={overview.days === 30} onClick={() => onPeriodChange(30)}>۳۰ روز</button>
        </div>
      </div>
      <div className="chart-summary">
        <div><span>جمع برداشت این بازه</span><strong><Currency value={overview.periodChargedCost} /></strong></div>
        <span className="chart-key"><span className="chart-legend" /> هزینهٔ ثبت‌شده</span>
      </div>
      {overview.requestCount === 0 ? <div className="chart-empty"><Activity size={30} aria-hidden /><p>در این بازه درخواستی ثبت نشده است.</p></div> : (
        <div className="chart-canvas" dir="ltr">
          <ResponsiveContainer width="100%" height="100%" minWidth={0}>
            <BarChart data={chart} margin={{ top: 10, right: 12, left: 0, bottom: 4 }} accessibilityLayer>
              <CartesianGrid stroke="var(--line)" strokeDasharray="3 4" vertical={false} />
              <XAxis dataKey="day" tickFormatter={dayLabel} tick={{ fill: 'var(--muted)', fontSize: 12 }} tickMargin={12} tickLine={false} axisLine={false} minTickGap={18} />
              <YAxis width={58} tickFormatter={compact} tick={{ fill: 'var(--muted)', fontSize: 12 }} tickLine={false} axisLine={false} />
              <Tooltip
                contentStyle={{ direction: 'rtl', borderRadius: 8, backgroundColor: 'var(--raised)', color: 'var(--ink)', border: '1px solid var(--line)' }}
                labelFormatter={value => dayLabel(String(value))}
                formatter={(_value, _name, item) => [displayAmount(String(item.payload?.chargedCost ?? '0.00')) + ' تومان', 'برداشت']}
              />
              <Bar dataKey="amount" fill="var(--iris)" maxBarSize={44} radius={[4, 4, 0, 0]} isAnimationActive={false} />
            </BarChart>
          </ResponsiveContainer>
        </div>
      )}
    </section>
  )
}

function BudgetCard({ overview }: { overview: DashboardOverview }) {
  const budget = overview.project ?? overview
  const cap = Number(budget.budgetCap)
  const consumed = cap ? Math.round(100 * Number(budget.monthlySpend) / cap) : 0
  const progress = Math.max(0, Math.min(100, consumed))
  const color = consumed >= 100 ? 'var(--error-text)' : consumed >= 80 ? 'var(--warning-text)' : 'var(--iris)'

  return (
    <section className="panel budget-panel" aria-labelledby="budget-title">
      <div className="panel-head"><div><h2 id="budget-title">سهمیهٔ ماهانه</h2><p>{monthLabel(overview.month)} · میلادی</p></div><Gauge size={21} aria-hidden /></div>
      <div className="budget-indicator">
        <div className="budget-number">
          <strong>{cap > 0 ? n(consumed) + '٪' : '—'}</strong>
          <span>{budget.budgetCap === null ? 'سقف تعیین نشده' : cap === 0 ? 'سقف صفر' : 'از سهمیه مصرف شده'}</span>
        </div>
        {cap > 0 && <div className="budget-meter" role="progressbar" aria-label="درصد مصرف بودجهٔ ماهانه"
          aria-valuenow={progress} aria-valuetext={n(consumed) + ' درصد مصرف‌شده'}>
          <span style={{ width: progress + '%', backgroundColor: color }} />
        </div>}
      </div>
      <dl className="budget-data">
        <div><dt>مصرف ماه جاری</dt><dd><Currency value={budget.monthlySpend} /></dd></div>
        <div><dt>{overview.project ? 'سقف پروژه' : 'سقف سازمان'}</dt><dd>{budget.budgetCap === null ? 'بدون سقف' : <Currency value={budget.budgetCap} />}</dd></div>
        <div className="budget-remaining"><dt>ماندهٔ بودجه</dt><dd>{budget.remainingBudget === null ? '—' : <Currency value={budget.remainingBudget} />}</dd></div>
      </dl>
    </section>
  )
}

function Status({ code }: { code: number }) {
  return <Badge active={code === 200}>
    {code === 200 ? 'موفق' : 'خطای مدل'} <bdi>{n(code)}</bdi>
  </Badge>
}

function RequestDetails({ request }: { request: UsageEntry }) {
  return (
    <Dialog.Root>
      <Dialog.Trigger asChild><Button variant="ghost" size="icon" aria-label={'جزئیات درخواست ' + request.requestId}><FileText size={19} aria-hidden /></Button></Dialog.Trigger>
      <Dialog.Portal>
        <Dialog.Overlay className="dialog-overlay" />
        <Dialog.Content className="dialog-content detail-dialog">
          <div className="dialog-head">
            <div><Dialog.Title>جزئیات درخواست</Dialog.Title><Dialog.Description><bdi dir="ltr">{request.requestId}</bdi></Dialog.Description></div>
            <Dialog.Close asChild><Button variant="ghost" size="icon" aria-label="بستن جزئیات"><X size={20} aria-hidden /></Button></Dialog.Close>
          </div>
          <div className="detail-summary"><Status code={request.statusCode} /><div><span>برداشت نهایی</span><strong><Currency value={request.chargedCost} precise /></strong></div></div>
          <dl className="request-details">
            <div><dt>شناسهٔ لاگ</dt><dd><bdi dir="ltr">{request.id}</bdi></dd></div>
            <div><dt>مدل</dt><dd><bdi dir="ltr">{request.modelCode}</bdi></dd></div>
            <div><dt>پروژه</dt><dd>{request.projectName}</dd></div>
            <div><dt>پیشوند کلید</dt><dd><bdi dir="ltr">{request.keyPrefix}</bdi></dd></div>
            <div><dt>وضعیت</dt><dd><Status code={request.statusCode} /></dd></div>
            <div><dt>توکن ورودی</dt><dd>{n(request.promptTokens)}</dd></div>
            <div><dt>توکن خروجی</dt><dd>{n(request.completionTokens)}</dd></div>
            <div><dt>تعرفهٔ ورودی / ۱٬۰۰۰ توکن</dt><dd><Currency value={request.inputRate} precise /></dd></div>
            <div><dt>تعرفهٔ خروجی / ۱٬۰۰۰ توکن</dt><dd><Currency value={request.outputRate} precise /></dd></div>
            <div><dt>زمان پاسخ</dt><dd>{n(request.latencyMs)} میلی‌ثانیه</dd></div>
            <div><dt>هزینهٔ محاسبه‌شده</dt><dd><Currency value={request.calculatedCost} precise /></dd></div>
            <div><dt>زمان ثبت</dt><dd>{date(request.requestedAt)}، {time(request.requestedAt)}</dd></div>
          </dl>
          <div className="dialog-actions">
            <Button variant="outline" asChild>
              <Link to={'/dashboard/monitoring?tab=history&period=all&request=' + encodeURIComponent(request.requestId)}>مشاهده در تاریخچه</Link>
            </Button>
          </div>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  )
}

function RecentRequests({ overview }: { overview: DashboardOverview }) {
  return (
    <section id="requests" className="panel request-panel" aria-labelledby="requests-title">
      <div className="panel-head"><div><h2 id="requests-title">آخرین درخواست‌ها</h2><p>{overview.project?.name ?? overview.organization.name} · {n(overview.days)} روز اخیر</p></div>
        <Button variant="outline" asChild><Link to={'/dashboard/monitoring?' + new URLSearchParams({ tab: 'history', org: overview.organization.id, period: overview.days === 7 ? 'week' : '30-days' })}>تاریخچهٔ سازمان</Link></Button>
      </div>
      {overview.recentRequests.length === 0 ? <EmptyState>درخواستی برای نمایش وجود ندارد.</EmptyState> : (
        <div className="table-scroll" role="region" aria-label="جدول آخرین درخواست‌ها" tabIndex={0}>
          <table>
            <thead><tr><th>مدل و پروژه</th><th>وضعیت</th><th>تعداد توکن</th><th>برداشت</th><th>زمان ثبت</th><th><span className="sr-only">جزئیات</span></th></tr></thead>
            <tbody>{overview.recentRequests.map(request => <tr key={request.id}>
              <td><Identity icon={<Cpu size={17} />} title={<bdi dir="ltr">{request.modelName}</bdi>} secondary={request.projectName} /></td>
              <td><Status code={request.statusCode} /></td>
              <td>{n(request.promptTokens + request.completionTokens)}</td>
              <td><Currency value={request.chargedCost} /></td>
              <td>{date(request.requestedAt)}<small>{time(request.requestedAt)}</small></td>
              <td><RequestDetails request={request} /></td>
            </tr>)}</tbody>
          </table>
        </div>
      )}
    </section>
  )
}

export default function Dashboard({ state, session }: { state: DemoSnapshot; session?: OperatorSession }) {
  const [params, setParams] = useSearchParams()
  const { hash } = useLocation()
  const preferred = params.get('org') ?? MAIN_ORG
  const organizationId = state.organizations.find(item => item.id === preferred)?.id ?? state.organizations[0]?.id
  const requestedProjectId = params.get('project')
  const projects = state.projects.filter(item => item.orgId === organizationId)
  const projectId = projects.find(item => item.id === requestedProjectId)?.id
  const days = params.get('days') === '30' ? 30 : 7
  const overview = useMemo(
    () => organizationId ? getPreviewOverview(state, organizationId, days, new Date(), projectId) : null,
    [state, organizationId, days, projectId],
  )

  useEffect(() => {
    if (!hash || !overview) return
    if (['#overview', '#usage', '#requests'].includes(hash)) document.getElementById(hash.slice(1))?.scrollIntoView({ block: 'start' })
  }, [hash, overview])

  function filter(key: 'org' | 'days' | 'project', value: string) {
    const next = new URLSearchParams(params)
    if (key === 'org') next.delete('project')
    if (value) next.set(key, value)
    else next.delete(key)
    setParams(next)
  }

  return (
    <>
      <div className="overview-heading" id="overview">
        <div>
          <h1>نمای کلی مصرف</h1>
          <p>اعتبار، سهمیه و درخواست‌های سازمان را مرور کنید.</p>
        </div>
        {isOperator(session) ? <Button asChild><Link to="/dashboard/simulator"><FlaskConical size={18} aria-hidden /> شبیه‌سازی درخواست</Link></Button> :
          hasPermission(session, 'gateway.test') && <Button asChild><Link to="/dashboard/gateway-check"><FlaskConical size={18} aria-hidden /> بررسی دسترسی کلید</Link></Button>}
      </div>
      <div className="overview-filters scope-toolbar">
        <div className="org-picker">
          <label htmlFor="organization">سازمان</label>
          <div><Building2 size={18} aria-hidden />
            <select id="organization" value={organizationId ?? ''} disabled={!organizationId} onChange={event => filter('org', event.target.value)}>
              {!organizationId && <option value="">سازمانی ثبت نشده</option>}
              {state.organizations.map(item => <option key={item.id} value={item.id}>{item.name}</option>)}
            </select>
            <ChevronDown aria-hidden size={17} />
          </div>
        </div>
        <div className="org-picker">
          <label htmlFor="overview-project">پروژه</label>
          <div><FolderKanban size={18} aria-hidden />
            <select id="overview-project" value={projectId ?? ''} onChange={event => filter('project', event.target.value)}>
              <option value="">همهٔ پروژه‌ها</option>
              {projects.map(item => <option key={item.id} value={item.id}>{item.name}</option>)}
            </select>
            <ChevronDown aria-hidden size={17} />
          </div>
        </div>
        {overview && <span className="scope-asof"><CalendarDays size={16} aria-hidden /> زمان محاسبه در مرورگر: {date(overview.asOf)}، {time(overview.asOf)}</span>}
      </div>
      {!overview ? <div className="panel report-state" role="status">
        برای مشاهدهٔ گزارش، یک سازمان ایجاد کنید.
      </div> : (
        <>
          <div className="stat-grid">
            <Stat label="ماندهٔ کیف پول" value={<Currency value={overview.walletBalance} />} icon={<Wallet size={21} aria-hidden />}
              note={overview.organization.name} className="stat-wallet" />
            <Stat label="هزینهٔ این ماه سازمان" value={<Currency value={overview.monthlySpend} />} icon={<ChartNoAxesCombined size={21} aria-hidden />}
              note={monthLabel(overview.month) + ' · میلادی'} />
            <Stat label="ماندهٔ بودجهٔ پروژه" value={overview.project ? <Currency value={overview.project.remainingBudget} /> : '—'}
              icon={<Gauge size={21} aria-hidden />} note={overview.project?.name ?? 'یک پروژه را انتخاب کنید.'} />
            <Stat label="درخواست‌های ثبت‌شده" value={n(overview.requestCount)} icon={<Activity size={21} aria-hidden />}
              note={n(overview.days) + ' روز اخیر'} />
          </div>
          <div className="analysis-grid">
            <SpendingChart overview={overview} onPeriodChange={period => filter('days', String(period))} />
            <BudgetCard overview={overview} />
          </div>
          <RecentRequests overview={overview} />
        </>
      )}
    </>
  )
}
