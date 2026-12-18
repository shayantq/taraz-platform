import * as Dialog from '@radix-ui/react-dialog'
import { Activity, Archive, Bell, ChartNoAxesCombined, Cpu, FileSpreadsheet, FileText, KeyRound, LoaderCircle, Network, X } from 'lucide-react'
import { useState } from 'react'
import type { ReactNode } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import type { AlertKind, BillingApi, DemoSnapshot } from '@/api/types'
import type { OperatorSession } from '@/api/contract'
import { hasPermission, isOperator } from '@/api/permissions'
import { ApiRequestError, downloadUsageReport } from '@/api/http'
import {
  hierarchySpend, idleKeys, modelReports, monthlyCreditFlow, projectDetails, projectRanks,
  ranksByOrganization, scopedHistory, spendSpikes, usageHistory,
} from './billing-reports'
import type { HistoryRow, ReportPeriod } from './billing-reports'
import { date, DAY_MS, money, monthKey, monthLabel, n, rate, time } from '@/lib/format'
import { Button } from '@/shared/ui/button'
import { Badge, EmptyState, Heading, Identity, SearchField, Table as DataTable, ViewTabs } from '@/shared/ui/management'

type Props = { api: BillingApi; state: DemoSnapshot; refresh: () => Promise<void>; session?: OperatorSession }

const periods: Record<ReportPeriod, string> = {
  month: 'ماه جاری میلادی', week: '۷ روز اخیر', '30-days': '۳۰ روز اخیر', all: 'همهٔ تاریخچه',
}
const tabs = [
  { value: 'reports', label: 'گزارش مصرف' },
  { value: 'alerts', label: 'هشدار و سلامت' },
  { value: 'history', label: 'تاریخچهٔ مصرف' },
] as const
const alertNames: Record<AlertKind, string> = {
  threshold_80: 'مصرف ۸۰٪ بودجهٔ پروژه', threshold_100: 'مصرف ۱۰۰٪ بودجهٔ پروژه',
  project_budget: 'رد درخواست به‌دلیل سقف پروژه', org_budget: 'رد درخواست به‌دلیل سقف سازمان', suspension: 'تعلیق به‌دلیل اتمام اعتبار',
}
const healthLabels = { empty: 'بدون داده', degraded: 'نرخ خطای بالا', slow: 'پاسخ کند', healthy: 'سالم' } as const
const percentFormat = new Intl.NumberFormat('fa-IR', { style: 'percent', maximumFractionDigits: 2 })
const percentage = (ratio: number | null) => ratio === null ? '—' : percentFormat.format(ratio)
const milliseconds = (value: number | null) => value === null ? '—' : `${n(Math.round(value))} میلی‌ثانیه`
const PAGE_SIZE = 20

function Tomans({ value }: { value: number }) {
  return <span className="amount"><bdi>{money(value, true)}</bdi> <small>تومان</small></span>
}

function Table({ label, columns, rows, numericColumns }: { label: string; columns: string[]; rows: ReactNode[]; numericColumns?: readonly number[] }) {
  if (rows.length === 0) return <EmptyState>موردی در این محدوده پیدا نشد.</EmptyState>
  return <DataTable label={label} headers={columns} numericColumns={numericColumns}>{rows}</DataTable>
}

