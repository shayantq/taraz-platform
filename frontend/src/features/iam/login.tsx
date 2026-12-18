import type { ReactNode } from 'react'
import { CheckCircle2, ChevronLeft, Eye, EyeOff, FolderKanban, KeyRound, LoaderCircle, ReceiptText, ShieldCheck } from 'lucide-react'
import { useState } from 'react'
import type { FormEvent } from 'react'
import type { SignInInput } from '@/api/contract'
import { ApiRequestError } from '@/api/http'
import { Brand } from '@/shared/ui/brand'
import { Button } from '@/shared/ui/button'

function LoginPreview() {
  return (
    <aside className="login-preview" aria-label="پیش‌نمایش صورت‌حساب مصرف">
      <div className="preview-content">
        <h2>مدیریت مصرف و اعتبار API</h2>
        <p>درخواست، سهمیه و هزینهٔ هر پروژه در یک کنسول.</p>
        <div className="preview-console">
          <div className="preview-console-head">
            <span><ReceiptText size={18} aria-hidden /> نمونهٔ رسید آزمایشی</span>
            <span className="status-badge status-success">ثبت‌شده</span>
          </div>
          <div className="preview-model">
            <span className="row-symbol"><FolderKanban size={20} aria-hidden /></span>
            <div><strong><bdi dir="ltr">gpt-demo-mini</bdi></strong><small>پروژهٔ آوند</small></div>
          </div>
          <dl className="preview-metering">
            <div><dt>توکن ورودی</dt><dd>۱٬۵۰۰</dd><small>تعرفهٔ ۱۰۰ تومان / ۱٬۰۰۰</small></div>
            <div><dt>توکن خروجی</dt><dd>۲۵۰</dd><small>تعرفهٔ ۴۰۰ تومان / ۱٬۰۰۰</small></div>
          </dl>
          <div className="preview-balance">
            <div><span>برداشت از کیف پول</span><strong>۲۵۰ <small>تومان</small></strong></div>
            <div><span>مانده پس از برداشت</span><strong>۴٬۷۵۰ <small>تومان</small></strong></div>
          </div>
          <div className="preview-console-foot"><CheckCircle2 size={16} aria-hidden /> هزینهٔ ثبت‌شده در دفتر اعتبار</div>
        </div>
        <div className="preview-flow" aria-label="مسیر پردازش درخواست">
          <div><KeyRound size={18} aria-hidden /> کلید پروژه</div>
          <ChevronLeft size={16} aria-hidden />
          <div><ShieldCheck size={18} aria-hidden /> کنترل سهمیه</div>
          <ChevronLeft size={16} aria-hidden />
          <div><ReceiptText size={18} aria-hidden /> ثبت هزینه</div>
        </div>
      </div>
    </aside>
  )
}

export function LoginPage({ onSignIn, appearance }: { onSignIn: (input: SignInInput) => Promise<void>; appearance: ReactNode }) {
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [visible, setVisible] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (busy) return
    setBusy(true)
    setError('')
    try {
      await onSignIn({ email, password })
    } catch (problem) {
      setError(problem instanceof ApiRequestError ? problem.message : 'ورود انجام نشد. دوباره تلاش کنید.')
    } finally {
      setBusy(false)
    }
  }

  return (
    <main className="login-page">
      <section className="login-main" aria-labelledby="login-heading">
        <div className="login-top"><Brand />{appearance}</div>
        <div className="login-body">
          <h1 id="login-heading">ورود به پنل</h1>
          <p className="login-description">برای مدیریت پروژه‌ها و مصرف مدل‌ها وارد حساب خود شوید.</p>
          <form className="login-form" onSubmit={submit} aria-describedby={error ? 'login-error' : undefined}>
            <label htmlFor="email">ایمیل</label>
            <input id="email" dir="ltr" name="email" type="email" autoComplete="username" value={email} placeholder="name@example.com" required
              onChange={event => { setEmail(event.target.value); setError('') }} />
            <label htmlFor="password">رمز عبور</label>
            <div className="password-field">
              <input id="password" dir="ltr" name="password" type={visible ? 'text' : 'password'} autoComplete="current-password"
                value={password} required onChange={event => { setPassword(event.target.value); setError('') }} />
              <Button variant="ghost" size="icon" aria-label={visible ? 'پنهان‌کردن رمز' : 'نمایش رمز'}
                aria-pressed={visible} onClick={() => setVisible(!visible)}>
                {visible ? <EyeOff size={18} aria-hidden /> : <Eye size={18} aria-hidden />}
              </Button>
            </div>
            {error && <p className="form-error" id="login-error" role="alert">{error}</p>}
            <Button type="submit" disabled={busy} className="signin-button">
              {busy && <LoaderCircle size={17} className="spinner" aria-hidden />}
              {busy ? 'در حال ورود…' : 'ورود به داشبورد'}
            </Button>
          </form>
          <div className="demo-access">
            <div><strong>حساب آزمایشی</strong><small>رمز محلی دمو را از فایل راه‌اندازی بردارید.</small></div>
            <Button className="demo-fill" variant="outline" type="button" disabled={busy}
              onClick={() => { setEmail('demo@taraz.test'); setError('') }}>درج ایمیل</Button>
          </div>
        </div>
        <p className="login-footer"><ShieldCheck size={16} aria-hidden /> محیط آزمایشی با دادهٔ نمونه</p>
      </section>
      <LoginPreview />
    </main>
  )
}
