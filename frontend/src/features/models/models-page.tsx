import { Cpu, FlaskConical, Pencil } from 'lucide-react'
import { useId, useRef, useState } from 'react'
import type { FormEvent, MouseEvent } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import type { Model } from '@/api/types'
import { date, fixedUnits, n, parseAmount, rate, time } from '@/lib/format'
import { Button } from '@/shared/ui/button'
import { Badge, EditorDialog, EmptyState, FormActions, Heading, Identity, Notice, SearchField, Table, ViewTabs, dataText, focusOrigin, matchesSearch, scopeChange, useWriteAction } from '@/shared/ui/management'
import type { ManagementProps } from '@/shared/ui/management'
import { isOperator } from '@/api/permissions'

const rateMax = 999_999_999_999

export function ModelsPage({ api, state, refresh, session }: ManagementProps<'updateModel'>) {
  const operator = isOperator(session)
  const [params, setParams] = useSearchParams()
  const history = params.get('view') === 'history'
  const [query, setQuery] = useState('')
  const [provider, setProvider] = useState('')
  const [availability, setAvailability] = useState('')
  const [editing, setEditing] = useState<Model | null>(null)
  const fieldId = useId()
  const origin = useRef<HTMLButtonElement | null>(null)
  const action = useWriteAction(refresh)
  const models = new Map(state.models.map(model => [model.id, model]))
  const priceChanges = state.pricing.slice().reverse().sort((first, second) => second.createdAt.localeCompare(first.createdAt))
  const providers = [...new Set(state.models.map(model => model.provider))]
  const filtered = state.models.filter(model => (!provider || model.provider === provider)
    && (!availability || model.deprecated === (availability === 'deprecated'))
    && matchesSearch(query, model.name, model.code, model.provider))

  function begin(event: MouseEvent<HTMLButtonElement>, model: Model) {
    origin.current = event.currentTarget
    action.clear()
    setEditing(model)
  }

  function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!editing) return
    const fields = new FormData(event.currentTarget)
    const inputRate = parseAmount(dataText(fields, 'input'), 4, rateMax)
    const outputRate = parseAmount(dataText(fields, 'output'), 4, rateMax)
    if (inputRate === null || outputRate === null) {
      action.fail('هر تعرفه باید نامنفی و دارای حداکثر چهار رقم اعشار باشد.')
      return
    }
    const deprecated = dataText(fields, 'status') === 'deprecated'
    if (inputRate === editing.inputRate && outputRate === editing.outputRate && deprecated === editing.deprecated) {
      action.fail('تعرفه یا وضعیت مدل را تغییر دهید.')
      return
    }
    void action.run(async () => {
      await api.updateModel(editing.id, { inputRate, outputRate, deprecated })
      setEditing(null)
    }, 'تعرفه و وضعیت مدل به‌روزرسانی شد.')
  }

  return <>
    <Heading title="مدل‌ها و تعرفه‌ها" description="مدل‌های در دسترس و هزینهٔ هر ۱٬۰۰۰ توکن را مقایسه کنید." />
    {!editing && <Notice value={action.notice} />}
    <ViewTabs label="نمای تعرفه‌ها" value={history ? 'history' : 'catalog'}
      options={[{ value: 'catalog', label: 'کاتالوگ مدل‌ها' }, { value: 'history', label: 'سابقهٔ تعرفه' }]}
      onChange={value => scopeChange(setParams, 'view', value === 'history' ? 'history' : '')} />
    {!history ? <section className="module-card catalog-panel">
      <div className="table-toolbar">
        <SearchField value={query} onChange={setQuery} label="جست‌وجوی مدل یا ارائه‌دهنده" placeholder="نام مدل یا ارائه‌دهنده…" />
        <label className="field toolbar-field"><span>ارائه‌دهنده</span><select value={provider} onChange={event => setProvider(event.target.value)}>
          <option value="">همهٔ ارائه‌دهندگان</option>
          {providers.map(name => <option key={name} value={name}>{name}</option>)}
        </select></label>
        <label className="field toolbar-field"><span>وضعیت</span><select value={availability} onChange={event => setAvailability(event.target.value)}>
          <option value="">همهٔ مدل‌ها</option><option value="active">فعال</option><option value="deprecated">منسوخ</option>
        </select></label>
        <span className="result-count" aria-live="polite">{n(filtered.length)} مدل</span>
      </div>
      {filtered.length === 0 ? <EmptyState>{state.models.length === 0 ? 'مدلی در کاتالوگ ثبت نشده است.' : 'مدلی مطابق این فیلترها پیدا نشد.'}</EmptyState> :
        <Table label="جدول تعرفهٔ مدل‌ها" numericColumns={[2, 3]} headers={['مدل', 'ارائه‌دهنده', 'ورودی / ۱٬۰۰۰', 'خروجی / ۱٬۰۰۰', 'وضعیت', 'عملیات']}>
          {filtered.map(model => <tr key={model.id}>
            <td><Identity icon={<Cpu size={18} />} title={<bdi dir="ltr">{model.name}</bdi>} secondary={model.name !== model.code ? <bdi dir="ltr">{model.code}</bdi> : undefined} /></td>
            <td><bdi dir="ltr">{model.provider}</bdi></td>
            <td className="numeric-cell"><strong><bdi>{rate(model.inputRate)}</bdi></strong><small>تومان</small></td>
            <td className="numeric-cell"><strong><bdi>{rate(model.outputRate)}</bdi></strong><small>تومان</small></td>
            <td><Badge tone={model.deprecated ? 'neutral' : 'success'}>{model.deprecated ? 'منسوخ' : 'فعال'}</Badge></td>
            <td><div className="row-actions">
              {operator && !model.deprecated && <Button variant="outline" asChild><Link to={'/dashboard/simulator?' + new URLSearchParams({ model: model.id })} aria-label={'آزمایش مدل ' + model.name}><FlaskConical size={16} aria-hidden /> آزمایش</Link></Button>}
              {operator && <Button variant="ghost" size="icon" aria-label={'ویرایش تعرفهٔ ' + model.name} title="ویرایش تعرفه" onClick={event => begin(event, model)} disabled={action.busy}>
                <Pencil size={17} aria-hidden />
              </Button>}
            </div></td>
          </tr>)}
        </Table>}
      <div className="table-footer"><span>تعرفه‌ها به تومان و با چهار رقم اعشار</span><span>{n(filtered.length)} از {n(state.models.length)} مدل</span></div>
    </section> : <section className="module-card">
      <div className="panel-head"><div><h2>سوابق تغییر تعرفه</h2><p>تعرفهٔ تازه برای درخواست‌های بعدی اعمال می‌شود. درخواست‌های قبلی نرخ ثبت‌شدهٔ خود را دارند.</p></div><span className="result-count">{n(priceChanges.length)} تغییر</span></div>
      {priceChanges.length === 0 ? <EmptyState>هنوز تغییری در تعرفهٔ مدل‌ها ثبت نشده است.</EmptyState> :
        <Table label="جدول سابقهٔ تعرفه" numericColumns={[2, 3, 4, 5]} headers={['مدل', 'زمان تغییر', 'ورودی قبل', 'ورودی بعد', 'خروجی قبل', 'خروجی بعد']}>
          {priceChanges.map(change => <tr key={change.id}>
            <td><Identity icon={<Cpu size={18} />} title={<bdi dir="ltr">{models.get(change.modelId)?.name ?? change.modelId}</bdi>} /></td>
            <td>{date(change.createdAt)}<small>{time(change.createdAt)}</small></td>
            <td className="numeric-cell"><bdi>{rate(change.beforeInput)}</bdi></td>
            <td className="numeric-cell"><strong><bdi>{rate(change.afterInput)}</bdi></strong></td>
            <td className="numeric-cell"><bdi>{rate(change.beforeOutput)}</bdi></td>
            <td className="numeric-cell"><strong><bdi>{rate(change.afterOutput)}</bdi></strong></td>
          </tr>)}
        </Table>}
    </section>}
    {editing && <EditorDialog title="ویرایش تعرفهٔ مدل" description={editing.name + ' · تومان به‌ازای ۱٬۰۰۰ توکن'}
      busy={action.busy} onClose={() => { action.clear(); setEditing(null) }} restoreFocus={() => focusOrigin(origin.current)}>
      <form className="form-grid" onSubmit={save} aria-busy={action.busy}>
        <div className="field">
          <label htmlFor={fieldId + '-input'}>تعرفهٔ تازهٔ ورودی</label>
          <input id={fieldId + '-input'} name="input" dir="ltr" inputMode="decimal" required
            defaultValue={fixedUnits(editing.inputRate, 4)} aria-describedby={fieldId + '-input-rate'} />
          <small id={fieldId + '-input-rate'}>تعرفهٔ فعلی <bdi>{rate(editing.inputRate)}</bdi></small>
        </div>
        <div className="field">
          <label htmlFor={fieldId + '-output'}>تعرفهٔ تازهٔ خروجی</label>
          <input id={fieldId + '-output'} name="output" dir="ltr" inputMode="decimal" required
            defaultValue={fixedUnits(editing.outputRate, 4)} aria-describedby={fieldId + '-output-rate'} />
          <small id={fieldId + '-output-rate'}>تعرفهٔ فعلی <bdi>{rate(editing.outputRate)}</bdi></small>
        </div>
        <label className="field"><span>وضعیت مدل</span><select name="status" defaultValue={editing.deprecated ? 'deprecated' : 'active'}>
          <option value="active">فعال</option><option value="deprecated">منسوخ</option>
        </select></label>
        <Notice value={action.notice} />
        <FormActions busy={action.busy} />
      </form>
    </EditorDialog>}
  </>
}
