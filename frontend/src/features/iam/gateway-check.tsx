import { useState, type FormEvent } from 'react'
import type { OperatorSession } from '@/api/contract'
import type { KeyScope } from '@/api/types'
import { ApiRequestError, platformApi } from '@/api/http'
import { Button } from '@/shared/ui/button'
import { Heading } from '@/shared/ui/management'

export default function GatewayCheckPage({ session }: { session: OperatorSession }) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [result, setResult] = useState<Awaited<ReturnType<typeof platformApi.checkGateway>> | null>(null)

  async function check(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = event.currentTarget
    const data = new FormData(form)
    const secret = String(data.get('secret') ?? '')
    const scope = String(data.get('scope')) as KeyScope
    form.reset()
    setBusy(true)
    setError('')
    setResult(null)
    try { setResult(await platformApi.checkGateway(session.scope?.orgId ?? '', secret, scope)) }
    catch (cause) { setError(cause instanceof ApiRequestError ? cause.message : 'آزمون دسترسی انجام نشد.') }
    finally { setBusy(false) }
  }

  return <>
    <Heading title="بررسی دسترسی Gateway" description="اعتبار کلید، پروژه، اشتراک و مجوز عملیات را بدون ثبت مصرف یا تماس با ارائه‌دهنده بررسی کنید." />
    <section className="module-card">
      <form className="form-grid" onSubmit={event => { void check(event) }}>
        <label className="field field-wide"><span>کلید API</span><input name="secret" type="password" dir="ltr" autoComplete="off" required maxLength={256} /></label>
        <label className="field"><span>مجوز عملیات</span><select name="scope"><option value="gateway:invoke">gateway:invoke</option><option value="models:read">models:read</option></select></label>
        <Button type="submit" disabled={busy}>{busy ? 'در حال بررسی…' : 'بررسی دسترسی'}</Button>
      </form>
      {error && <p className="notice notice-error" role="alert">{error}</p>}
      {result && <p className="notice" role="status">کلید مجاز است. پروژه {result.projectId}، حداکثر {result.rateLimitPerMin} درخواست در دقیقه.</p>}
    </section>
  </>
}
