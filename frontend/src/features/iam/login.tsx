import type { ReactNode } from 'react'
import { Activity, Eye, EyeOff, KeyRound, LayoutDashboard, LoaderCircle, ShieldCheck } from 'lucide-react'
import { useState } from 'react'
import type { FormEvent } from 'react'
import type { SignInInput } from '@/api/contract'
import { ApiRequestError } from '@/api/http'
import { Brand } from '@/shared/ui/brand'
import { Button } from '@/shared/ui/button'

const chartBars = [24, 38, 32, 53, 38, 65, 46, 75, 61, 89, 72, 81, 97, 82]

function LoginPreview() {
  return (
    <aside className="login-preview" aria-label="نمونهٔ گزارش مصرف">
      <div className="preview-content">
        <span className="preview-feature"><Activity size={18} aria-hidden /> پایش مصرف و سهمیه</span>
        <h2>مصرف مدل‌ها را<br />از یک پنل مدیریت کن.</h2>
        <div className="preview-usage">
          <div className="preview-usage-header">
            <span>مصرف ماهانهٔ پروژه</span>
            <span dir="ltr">۷ روز اخیر</span>
          </div>
          <div className="preview-usage-total">۸۵۰ <small>تومان</small></div>
          <div className="preview-bars" aria-hidden>
            {chartBars.map((height, index) => <span key={index} style={{ height: height + '%' }} />)}
          </div>
          <div className="preview-usage-footer"><span>بودجهٔ پروژه</span><strong>۸۵٪ مصرف‌شده</strong></div>
          <div className="preview-track" role="progressbar" aria-label="درصد مصرف بودجهٔ نمونه" aria-valuenow={85} />
        </div>
        <div className="preview-transaction">
          <span className="preview-transaction-icon"><ShieldCheck size={21} aria-hidden /></span>
          <span><strong>درخواست ثبت شد</strong><small>برداشت از کیف پول</small></span>
          <b>۲۵۰ تومان</b>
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
          <span className="login-emblem"><KeyRound size={25} aria-hidden /></span>
          <h1 id="login-heading">ورود به پنل</h1>
          <p className="login-description">برای مشاهدهٔ مصرف، بودجه و درخواست‌های API وارد شوید.</p>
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
          <button className="demo-fill" onClick={() => { setEmail('demo@taraz.test'); setError('') }}
            type="button" disabled={busy}>
            <LayoutDashboard size={19} aria-hidden />
            <span><strong>ایمیل حساب آزمایشی</strong><small>رمز محلی دمو را از فایل راه‌اندازی بردارید.</small></span>
          </button>
        </div>
        <p className="login-footer"><ShieldCheck size={16} aria-hidden /> محیط آزمایشی با دادهٔ نمونه</p>
      </section>
      <LoginPreview />
    </main>
  )
}