function Reports({ state, scoped, history, orgId, now }: { state: DemoSnapshot; scoped: HistoryRow[]; history: HistoryRow[]; orgId: string; now: Date }) {
  const projects = state.projects.filter(project => !orgId || project.orgId === orgId)
  const [selectedProject, setSelectedProject] = useState('')
  const project = projects.find(item => item.id === selectedProject) ?? projects[0]
  const models = modelReports(state, scoped)
  const topOrganizations = ranksByOrganization(state, scoped).filter(row => !orgId || row.org.id === orgId)
  const topProjects = projectRanks(state, scoped, orgId)
  const details = project ? projectDetails(state, scoped, project.id) : []
  const hierarchy = hierarchySpend(state, history, orgId, now)
  const credit = monthlyCreditFlow(state, orgId, now)
  const charged = scoped.reduce((sum, log) => sum + log.charged, 0)
  const tokens = scoped.reduce((sum, log) => sum + log.input + log.output, 0)
  const failures = scoped.filter(log => log.status !== 200).length

  return (
    <>
      <div className="stat-grid report-summary">
        <div className="stat-card"><p className="stat-heading">برداشت ثبت‌شده</p><p className="stat-value"><Tomans value={charged} /></p></div>
        <div className="stat-card"><p className="stat-heading">تعداد درخواست</p><p className="stat-value">{n(scoped.length)}</p></div>
        <div className="stat-card"><p className="stat-heading">توکن ورودی و خروجی</p><p className="stat-value">{n(tokens)}</p></div>
        <div className="stat-card"><p className="stat-heading">خطای مدل</p><p className="stat-value">{n(failures)}</p></div>
      </div>
      <div className="module-grid report-grid report-grid-featured">
        <section className="module-card" aria-labelledby="cost-share-title">
          <div className="panel-head"><div><h2 id="cost-share-title">سهم هر مدل از برداشت</h2><p>از مجموع برداشت در محدودهٔ انتخابی</p></div><ChartNoAxesCombined size={21} aria-hidden /></div>
          <Table label="سهم هزینهٔ مدل‌ها" numericColumns={[2, 3, 4]} columns={['رتبه', 'مدل', 'درخواست', 'برداشت', 'سهم']} rows={models.map(row => <tr key={row.model.id}>
            <td>{n(row.rank)}</td><td><bdi dir="ltr">{row.model.name}</bdi></td><td>{n(row.requests)}</td><td><Tomans value={row.charged} /></td>
            <td className="numeric-cell">{percentage(row.share)}{row.share !== null && <meter aria-hidden min={0} max={1} value={row.share} />}</td>
          </tr>)} />
        </section>
        <section className="module-card" aria-labelledby="org-rank-title">
          <div className="panel-head"><div><h2 id="org-rank-title">رتبه‌بندی برداشت سازمان‌ها</h2><p>مصرف مستقیم هر سازمان و بدون جمع هزینهٔ تیم‌های فرزند</p></div><Network size={21} aria-hidden /></div>
          <Table label="رتبهٔ سازمان‌ها" numericColumns={[2]} columns={['رتبه', 'سازمان', 'برداشت مستقیم']} rows={topOrganizations.map(row => <tr key={row.org.id}>
            <td>{n(row.rank)}</td><td>{row.org.name}</td><td><Tomans value={row.charged} /></td>
          </tr>)} />
        </section>
      </div>
      <section className="module-card" aria-labelledby="project-report-title">
        <div className="panel-head"><div><h2 id="project-report-title">جزئیات مصرف پروژه</h2><p>تفکیک بر اساس مدل در بازهٔ انتخابی</p></div><FileText size={21} aria-hidden /></div>
        <div className="table-toolbar">
          <label className="field toolbar-field">پروژهٔ گزارش
            <select value={project?.id ?? ''} onChange={event => setSelectedProject(event.target.value)} disabled={projects.length === 0}>
              {!project && <option value="">پروژه‌ای در این سازمان وجود ندارد</option>}
              {projects.map(item => <option key={item.id} value={item.id}>{item.name}</option>)}
            </select>
          </label>
        </div>
        <Table label="مصرف پروژه به تفکیک مدل" numericColumns={[1, 2, 3, 4, 5, 6, 7]} columns={['مدل', 'درخواست', 'توکن ورودی', 'توکن خروجی', 'هزینهٔ محاسبه‌شده', 'برداشت', 'میانگین پاسخ', 'خطای مدل']}
          rows={details.map(row => <tr key={row.model.id}>
            <td><bdi dir="ltr">{row.model.name}</bdi></td><td>{n(row.requests)}</td><td>{n(row.input)}</td><td>{n(row.output)}</td>
            <td>{rate(row.calculated)} تومان</td><td><Tomans value={row.charged} /></td><td>{milliseconds(row.averageLatency)}</td><td>{n(row.failures)}</td>
          </tr>)} />
      </section>
      <div className="module-grid report-grid">
        <section className="module-card" aria-labelledby="project-ranks-title">
          <div className="panel-head"><div><h2 id="project-ranks-title">رتبه‌بندی پروژه‌ها</h2><p>رتبهٔ مصرف هر پروژه در سازمان خودش</p></div><ChartNoAxesCombined size={21} aria-hidden /></div>
          <Table label="رتبهٔ پروژه‌ها" numericColumns={[2, 3]} columns={['رتبه', 'پروژه', 'درخواست', 'برداشت']} rows={topProjects.map(row => <tr key={row.project.id}>
            <td>{n(row.rank)}</td><td>{row.project.name}<small>{row.org.name}</small></td><td>{n(row.requests)}</td><td><Tomans value={row.charged} /></td>
          </tr>)} />
        </section>
        <section className="module-card" aria-labelledby="hierarchy-title">
          <div className="panel-head"><div><h2 id="hierarchy-title">هزینهٔ سلسله‌مراتبی</h2><p>{monthLabel(monthKey(now))} میلادی</p></div><Network size={21} aria-hidden /></div>
          <Table label="مصرف سلسله‌مراتبی" numericColumns={[2, 3]} columns={['سازمان', 'والد', 'مستقیم', 'با فرزندان']} rows={hierarchy.map(row => <tr key={row.org.id}>
            <td>{row.org.name}</td><td>{row.parentName}</td><td><Tomans value={row.direct} /></td><td><Tomans value={row.subtotal} /></td>
          </tr>)} />
        </section>
      </div>
      <section className="module-card" aria-labelledby="credit-flow-title">
        <div className="panel-head"><h2 id="credit-flow-title">گردش اعتبار همهٔ ماه‌ها</h2></div>
        <Table label="گردش ماهانهٔ اعتبار" numericColumns={[2, 3]} columns={['ماه میلادی', 'سازمان', 'مجموع شارژ', 'مجموع برداشت']}
          rows={credit.map(([key, row]) => <tr key={key}>
            <td>{monthLabel(row.month)}</td><td>{row.orgName}</td><td><Tomans value={row.topUp} /></td><td><Tomans value={row.deductions} /></td>
          </tr>)} />
      </section>
    </>
  )
}

