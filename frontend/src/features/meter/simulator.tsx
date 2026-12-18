import { Activity, FlaskConical, ReceiptText, RotateCcw } from 'lucide-react'
import { useRef, useState } from 'react'
import type { FormEvent } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { sampleSecret } from '@/api/demo-fixtures'
import { ApiRequestError } from '@/api/http'
import { costs } from '@/api/seed'
import type { AlertKind, BillingApi, DemoSnapshot, RequestErrorCode, SimulationInput, SimulationResult } from '@/api/types'
import type { OperatorSession } from '@/api/contract'
import { money, n, parseAmount, pct, rate } from '@/lib/format'
import { Button } from '@/shared/ui/button'
import { Badge, EmptyState, Heading } from '@/shared/ui/management'

type Props = { api: BillingApi; state: DemoSnapshot; refresh: () => Promise<void>; session?: OperatorSession }

const errors: Record<RequestErrorCode, string> = {
  INVALID_INPUT: 'مقادیر درخواست معتبر نیستند.',
  KEY_NOT_FOUND: 'کلید در پنل پیدا نشد. کلید صادرشده را کامل وارد کنید.',
  KEY_REVOKED: 'این کلید باطل شده است.',
  KEY_EXPIRED: 'تاریخ انقضای کلید گذشته است.',
  ORG_INACTIVE: 'سازمان اجازهٔ مصرف ندارد.',
  PROJECT_INACTIVE: 'سازمان یا پروژه غیرفعال است.',
  MODEL_INACTIVE: 'مدل برای درخواست‌های جدید غیرفعال است.',
  RATE_LIMITED: 'سقف تعداد درخواست‌های این کلید در یک دقیقه پر شده است.',
  INSUFFICIENT_CREDIT: 'موجودی کیف پول برای این درخواست کافی نیست.',
  PROJECT_BUDGET_EXCEEDED: 'این درخواست از سقف بودجهٔ ماهانهٔ پروژه عبور می‌کند.',
  ORG_BUDGET_EXCEEDED: 'این درخواست از سقف بودجهٔ ماهانهٔ سازمان عبور می‌کند.',
  IDEMPOTENCY_CONFLICT: 'این شناسه از قبل برای درخواست دیگری با همین کلید ثبت شده است.',
}

const receiptAlerts: Record<AlertKind, string> = {
  threshold_80: '۸۰٪ بودجهٔ پروژه',
  threshold_100: '۱۰۰٪ بودجهٔ پروژه',
  project_budget: 'عبور از سقف پروژه',
  org_budget: 'عبور از سقف سازمان',
  suspension: 'تعلیق به‌دلیل اتمام اعتبار',
}

interface Scenario {
  label: string
  key?: string
  model?: string
  input?: number
  output?: number
  latency?: number
  status?: SimulationInput['providerStatus']
  loseResponse?: boolean
}

const scenarios = {
  success: { label: 'درخواست موفق' },
  reference: { label: 'مثال آوند · ۱٬۵۰۰ و ۲۵۰ توکن', key: 'tz_sample_support', model: 'gpt-demo-mini', input: 1500, output: 250, latency: 240 },
  provider429: { label: 'محدودیت مدل · ۴۲۹', latency: 250, status: 429 },
  provider500: { label: 'خطای مدل · ۵۰۰', latency: 1800, status: 500 },
  revoked: { label: 'کلید باطل‌شده', key: 'tz_sample_revoked' },
  expired: { label: 'کلید منقضی', key: 'tz_sample_expired' },
  project: { label: 'پروژهٔ غیرفعال', key: 'tz_sample_inactive' },
  model: { label: 'مدل غیرفعال', model: 'legacy-demo' },
  budget: { label: 'عبور از بودجهٔ پروژه', key: 'tz_sample_support', input: 10000, output: 250 },
  credit: { label: 'موجودی ناکافی', key: 'tz_sample_equal', input: 12000, output: 600 },
  rateLimit: { label: 'سقف نرخ کلید · چهار بار در یک دقیقه', key: 'tz_sample_second', input: 10, output: 0 },
  interrupted: { label: 'قطع پاسخ پس از ثبت', loseResponse: true },
} satisfies Record<string, Scenario>

