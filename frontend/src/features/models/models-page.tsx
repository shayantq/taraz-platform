import { Pencil, Tag } from 'lucide-react'
import { useId, useRef, useState } from 'react'
import type { FormEvent, MouseEvent } from 'react'
import { useSearchParams } from 'react-router-dom'
import type { Model } from '@/api/types'
import { date, fixedUnits, parseAmount, rate, time } from '@/lib/format'
import { Button } from '@/shared/ui/button'
import { Badge, EditorDialog, FormActions, Heading, Notice, Table, dataText, focusOrigin, scopeChange, useWriteAction } from '@/shared/ui/management'
import type { ManagementProps } from '@/shared/ui/management'

const rateMax = 999_999_999_999

export function ModelsPage({ api, state, refresh }: ManagementProps<'updateModel'>) {
  const [params, setParams] = useSearchParams()
  const history = params.get('view') === 'history'
  const [editing, setEditing] = useState<Model | null>(null)
  const fieldId = useId()
  const origin = useRef<HTMLButtonElement | null>(null)
  const action = useWriteAction(refresh)
  const models = new Map(state.models.map(model => [model.id, model]))
  const priceChanges = state.pricing.slice().reverse().sort((first, second) => second.createdAt.localeCompare(first.createdAt))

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
    <Heading title="مدل‌ها و تعرفه‌ها" description="تعرفهٔ ورودی، خروجی و دسترسی به هر مدل را تنظیم کنید.">
      <div className="period-control" role="group" aria-label="نمای تعرفه‌ها">
        <button type="button" aria-pressed={!history} onClick={() => scopeChange(setParams, 'view', '')}>کاتالوگ مدل‌ها</button>
        <button type="button" aria-pressed={history} onClick={() => scopeChange(setParams, 'view', 'history')}>سابقهٔ تعرفه</button>
      </div>
    </Heading>
    {!editing && <Notice value={action.notice} />}
    {!history ? <section className="panel module-card">
      <div className="panel-head"><div><h2>کاتالوگ مدل‌ها</h2><p>تومان به‌ازای ۱٬۰۰۰ توکن، با چهار رقم اعشار</p></div><Tag size={21} aria-hidden /></div>
      {state.models.length === 0 ? <p className="empty-state">مدلی در کاتالوگ ثبت نشده است.</p> :
        <Table label="جدول تعرفهٔ مدل‌ها" headers={['مدل و شناسه', 'ارائه‌دهنده', 'تعرفهٔ ورودی', 'تعرفهٔ خروجی', 'وضعیت', 'عملیات']}>
          {state.models.map(model => <tr key={model.id}>
            <td><strong><bdi dir="ltr">{model.name}</bdi></strong><small><bdi dir="ltr">{model.code}</bdi></small></td>
            <td><bdi dir="ltr">{model.provider}</bdi></td>
            <td><bdi>{rate(model.inputRate)}</bdi></td>
            <td><bdi>{rate(model.outputRate)}</bdi></td>
            <td><Badge active={!model.deprecated}>{model.deprecated ? 'منسوخ' : 'فعال'}</Badge></td>
            <td><Button variant="ghost" aria-label={'ویرایش تعرفهٔ ' + model.name} onClick={event => begin(event, model)} disabled={action.busy}>
              <Pencil size={17} aria-hidden /> ویرایش
            </Button></td>
          </tr>)}
        </Table>}
    </section> : <section className="panel module-card">
      <div className="panel-head"><div><h2>سوابق تغییر تعرفه</h2><p>تعرفهٔ تازه برای درخواست‌های بعدی اعمال می‌شود. درخواست‌های قبلی نرخ ثبت‌شدهٔ خود را دارند.</p></div><Tag size={21} aria-hidden /></div>
      {priceChanges.length === 0 ? <p className="empty-state">هنوز تغییری در تعرفهٔ مدل‌ها ثبت نشده است.</p> :
        <Table label="جدول سابقهٔ تعرفه" headers={['مدل', 'زمان تغییر', 'ورودی قبل', 'ورودی بعد', 'خروجی قبل', 'خروجی بعد']}>
          {priceChanges.map(change => <tr key={change.id}>
            <td><strong><bdi dir="ltr">{models.get(change.modelId)?.name ?? change.modelId}</bdi></strong></td>
            <td>{date(change.createdAt)}<small>{time(change.createdAt)}</small></td>
            <td><bdi>{rate(change.beforeInput)}</bdi></td>
            <td><bdi>{rate(change.afterInput)}</bdi></td>
            <td><bdi>{rate(change.beforeOutput)}</bdi></td>
            <td><bdi>{rate(change.afterOutput)}</bdi></td>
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
