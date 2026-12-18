import { ArrowDownLeft, ArrowUpRight, Plus, ReceiptText, Wallet } from 'lucide-react'
import { useRef, useState } from 'react'
import type { FormEvent } from 'react'
import { useSearchParams } from 'react-router-dom'
import { MAIN_ORG } from '@/api/seed'
import { date, monthKey, monthLabel, n, parseAmount, time } from '@/lib/format'
import { Button } from '@/shared/ui/button'
import { Badge, Currency, EmptyState, Heading, Identity, Notice, Table, dataText, moneyMax, orderedOrganizations, orgStatusLabels, scopeChange, useWriteAction } from '@/shared/ui/management'
import type { ManagementProps } from '@/shared/ui/management'
import { isOperator } from '@/api/permissions'

type LedgerFilter = 'all' | 'top_up' | 'deduction'
const ledgerPageSize = 12

export function WalletPage({ api, state, refresh, session }: ManagementProps<'topUp'>) {
  const operator = isOperator(session)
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
    <Heading title="کیف پول و دفتر گردش" description={operator ? 'اعتبار سازمان را شارژ کنید و ریز شارژها و برداشت‌های مصرف را ببینید.' : 'مانده و رویدادهای مالی سازمان فعال را مرور کنید.'}>
      {org && <label className="field"><span>سازمان کیف پول</span><select value={org.id} disabled={action.busy} onChange={event => {
        scopeChange(setParams, 'org', event.target.value)
        setPage(1)
        action.clear()
      }}>
        {organizations.map(({ org: item, depth }) => <option key={item.id} value={item.id}>{'↳ '.repeat(depth)}{item.name}</option>)}
      </select></label>}
    </Heading>
    {!org ? <div className="panel"><EmptyState>برای مشاهدهٔ کیف پول، ابتدا یک سازمان ایجاد کنید.</EmptyState></div> : <>
      <section className="wallet-overview" aria-label="اعتبار و شارژ">
        <div className="wallet-summary" style={operator ? undefined : { gridColumn: '1 / -1' }}>
          <div className="panel-head"><div><h2>ماندهٔ کیف پول</h2><p>{org.name}</p></div><Wallet size={22} aria-hidden /></div>
          <div className="wallet-balance"><Currency value={org.wallet} /></div>
          <div className="wallet-state"><Badge tone={org.status === 'active' ? 'success' : org.status === 'suspended' ? 'warning' : 'neutral'}>{orgStatusLabels[org.status]}</Badge><span>{monthLabel(month)} · میلادی</span></div>
          <dl className="wallet-month">
            <div><dt><ArrowDownLeft size={17} aria-hidden /> شارژ ماه جاری</dt><dd className="credit-amount"><Currency value={monthlyAdded} /></dd></div>
            <div><dt><ArrowUpRight size={17} aria-hidden /> برداشت ماه جاری</dt><dd><Currency value={monthlyDeducted} /></dd></div>
          </dl>
        </div>
        {operator && <div className="wallet-topup">
          <div className="panel-head"><div><h2>شارژ آزمایشی</h2><p>افزایش موجودی کیف پول {org.name}</p></div></div>
          {org.status === 'closed' ? <EmptyState>سازمان بسته است و شارژ کیف پول در دسترس نیست.</EmptyState> :
            <form key={org.id} className="form-grid wallet-form" aria-busy={action.busy} onSubmit={topUp}>
              <label className="field"><span>مبلغ شارژ (تومان)</span><input name="amount" inputMode="decimal" dir="ltr" placeholder="0.00" required disabled={action.busy} /></label>
              <label className="field"><span>توضیح (اختیاری)</span><input name="note" maxLength={320} disabled={action.busy} /></label>
              <Notice value={action.notice} />
              <Button type="submit" disabled={action.busy}><Plus size={18} aria-hidden />{action.busy ? 'در حال ثبت…' : 'ثبت شارژ آزمایشی'}</Button>
            </form>}
        </div>}
      </section>
      <section className="module-card">
        <div className="panel-head"><div><h2>دفتر گردش اعتبار</h2><p>ماندهٔ ثبت‌شده پس از هر رویداد مالی</p></div><ReceiptText size={20} aria-hidden /></div>
        <div className="table-toolbar">
          <label className="field toolbar-field"><span>نوع رویداد مالی</span><select value={filter} onChange={event => { setFilter(event.target.value as LedgerFilter); setPage(1) }}>
            <option value="all">همهٔ رویدادها</option><option value="top_up">شارژ کیف پول</option><option value="deduction">برداشت مصرف</option>
          </select></label>
          <span className="result-count" aria-live="polite">{n(filtered.length)} رویداد</span>
        </div>
        {shownEntries.length === 0 ? <EmptyState>تراکنشی برای نمایش وجود ندارد.</EmptyState> :
          <Table label="جدول گردش اعتبار" numericColumns={[1, 2]} headers={['نوع رویداد', 'مبلغ', 'ماندهٔ پس از رویداد', 'توضیح', 'زمان ثبت']}>
            {shownEntries.map(entry => {
              const ordinaryTopUp = entry.kind === 'top_up' && entry.type !== 'Refund' && entry.type !== 'ManualAdjustment'
              const transactionLabel = entry.type === 'Refund' ? 'برگشت اعتبار'
                : entry.type === 'ManualAdjustment' ? 'اصلاح دستی' : entry.kind === 'top_up' ? 'شارژ' : 'برداشت'
              return <tr key={entry.id}>
                <td><Identity icon={entry.type === 'Refund' || entry.type === 'ManualAdjustment' ? <ReceiptText size={17} /> : ordinaryTopUp ? <ArrowDownLeft size={17} /> : <ArrowUpRight size={17} />} title={transactionLabel} /></td>
                <td className={'numeric-cell' + (ordinaryTopUp ? ' credit-amount' : '')}><strong><Currency value={entry.amount} /></strong></td>
                <td className="numeric-cell"><Currency value={entry.balance} /></td>
                <td>{entry.note || '—'}{entry.logId && <small><bdi dir="ltr">{entry.logId}</bdi></small>}</td>
                <td>{date(entry.createdAt)}<small>{time(entry.createdAt)}</small></td>
              </tr>
            })}
          </Table>}
        <div className="table-footer" aria-label="صفحه‌بندی دفتر گردش">
          <span role="status">{n(shownEntries.length)} از {n(filtered.length)} رویداد · صفحهٔ {n(currentPage)} از {n(pageCount)}</span>
          {pageCount > 1 && <div className="inline-actions"><Button variant="outline" disabled={currentPage === 1} onClick={() => setPage(currentPage - 1)}>قبلی</Button>
            <Button variant="outline" disabled={currentPage === pageCount} onClick={() => setPage(currentPage + 1)}>بعدی</Button></div>}
        </div>
      </section>
    </>}
  </>
}