function Receipt({ result, state, sampleKey }: { result: SimulationResult; state: DemoSnapshot; sampleKey: string | null }) {
  if (result.kind === 'rejected') {
    const key = state.keys.find(item => item.id === sampleKey)
    const project = state.projects.find(item => item.id === key?.projectId)
    const wallet = result.code === 'INSUFFICIENT_CREDIT' || result.code === 'ORG_INACTIVE'
    const budget = result.code === 'PROJECT_BUDGET_EXCEEDED' || result.code === 'ORG_BUDGET_EXCEEDED'
    return (
      <div className="notice notice-error" role="status">
        <strong>درخواست رد شد</strong>
        <p>{errors[result.code]}</p>
        <p><bdi dir="ltr">{result.code}</bdi></p>
        <p>شناسهٔ درخواست <bdi dir="ltr">{result.requestId}</bdi></p>
        {result.replayed && <p>پاسخ ثبت‌شدهٔ همین شناسه بازیابی شد.</p>}
        {wallet && <Button variant="outline" asChild><Link to={'/dashboard/wallet' + (project ? `?org=${encodeURIComponent(project.orgId)}` : '')}>بررسی کیف پول</Link></Button>}
        {budget && <Button variant="outline" asChild><Link to="/dashboard/organizations">بررسی بودجه</Link></Button>}
      </div>
    )
  }

  const { log } = result
  const project = state.projects.find(item => item.id === log.projectId)

  return (
    <div className="receipt-content">
      <div className="receipt-summary" role="status">
        <div><Badge active={result.kind === 'charged'}>{result.kind === 'charged' ? 'پردازش موفق' : 'خطای مدل'} <bdi>{n(log.status)}</bdi></Badge>
          {result.replayed && <span className="pill">بازیابی رسید قبلی</span>}
        </div>
        <span>برداشت نهایی</span><strong>{money(log.charged, true)} <small>تومان</small></strong>
      </div>
      <dl className="request-details">
        <div><dt>شناسهٔ درخواست</dt><dd><bdi dir="ltr">{result.requestId}</bdi></dd></div>
        <div><dt>شناسهٔ لاگ</dt><dd><bdi dir="ltr">{log.id}</bdi></dd></div>
        <div><dt>توکن ورودی</dt><dd>{n(log.input)}</dd></div>
        <div><dt>توکن خروجی</dt><dd>{n(log.output)}</dd></div>
        <div><dt>تعرفهٔ ورودی / ۱٬۰۰۰ توکن</dt><dd>{rate(log.inputRate)} تومان</dd></div>
        <div><dt>تعرفهٔ خروجی / ۱٬۰۰۰ توکن</dt><dd>{rate(log.outputRate)} تومان</dd></div>
        <div><dt>زمان پاسخ</dt><dd>{n(log.latency)} میلی‌ثانیه</dd></div>
        <div><dt>هزینهٔ محاسبه‌شده</dt><dd>{rate(log.calculated)} تومان</dd></div>
        <div><dt>کیف پول قبل از درخواست</dt><dd>{money(result.walletBefore, true)} تومان</dd></div>
        <div><dt>کیف پول پس از درخواست</dt><dd>{money(result.walletAfter, true)} تومان</dd></div>
        <div><dt>ماندهٔ بودجهٔ پروژه</dt><dd>{money(result.projectRemaining, true)} تومان</dd></div>
        {project && !result.replayed && <div><dt>درصد مصرف بودجهٔ پروژه</dt><dd>{n(pct(project.budget - result.projectRemaining, project.budget))}٪</dd></div>}
        {result.alertKinds.length > 0 && <div><dt>هشدار جدید</dt><dd>{result.alertKinds.map(kind => receiptAlerts[kind]).join('، ')}</dd></div>}
      </dl>
      <div className="inline-actions">
        <Button variant="outline" asChild><Link to={'/dashboard/monitoring?tab=history&period=all&request=' + encodeURIComponent(result.requestId)}>مشاهده در تاریخچه</Link></Button>
      </div>
    </div>
  )
}

