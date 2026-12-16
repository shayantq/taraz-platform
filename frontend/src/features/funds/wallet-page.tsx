import { Plus, Wallet } from 'lucide-react'
import { useRef, useState } from 'react'
import type { FormEvent } from 'react'
import { useSearchParams } from 'react-router-dom'
import { MAIN_ORG } from '@/api/seed'
import { date, monthKey, n, parseAmount, time } from '@/lib/format'
import { Button } from '@/shared/ui/button'
import { Badge, Currency, Heading, Notice, Table, dataText, moneyMax, orderedOrganizations, orgStatusLabels, scopeChange, useWriteAction } from '@/shared/ui/management'
import type { ManagementProps } from '@/shared/ui/management'

type LedgerFilter = 'all' | 'top_up' | 'deduction'
const ledgerPageSize = 12

export function WalletPage({ api, state, refresh }: ManagementProps<'topUp'>) {
  const [params, setParams] = useSearchParams()
  const [filter, setFilter] = useState<LedgerFilter>('all')
  const [page, setPage] = useState(1)
  const operation = useRef<{ signature: string; id: string } | null>(null)
  const action = useWriteAction(refresh)
  const organizations = orderedOrganizations(state.organizations)
  const org = state.organizations.find(item => item.id === (params.get('org') ?? MAIN_ORG)) ?? state.organizations[0]
  const entries = state.ledger.filter(entry => entry.orgId === org?.id).reverse()
    .sort((first, second) => second.createdAt.localeCompare(first.createdAt))
  const filtered = filter === 'all' ? entries : entries.filter(entry =>
    entry.kind === filter && entry.type !== 'Refund' && entry.type !== 'ManualAdjustment')
  const pageCount = Math.max(1, Math.ceil(filtered.length / ledgerPageSize))
  const currentPage = Math.min(page, pageCount)
  const shownEntries = filtered.slice((currentPage - 1) * ledgerPageSize, currentPage * ledgerPageSize)
  const month = monthKey()
  let monthlyAdded = 0n
  let monthlyDeducted = 0n
  for (const entry of entries) {
    if (monthKey(entry.createdAt) !== month) continue
    if (entry.type === 'Refund' || entry.type === 'ManualAdjustment') continue
    if (entry.kind === 'top_up') monthlyAdded += BigInt(entry.amount)
    else monthlyDeducted += BigInt(entry.amount)
  }

  function topUp(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!org || org.status === 'closed') return
    const form = event.currentTarget
    const fields = new FormData(form)
    const amount = parseAmount(dataText(fields, 'amount'), 2, moneyMax)
    const note = dataText(fields, 'note')
    if (amount === null || amount <= 0) {
      action.fail('مبلغ شارژ باید مثبت و دارای حداکثر دو رقم اعشار باشد.')
      return
    }
    const signature = JSON.stringify([org.id, amount, note])
    void action.run(async () => {
      if (operation.current?.signature !== signature) operation.current = { signature, id: crypto.randomUUID() }
      await api.topUp(org.id, amount, note, operation.current.id)
      operation.current = null
      setPage(1)
      setFilter('all')
      form.reset()
    }, 'شارژ کیف پول ثبت شد.', 'نتیجهٔ شارژ نامعلوم است. با همین مبلغ و توضیح دوباره ارسال کنید تا ثبت قبلی بررسی شود.')
  }

  return <>
    <Heading title="کیف پول و دفتر گردش" description="اعتبار سازمان را شارژ کنید و ریز شارژها و برداشت‌های مصرف را ببینید.">
      {org && <label className="field"><span>سازمان کیف پول</span><select value={org.id} disabled={action.busy} onChange={event => {
        scopeChange(setParams, 'org', event.target.value)
        setPage(1)
        action.clear()
      }}>
        {organizations.map(({ org: item, depth }) => <option key={item.id} value={item.id}>{'↳ '.repeat(depth)}{item.name}</option>)}
      </select></label>}
    </Heading>
    {!org ? <p className="panel empty-state">برای مشاهدهٔ کیف پول، ابتدا یک سازمان ایجاد کنید.</p> : <>
      <div className="module-grid">
        <section className="panel module-card">
          <div className="panel-head"><div><h2>ماندهٔ کیف پول</h2><p>{org.name}</p></div><Wallet size={21} aria-hidden /></div>
          <div className="stat-value"><Currency value={org.wallet} /></div>
          <dl className="request-details">
            <div><dt>شارژ ماه جاری</dt><dd><Currency value={monthlyAdded} /></dd></div>
            <div><dt>برداشت ماه جاری</dt><dd><Currency value={monthlyDeducted} /></dd></div>
            <div><dt>وضعیت سازمان</dt><dd><Badge active={org.status === 'active'}>{orgStatusLabels[org.status]}</Badge></dd></div>
          </dl>
        </section>
        <section className="panel module-card">
          <div className="panel-head"><div><h2>شارژ آزمایشی</h2><p>مبلغ به کیف پول همین سازمان اضافه می‌شود.</p></div><Plus size={21} aria-hidden /></div>
          {org.status === 'closed' ? <p className="empty-state">سازمان بسته است و شارژ کیف پول در دسترس نیست.</p> :
            <form key={org.id} className="form-grid" aria-busy={action.busy} onSubmit={topUp}>
              <label className="field"><span>مبلغ شارژ (تومان)</span><input name="amount" inputMode="decimal" dir="ltr" required disabled={action.busy} /></label>
              <label className="field"><span>توضیح (اختیاری)</span><input name="note" maxLength={320} disabled={action.busy} /></label>
              <Notice value={action.notice} />
              <div className="inline-actions"><Button type="submit" disabled={action.busy}>{action.busy ? 'در حال ثبت…' : 'ثبت شارژ آزمایشی'}</Button></div>
            </form>}
        </section>
      </div>
      <section className="panel module-card">
        <div className="panel-head"><div><h2>دفتر گردش اعتبار</h2><p>مانده پس از هر رویداد</p></div><Wallet size={21} aria-hidden /></div>
        <div className="inline-actions">
          <label className="field"><span>نوع رویداد مالی</span><select value={filter} onChange={event => { setFilter(event.target.value as LedgerFilter); setPage(1) }}>
            <option value="all">همهٔ رویدادها</option><option value="top_up">شارژ کیف پول</option><option value="deduction">برداشت مصرف</option>
          </select></label>
        </div>
        {shownEntries.length === 0 ? <p className="empty-state">تراکنشی برای نمایش وجود ندارد.</p> :
          <Table label="جدول گردش اعتبار" headers={['نوع رویداد', 'مبلغ', 'ماندهٔ پس از رویداد', 'توضیح', 'زمان ثبت']}>
            {shownEntries.map(entry => <tr key={entry.id}>
              <td><Badge active={entry.kind === 'top_up'}>{entry.type === 'Refund' ? 'برگشت اعتبار'
                : entry.type === 'ManualAdjustment' ? 'اصلاح دستی' : entry.kind === 'top_up' ? 'شارژ' : 'برداشت'}</Badge></td>
              <td><Currency value={entry.amount} /></td>
              <td><Currency value={entry.balance} /></td>
              <td>{entry.note || '—'}{entry.logId && <small><bdi dir="ltr">{entry.logId}</bdi></small>}</td>
              <td>{date(entry.createdAt)}<small>{time(entry.createdAt)}</small></td>
            </tr>)}
          </Table>}
        {pageCount > 1 && <div className="inline-actions" aria-label="صفحه‌بندی دفتر گردش">
          <Button variant="outline" disabled={currentPage === 1} onClick={() => setPage(currentPage - 1)}>قبلی</Button>
          <span className="module-note" role="status">صفحهٔ {n(currentPage)} از {n(pageCount)}</span>
          <Button variant="outline" disabled={currentPage === pageCount} onClick={() => setPage(currentPage + 1)}>بعدی</Button>
        </div>}
      </section>
    </>}
  </>
}