function Alerts({ api, state, refresh, history, orgId, now, session }: Props & { history: HistoryRow[]; orgId: string; now: Date }) {
  const [unread, setUnread] = useState(false)
  const [kind, setKind] = useState('')
  const [projectId, setProjectId] = useState('')
  const [alertMonth, setAlertMonth] = useState('')
  const [marking, setMarking] = useState<string | null>(null)
  const [error, setError] = useState('')
  const scope = state.alerts.filter(alert => !orgId || alert.orgId === orgId)
  const projects = state.projects.filter(project => !orgId || project.orgId === orgId)
  const months = [...new Set(scope.map(alert => alert.month))].sort().reverse()
  const alerts = scope.filter(alert => (!unread || !alert.read) && (!kind || alert.kind === kind)
    && (!projectId || alert.projectId === projectId) && (!alertMonth || alert.month === alertMonth))
    .sort((a, b) => b.createdAt.localeCompare(a.createdAt) || a.id.localeCompare(b.id))
  const models = modelReports(state, scopedHistory(history, orgId, 'all', now))
  const spikes = spendSpikes(state, history, orgId, now)
  const idle = idleKeys(state, history, orgId, now)

  async function markRead(id: string) {
    setError('')
    setMarking(id)
    try {
      await api.markAlertRead(id)
      await refresh()
    } catch {
      setError('وضعیت هشدار تازه نشد. دوباره تلاش کنید.')
    } finally {
      setMarking(null)
    }
  }

  return (
    <>
      <section className="module-card" aria-labelledby="quota-alerts-title">
        <div className="panel-head"><div><h2 id="quota-alerts-title">هشدارهای سهمیه و اعتبار</h2><p>{n(scope.filter(alert => !alert.read).length)} هشدار خوانده‌نشده</p></div><Bell size={21} aria-hidden /></div>
        <div className="table-toolbar alert-toolbar">
          <label className="field toolbar-field">نوع هشدار
            <select value={kind} onChange={event => setKind(event.target.value)}>
              <option value="">همهٔ نوع‌ها</option>
              {Object.entries(alertNames).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
            </select>
          </label>
          <label className="field toolbar-field">پروژهٔ هشدار
            <select value={projectId} onChange={event => setProjectId(event.target.value)}>
              <option value="">همهٔ پروژه‌ها</option>{projects.map(project => <option key={project.id} value={project.id}>{project.name}</option>)}
            </select>
          </label>
          <label className="field toolbar-field">ماه هشدار
            <select value={alertMonth} onChange={event => setAlertMonth(event.target.value)}>
              <option value="">همهٔ ماه‌ها</option>{months.map(month => <option key={month} value={month}>{monthLabel(month)}</option>)}
            </select>
          </label>
          <label className="checkbox-row"><input type="checkbox" checked={unread} onChange={event => setUnread(event.target.checked)} />فقط خوانده‌نشده‌ها</label>
          <span className="result-count" aria-live="polite">{n(alerts.length)} هشدار</span>
        </div>
        {error && <p className="notice notice-error" role="alert">{error}</p>}
        <Table label="هشدارهای سهمیه" columns={['هشدار', 'سازمان', 'پروژه', 'مصرف / سقف هنگام ثبت', 'زمان', 'وضعیت']} rows={alerts.map(alert => <tr key={alert.id}>
          <td>{alertNames[alert.kind]}</td>
          <td>{state.organizations.find(org => org.id === alert.orgId)?.name}</td>
          <td>{state.projects.find(project => project.id === alert.projectId)?.name ?? '—'}</td>
          <td>{alert.spend === undefined ? '—' : <><Tomans value={alert.spend} /><small>{alert.budget == null ? 'بدون سقف' : <Tomans value={alert.budget} />}</small></>}</td>
          <td>{date(alert.createdAt)}<small>{time(alert.createdAt)}</small></td>
          <td>{alert.read ? <span className="pill">خوانده شد</span> : isOperator(session) ? <Button variant="outline" disabled={marking !== null} onClick={() => { void markRead(alert.id) }}>{marking === alert.id ? 'در حال ثبت…' : 'علامت‌گذاری به‌عنوان خوانده‌شده'}</Button> : 'خوانده نشده'}</td>
        </tr>)} />
      </section>
      <section className="module-card" aria-labelledby="model-health-title">
        <div className="panel-head"><div><h2 id="model-health-title">سلامت مدل‌ها</h2><p>همهٔ تاریخچه در سازمان انتخابی</p></div><Activity size={21} aria-hidden /></div>
        <Table label="سلامت مدل‌ها" columns={['مدل', 'درخواست', 'خطا', 'نرخ خطا', 'میانگین پاسخ', 'سلامت']} rows={models.map(row => <tr key={row.model.id}>
          <td><bdi dir="ltr">{row.model.name}</bdi><small><bdi dir="ltr">{row.model.provider}</bdi>{row.model.deprecated && ' · غیرفعال'}</small></td>
          <td>{n(row.requests)}</td><td>{n(row.failures)}</td><td>{percentage(row.errorRate)}</td><td>{milliseconds(row.averageLatency)}</td>
          <td><Badge tone={row.health === 'healthy' ? 'success' : row.health === 'empty' ? 'neutral' : row.health === 'slow' ? 'warning' : 'error'}>{healthLabels[row.health]}</Badge>{row.smallSample && <small>کمتر از ۲۰ درخواست</small>}</td>
        </tr>)} />
      </section>
      <div className="module-grid report-grid">
        <section className="module-card" aria-labelledby="spikes-title">
          <div className="panel-head"><div><h2 id="spikes-title">جهش هزینهٔ امروز</h2><p>عبور از بیشترین برداشت ثبت‌شده در ۳۰ روز کامل قبل به وقت تهران</p></div><ChartNoAxesCombined size={21} aria-hidden /></div>
          <Table label="جهش هزینه" columns={['سازمان', 'امروز', 'اوج قبلی', 'روزهای دارای سابقه']} rows={spikes.map(row => <tr key={row.org.id}>
            <td>{row.org.name}</td><td><Tomans value={row.current} /></td><td><Tomans value={row.peak} /></td><td>{n(row.observedDays)}</td>
          </tr>)} />
        </section>
        <section className="module-card" aria-labelledby="idle-title">
          <div className="panel-head"><div><h2 id="idle-title">کلیدهای راکد</h2><p>کلیدهای فعال بدون درخواست در ۳۰ روز گذشته</p></div><KeyRound size={21} aria-hidden /></div>
          <Table label="کلیدهای راکد" columns={['کلید', 'پروژه', 'سن کلید', 'وضعیت بررسی']} rows={idle.map(row => <tr key={row.key.id}>
            <td>{row.key.name}<small><bdi dir="ltr">{row.key.prefix}</bdi></small></td>
            <td><Link to={'/dashboard/keys?project=' + encodeURIComponent(row.project.id)}>{row.project.name}</Link></td>
            <td>{n(Math.floor((now.getTime() - Date.parse(row.key.createdAt)) / DAY_MS))} روز</td>
            <td>{row.review ? 'آمادهٔ بررسی برای ابطال' : 'کلید تازه'}</td>
          </tr>)} />
        </section>
      </div>
    </>
  )
}

function LogDetails({ log, modelName, projectName, prefix }: { log: HistoryRow; modelName: string; projectName: string; prefix: string }) {
  return (
    <Dialog.Root>
      <Dialog.Trigger asChild><Button variant="ghost" size="icon" aria-label={'جزئیات درخواست ' + log.requestId}><FileText size={18} aria-hidden /></Button></Dialog.Trigger>
      <Dialog.Portal>
        <Dialog.Overlay className="dialog-overlay" />
        <Dialog.Content className="dialog-content detail-dialog">
          <div className="dialog-head">
            <div><Dialog.Title>جزئیات درخواست</Dialog.Title><Dialog.Description><bdi dir="ltr">{log.requestId}</bdi></Dialog.Description></div>
            <Dialog.Close asChild><Button variant="ghost" size="icon" aria-label="بستن جزئیات"><X size={20} aria-hidden /></Button></Dialog.Close>
          </div>
          <div className="detail-summary"><Badge active={log.status === 200}>{log.status === 200 ? 'موفق' : 'خطای مدل'} <bdi>{n(log.status)}</bdi></Badge>
            <div><span>برداشت نهایی</span><strong><Tomans value={log.charged} /></strong></div>
          </div>
          <dl className="request-details">
            <div><dt>شناسهٔ لاگ</dt><dd><bdi dir="ltr">{log.id}</bdi></dd></div>
            <div><dt>مدل</dt><dd><bdi dir="ltr">{modelName}</bdi></dd></div>
            <div><dt>پروژه</dt><dd>{projectName}</dd></div>
            <div><dt>پیشوند کلید</dt><dd><bdi dir="ltr">{prefix}</bdi></dd></div>
            <div><dt>وضعیت</dt><dd>{n(log.status)} · {log.archived ? 'آرشیوشده' : 'فعال'}</dd></div>
            <div><dt>توکن ورودی</dt><dd>{n(log.input)}</dd></div>
            <div><dt>توکن خروجی</dt><dd>{n(log.output)}</dd></div>
            <div><dt>تعرفهٔ ورودی / ۱٬۰۰۰ توکن</dt><dd>{rate(log.inputRate)} تومان</dd></div>
            <div><dt>تعرفهٔ خروجی / ۱٬۰۰۰ توکن</dt><dd>{rate(log.outputRate)} تومان</dd></div>
            <div><dt>زمان پاسخ</dt><dd>{milliseconds(log.latency)}</dd></div>
            <div><dt>هزینهٔ محاسبه‌شده</dt><dd>{rate(log.calculated)} تومان</dd></div>
            <div><dt>زمان ثبت</dt><dd>{date(log.requestedAt)}، {time(log.requestedAt)}</dd></div>
          </dl>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  )
}

function History({ api, state, refresh, scoped, orgId, now, requestId, period, clearRequest, showArchive, session }: Props & {
  scoped: HistoryRow[]; orgId: string; now: Date; requestId: string; period: ReportPeriod; clearRequest: () => void; showArchive: () => void
}) {
  const [status, setStatus] = useState('')
  const [source, setSource] = useState('')
  const [projectId, setProjectId] = useState('')
  const [query, setQuery] = useState('')
  const [page, setPage] = useState(1)
  const [archiving, setArchiving] = useState(false)
  const [archiveCount, setArchiveCount] = useState<number | null>(null)
  const [error, setError] = useState('')
  const [exporting, setExporting] = useState<'xlsx' | 'pdf' | null>(null)
  const [exportError, setExportError] = useState('')
  const projects = state.projects.filter(project => !orgId || project.orgId === orgId)
  const keys = new Map(state.keys.map(key => [key.id, key.prefix]))
  const modelNames = new Map(state.models.map(model => [model.id, model.name]))
  const projectNames = new Map(projects.map(project => [project.id, project.name]))
  const needle = query.trim().toLowerCase()
  const selected = scoped.filter(log => {
    if ((requestId && log.requestId !== requestId) || (status && log.status !== Number(status)) || (projectId && log.projectId !== projectId)) return false
    if (source && log.archived !== (source === 'archive')) return false
    return !needle || [log.requestId, modelNames.get(log.modelId), log.keyPrefix ?? keys.get(log.keyId)].some(value => value?.toLowerCase().includes(needle))
  })
  const pageCount = Math.max(1, Math.ceil(selected.length / PAGE_SIZE))
  const current = Math.min(page, pageCount)
  const cutoff = new Date(now.getTime() - 90 * DAY_MS).toISOString()
  const eligible = state.logs.filter(row => row.requestedAt < cutoff).length

  async function exportHistory(format: 'xlsx' | 'pdf') {
    if (exporting) return
    setExporting(format)
    setExportError('')
    try {
      await downloadUsageReport(format, { period, org: orgId, project: projectId, status, source, q: query.trim(), request: requestId }, session?.scope?.orgId)
    } catch (cause) {
      setExportError(cause instanceof ApiRequestError ? cause.message : 'دریافت فایل انجام نشد. دوباره تلاش کنید.')
    } finally {
      setExporting(null)
    }
  }

  async function archive() {
    setArchiving(true)
    setError('')
    setArchiveCount(null)
    try {
      const moved = await api.archiveOldLogs()
      await refresh()
      setArchiveCount(moved)
      setSource('archive')
      setStatus('')
      setProjectId('')
      setQuery('')
      setPage(1)
      showArchive()
    } catch {
      setError('نتیجهٔ انتقال آرشیو دریافت نشد. وضعیت تاریخچه را بررسی کنید.')
    } finally {
      setArchiving(false)
    }
  }

  return (
    <section className="module-card history-panel" aria-labelledby="history-title">
      <div className="panel-head history-heading">
        <div><h2 id="history-title">تاریخچهٔ درخواست‌ها</h2><p>{n(selected.length)} درخواست مطابق فیلتر</p></div>
        {hasPermission(session, 'finance.read') && <div className="inline-actions" aria-label="خروجی تاریخچه" role="group" aria-busy={exporting !== null}>
          <Button variant="outline" disabled={selected.length === 0 || exporting !== null} onClick={() => { void exportHistory('xlsx') }}>
            {exporting === 'xlsx' ? <LoaderCircle size={17} className="spinner" aria-hidden /> : <FileSpreadsheet size={17} aria-hidden />}
            دریافت Excel
          </Button>
          <Button disabled={selected.length === 0 || exporting !== null} onClick={() => { void exportHistory('pdf') }}>
            {exporting === 'pdf' ? <LoaderCircle size={17} className="spinner" aria-hidden /> : <FileText size={17} aria-hidden />}
            دریافت PDF
          </Button>
        </div>}
      </div>
      {exportError && <p className="notice notice-error" role="alert">{exportError}</p>}
      <div className="table-toolbar history-toolbar">
        <SearchField value={query} onChange={value => { setQuery(value); setPage(1) }} label="جست‌وجوی شناسه، مدل یا پیشوند" placeholder="شناسه، مدل یا پیشوند کلید…" />
        <label className="field toolbar-field">پروژهٔ درخواست
          <select value={projectId} onChange={event => { setProjectId(event.target.value); setPage(1) }}>
            <option value="">همهٔ پروژه‌ها</option>{projects.map(project => <option key={project.id} value={project.id}>{project.name}</option>)}
          </select>
        </label>
        <label className="field toolbar-field">وضعیت درخواست
          <select value={status} onChange={event => { setStatus(event.target.value); setPage(1) }}>
            <option value="">همهٔ وضعیت‌ها</option><option value="200">موفق · ۲۰۰</option><option value="429">خطای مدل · ۴۲۹</option><option value="500">خطای مدل · ۵۰۰</option>
          </select>
        </label>
        <label className="field toolbar-field">محل نگهداری
          <select value={source} onChange={event => { setSource(event.target.value); setPage(1) }}>
            <option value="">فعال و آرشیو</option><option value="active">فعال</option><option value="archive">آرشیو</option>
          </select>
        </label>
      </div>
      {requestId && <div className="notice inline-actions">درخواست <bdi dir="ltr">{requestId}</bdi><Button variant="ghost" onClick={clearRequest}>پاک کردن فیلتر شناسه</Button></div>}
      <Table label="درخواست‌های ثبت‌شده" numericColumns={[2, 3, 4]} columns={['مدل و پروژه', 'وضعیت', 'توکن', 'برداشت', 'زمان پاسخ', 'زمان ثبت', 'نگهداری', 'جزئیات']}
        rows={selected.slice((current - 1) * PAGE_SIZE, current * PAGE_SIZE).map(log => <tr key={log.id}>
          <td><Identity icon={<Cpu size={17} />} title={<bdi dir="ltr">{modelNames.get(log.modelId) ?? log.modelId}</bdi>} secondary={projectNames.get(log.projectId)} /></td>
          <td><Badge active={log.status === 200}>{n(log.status)}</Badge></td>
          <td className="numeric-cell">{n(log.input + log.output)}</td><td className="numeric-cell"><strong><Tomans value={log.charged} /></strong></td>
          <td className="numeric-cell">{n(log.latency)} <small className="latency-unit" title="میلی‌ثانیه">ms</small></td><td>{date(log.requestedAt)}<small>{time(log.requestedAt)}</small></td>
          <td>{log.archived ? 'آرشیو' : 'فعال'}</td><td><LogDetails log={log} modelName={modelNames.get(log.modelId) ?? log.modelId}
            projectName={projectNames.get(log.projectId) ?? log.projectId} prefix={log.keyPrefix ?? keys.get(log.keyId) ?? '—'} /></td>
        </tr>)} />
      <div className="table-footer">
        <span aria-live="polite">{n(selected.length)} درخواست · صفحهٔ {n(current)} از {n(pageCount)}</span>
        {pageCount > 1 && <div className="inline-actions">
          <Button variant="outline" disabled={current === 1} onClick={() => setPage(current - 1)}>صفحهٔ قبل</Button>
          <Button variant="outline" disabled={current >= pageCount} onClick={() => setPage(current + 1)}>صفحهٔ بعد</Button>
        </div>}
      </div>
      {isOperator(session) && <div className="archive-tools">
        <div className="inline-actions">
          <Button variant="outline" disabled={archiving || eligible === 0} onClick={() => { void archive() }}><Archive size={17} aria-hidden />{archiving ? 'در حال انتقال…' : 'آرشیو لاگ‌های قدیمی'}</Button>
          <span>{n(eligible)} لاگ قدیمی‌تر از ۹۰ روز در کل دمو</span>
        </div>
        {archiveCount !== null && <p role="status">{n(archiveCount)} لاگ به آرشیو منتقل شد.</p>}
        {error && <p className="notice-error" role="alert">{error}</p>}
      </div>}
    </section>
  )
}

export function MonitoringPage({ api, state, refresh, session }: Props) {
  const [params, setParams] = useSearchParams()
  const requestedOrg = params.get('org') ?? ''
  const orgId = state.organizations.some(org => org.id === requestedOrg) ? requestedOrg : ''
  const requestedPeriod = params.get('period')
  const period = requestedPeriod && Object.hasOwn(periods, requestedPeriod) ? requestedPeriod as ReportPeriod : 'month'
  const requestedTab = params.get('tab')
  const financial = hasPermission(session, 'finance.read')
  const tab = requestedTab === 'alerts' || requestedTab === 'history' ? requestedTab : financial ? 'reports' : 'history'
  const requestId = params.get('request') ?? ''
  const now = new Date()
  const history = usageHistory(state)
  const scoped = scopedHistory(history, orgId, period, now)

  function filter(changes: Record<string, string>) {
    const next = new URLSearchParams(params)
    for (const [key, value] of Object.entries(changes)) {
      if (value) next.set(key, value)
      else next.delete(key)
    }
    setParams(next)
  }

  return (
    <>
      <Heading title="پایش و گزارش مصرف" description="برداشت، هشدار و سابقهٔ درخواست‌ها به وقت تهران" />
      <ViewTabs label="بخش‌های پایش" value={tab} options={tabs.filter(item => financial || item.value !== 'reports')} onChange={value => filter({ tab: value })} />
      <section className="scope-toolbar monitoring-scope" aria-label="دامنهٔ پایش">
          <label className="field toolbar-field"><span>سازمان</span>
            <select value={orgId} onChange={event => filter({ org: event.target.value, request: '' })}>
              <option value="">همهٔ سازمان‌ها</option>{state.organizations.map(org => <option key={org.id} value={org.id}>{org.name}</option>)}
            </select>
          </label>
          {tab !== 'alerts' && <label className="field toolbar-field"><span>بازهٔ گزارش</span>
            <select value={period} onChange={event => filter({ period: event.target.value })}>
              {Object.entries(periods).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
            </select>
          </label>}
      </section>
      {tab === 'reports' && <Reports state={state} scoped={scoped} history={history} orgId={orgId} now={now} />}
      {tab === 'alerts' && <Alerts key={orgId} api={api} state={state} refresh={refresh} session={session} history={history} orgId={orgId} now={now} />}
      {tab === 'history' && <History key={orgId} api={api} state={state} refresh={refresh} session={session} scoped={scoped} period={period} orgId={orgId} now={now} requestId={requestId}
        clearRequest={() => filter({ request: '' })} showArchive={() => filter({ period: 'all', request: '' })} />}
    </>
  )
}