export function SimulatorPage({ api, state, refresh }: Props) {
  const samples = state.keys.filter(key => sampleSecret(key.prefix) !== null)
  const defaultKey = samples.find(key => key.prefix === 'tz_sample_product')?.id ?? samples[0]?.id ?? ''
  const defaultModel = state.models.find(model => model.code === 'gpt-demo-mini' && !model.deprecated)?.id
    ?? state.models.find(model => !model.deprecated)?.id ?? ''
  const [scenario, setScenario] = useState<keyof typeof scenarios>('success')
  const [keyKind, setKeyKind] = useState<SimulationInput['key']['kind']>(defaultKey ? 'sample' : 'raw')
  const [sampleKey, setSampleKey] = useState(defaultKey)
  const [rawKey, setRawKey] = useState('')
  const [params] = useSearchParams()
  const requestedModel = state.models.find(item => item.id === params.get('model') && !item.deprecated)?.id
  const [modelId, setModelId] = useState(requestedModel ?? defaultModel)
  const [input, setInput] = useState('2400')
  const [output, setOutput] = useState('600')
  const [latency, setLatency] = useState('420')
  const [providerStatus, setProviderStatus] = useState<SimulationInput['providerStatus']>(200)
  const [loseResponse, setLoseResponse] = useState(false)
  const [busy, setBusy] = useState(false)
  const inFlight = useRef(false)
  const [pending, setPending] = useState<SimulationInput | null>(null)
  const [result, setResult] = useState<SimulationResult | null>(null)
  const [resultKey, setResultKey] = useState<string | null>(null)
  const [error, setError] = useState('')

  const fixture = samples.find(key => key.id === sampleKey)
  const model = state.models.find(item => item.id === modelId)
  const parsedInput = parseAmount(input, 0, 1_000_000)
  const parsedOutput = parseAmount(output, 0, 1_000_000)
  const parsedLatency = parseAmount(latency, 0, 120_000)
  const keyValue = keyKind === 'sample' ? sampleKey : rawKey.trim()
  const estimate = model && parsedInput !== null && parsedOutput !== null && providerStatus === 200
    ? costs(parsedInput, parsedOutput, model.inputRate, model.outputRate) : null

  function loadScenario(name: keyof typeof scenarios) {
    const selected: Scenario = scenarios[name]
    setScenario(name)
    setKeyKind(samples.length ? 'sample' : 'raw')
    setSampleKey(selected.key ? samples.find(key => key.prefix === selected.key)?.id ?? '' : defaultKey)
    setRawKey('')
    setModelId(selected.model ? state.models.find(model => model.code === selected.model)?.id ?? '' : defaultModel)
    setInput(String(selected.input ?? 2400))
    setOutput(String(selected.output ?? 600))
    setLatency(String(selected.latency ?? 420))
    setProviderStatus(selected.status ?? 200)
    setLoseResponse(selected.loseResponse ?? false)
    setError('')
    setResult(null)
  }

  async function send(request: SimulationInput, interrupt: boolean) {
    if (inFlight.current) return
    inFlight.current = true
    setBusy(true)
    setError('')
    setResult(null)
    try {
      const nextResult = await api.simulate(request, interrupt)
      setResult(nextResult)
      setResultKey(request.key.kind === 'sample' ? request.key.value : null)
      setPending(null)
      if (nextResult.kind !== 'rejected') setRawKey('')
    } catch (cause) {
      if (cause instanceof ApiRequestError && cause.code === 'RESPONSE_LOST') {
        setPending(request)
        setLoseResponse(false)
        setRawKey('')
      } else {
        setError('اجرای درخواست انجام نشد. دوباره تلاش کنید.')
      }
    } finally {
      try {
        await refresh()
      } catch {
        setError(message => message || 'اطلاعات داشبورد تازه نشد. برای دیدن وضعیت جدید صفحه را دوباره باز کنید.')
      }
      inFlight.current = false
      setBusy(false)
    }
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (busy || pending) return
    if (parsedInput === null || parsedOutput === null || parsedLatency === null) {
      setError('هر فیلد باید عدد صحیح باشد. سقف هر نوع توکن یک میلیون و سقف زمان پاسخ ۱۲۰٬۰۰۰ میلی‌ثانیه است.')
      return
    }
    if (!keyValue || !model || (keyKind === 'sample' && !fixture)) {
      setError('کلید و مدل را مشخص کنید.')
      return
    }
    if (!globalThis.crypto?.randomUUID) {
      setError('برای ساخت شناسهٔ امن، دمو را روی localhost یا اتصال HTTPS باز کنید.')
      return
    }
    void send({
      requestId: crypto.randomUUID(), key: { kind: keyKind, value: keyValue, prefix: fixture?.prefix },
      modelId, modelCode: model.code, input: parsedInput, output: parsedOutput, latency: parsedLatency, providerStatus,
    }, loseResponse)
  }

  return (
    <>
      <Heading title="شبیه‌ساز درخواست" description="مصرف، سهمیه و رسید یک درخواست آزمایشی را بررسی کنید.">
        <span className="environment-label"><span aria-hidden /> اجرای آزمایشی</span>
      </Heading>
      <div className="playground-grid">
        <section className="playground-panel" aria-labelledby="simulator-input">
          <div className="panel-head"><div className="section-title"><FlaskConical size={20} aria-hidden /><h2 id="simulator-input">ورودی درخواست</h2></div></div>
          <form onSubmit={submit} noValidate>
            <fieldset className="playground-fields" disabled={busy || pending !== null}>
              <legend className="sr-only">پیکربندی درخواست آزمایشی</legend>
              <div className="scenario-bar">
                <label className="field"><span>سناریوی آماده</span>
                  <select value={scenario} onChange={event => loadScenario(event.target.value as keyof typeof scenarios)}>
                    {Object.entries(scenarios).map(([name, value]) => <option key={name} value={name}>{value.label}</option>)}
                  </select>
                </label>
              </div>
              <div className="form-section">
                <h3>مدل و دسترسی</h3>
                <div className="form-grid">
                  <label className="field"><span>مدل</span>
                    <select value={modelId} onChange={event => setModelId(event.target.value)}>
                      {!model && <option value="">مدل را انتخاب کنید</option>}
                      {state.models.filter(item => !item.deprecated || item.id === modelId).map(item => <option key={item.id} value={item.id} disabled={item.deprecated}>{item.name}{item.deprecated ? ' · غیرفعال' : ''}</option>)}
                    </select>
                  </label>
                  <label className="field"><span>نوع کلید</span>
                    <select value={keyKind} onChange={event => setKeyKind(event.target.value as SimulationInput['key']['kind'])}>
                      <option value="sample" disabled={samples.length === 0}>کلید نمونه</option><option value="raw">کلید صادرشده</option>
                    </select>
                  </label>
                  {keyKind === 'sample' ? (
                    <label className="field field-wide"><span>کلید نمونه</span>
                      <select value={sampleKey} onChange={event => setSampleKey(event.target.value)}>
                        {!samples.some(key => key.id === sampleKey) && <option value={sampleKey}>کلید نمونه در دسترس نیست</option>}
                        {samples.map(key => <option key={key.id} value={key.id}>{key.name} · {state.projects.find(project => project.id === key.projectId)?.name}</option>)}
                      </select>
                    </label>
                  ) : (
                    <label className="field field-wide"><span>مقدار کلید صادرشده</span>
                      <input className="technical" dir="ltr" type="password" autoComplete="off" spellCheck={false} required value={rawKey} onChange={event => setRawKey(event.target.value)} />
                    </label>
                  )}
                </div>
              </div>
              <div className="form-section">
                <h3>مصرف و پاسخ مدل</h3>
                <div className="form-grid">
                  <label className="field"><span>توکن ورودی</span>
                    <input inputMode="numeric" dir="ltr" required value={input} onChange={event => setInput(event.target.value)} />
                  </label>
                  <label className="field"><span>توکن خروجی</span>
                    <input inputMode="numeric" dir="ltr" required value={output} onChange={event => setOutput(event.target.value)} />
                  </label>
                  <label className="field"><span>زمان پاسخ (میلی‌ثانیه)</span>
                    <input inputMode="numeric" dir="ltr" required value={latency} onChange={event => setLatency(event.target.value)} />
                  </label>
                  <label className="field"><span>پاسخ مدل</span>
                    <select value={providerStatus} onChange={event => setProviderStatus(Number(event.target.value) as SimulationInput['providerStatus'])}>
                      <option value={200}>۲۰۰ · موفق</option><option value={429}>۴۲۹ · محدودیت نرخ مدل</option><option value={500}>۵۰۰ · خطای مدل</option>
                    </select>
                  </label>
                </div>
                <label className="checkbox-row">
                  <input type="checkbox" checked={loseResponse} onChange={event => setLoseResponse(event.target.checked)} />
                  شبیه‌سازی قطع پاسخ پس از ثبت
                </label>
              </div>
            </fieldset>
            <div className="playground-submit">
              {model && <div className="estimate-summary">
                {estimate && <div><span>برداشت برآوردی در صورت پذیرش</span><strong>{money(estimate.charged, true)} <small>تومان</small></strong></div>}
                <p>ورودی {rate(model.inputRate)} · خروجی {rate(model.outputRate)} تومان / ۱٬۰۰۰ توکن</p>
              </div>}
              <Button type="submit" disabled={busy || pending !== null}><Activity size={17} aria-hidden />{busy ? 'در حال بررسی…' : 'اجرای درخواست جدید'}</Button>
            </div>
          </form>
        </section>
        <section className="playground-panel playground-result" aria-labelledby="simulator-receipt" aria-busy={busy}>
          <div className="panel-head"><div className="section-title"><ReceiptText size={20} aria-hidden /><h2 id="simulator-receipt">رسید درخواست</h2></div></div>
          <div className="playground-result-body">
          {error && <p className="notice notice-error" role="alert">{error}</p>}
          {pending && (
            <div className="notice">
              <p role="status">پاسخ دریافت نشد. درخواست را با همان شناسه دوباره بفرستید تا رسید بازیابی شود.</p>
              <p><bdi dir="ltr">{pending.requestId}</bdi></p>
              <div className="inline-actions">
                <Button disabled={busy} onClick={() => { void send(pending, false) }}><RotateCcw size={17} aria-hidden />ارسال دوباره با همان شناسه</Button>
              </div>
            </div>
          )}
          {result ? <Receipt result={result} state={state} sampleKey={resultKey} /> : !pending && !error && <EmptyState>{busy ? 'در حال دریافت رسید…' : 'مدل و کلید را انتخاب کنید و درخواست آزمایشی را اجرا کنید تا رسید اینجا نمایش داده شود.'}</EmptyState>}
          </div>
        </section>
      </div>
    </>
  )
}
