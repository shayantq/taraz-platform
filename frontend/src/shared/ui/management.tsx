import * as Dialog from '@radix-ui/react-dialog'
import { X } from 'lucide-react'
import { useRef, useState } from 'react'
import type { ReactNode } from 'react'
import type { useSearchParams } from 'react-router-dom'
import type { BillingApi, DemoSnapshot, Organization, OrgStatus } from '@/api/types'
import { money } from '@/lib/format'
import { Button } from '@/shared/ui/button'

export type ManagementProps<Command extends keyof BillingApi = keyof BillingApi> = {
  api: Pick<BillingApi, Command>
  state: DemoSnapshot
  refresh: () => Promise<void>
}
type NoticeState = { message: string; kind: 'error' | 'success'; code?: string; uncertain?: boolean }

export const moneyMax = Number.MAX_SAFE_INTEGER
export const orgStatusLabels: Record<OrgStatus, string> = { active: 'فعال', suspended: 'معلق', closed: 'بسته' }
export function Currency({ value }: { value: number | bigint }) {
  return <span className="amount"><bdi>{money(value, true)}</bdi> <small>تومان</small></span>
}

export function Badge({ active, children }: { active: boolean; children: ReactNode }) {
  return <span className={'status-badge ' + (active ? 'status-success' : 'status-error')}>{children}</span>
}

export function Notice({ value }: { value: NoticeState | null }) {
  if (!value) return null
  return <p className={'notice' + (value.kind === 'error' ? ' notice-error' : '')} role={value.kind === 'error' ? 'alert' : 'status'}>{value.message}</p>
}

export function useWriteAction(refresh: () => Promise<void>) {
  const [busy, setBusy] = useState(false)
  const [notice, setNotice] = useState<NoticeState | null>(null)
  const inflight = useRef(false)

  function fail(message: string, uncertain = false) {
    setNotice({ kind: 'error', message, uncertain })
  }

  async function run(write: () => Promise<void>, success: string, unknownFailure?: string) {
    if (inflight.current) return
    inflight.current = true
    setBusy(true)
    setNotice(null)
    try {
      try {
        await write()
      } catch (problem) {
        const code = problem instanceof Error && 'code' in problem && typeof problem.code === 'string' ? problem.code : undefined
        const uncertain = !!unknownFailure && (!code || code === 'RESPONSE_LOST')
        setNotice({
          kind: 'error', code, uncertain,
          message: uncertain && unknownFailure ? unknownFailure : code && problem instanceof Error ? problem.message : 'عملیات انجام نشد. دوباره تلاش کنید.',
        })
        return
      }
      try {
        await refresh()
        setNotice({ kind: 'success', message: success })
      } catch {
        fail('تغییر ثبت شد. برای دیدن آخرین داده‌ها صفحه را دوباره بارگیری کنید.')
      }
    } finally {
      inflight.current = false
      setBusy(false)
    }
  }

  return { busy, fail, notice, run, clear: () => setNotice(null) }
}

export function Heading({ title, description, children }: { title: string; description: string; children?: ReactNode }) {
  return <div className="module-heading">
    <div><h1>{title}</h1><p>{description}</p></div>
    {children}
  </div>
}

export function Table({ label, headers, children }: { label: string; headers: string[]; children: ReactNode }) {
  return <div className="table-scroll" role="region" aria-label={label} tabIndex={0}>
    <table className="module-table">
      <thead><tr>{headers.map(header => <th key={header} scope="col">{header}</th>)}</tr></thead>
      <tbody>{children}</tbody>
    </table>
  </div>
}

export function EditorDialog({ title, description, busy = false, onClose, restoreFocus, children }: {
  title: string
  description: string
  busy?: boolean
  onClose: () => void
  restoreFocus: () => void
  children: ReactNode
}) {
  return <Dialog.Root open onOpenChange={open => { if (!open && !busy) onClose() }}>
    <Dialog.Portal>
      <Dialog.Overlay className="dialog-overlay" />
      <Dialog.Content className="dialog-content" onCloseAutoFocus={event => {
        event.preventDefault()
        restoreFocus()
      }}>
        <div className="dialog-head">
          <div><Dialog.Title>{title}</Dialog.Title><Dialog.Description>{description}</Dialog.Description></div>
          <Dialog.Close asChild><Button variant="ghost" size="icon" aria-label="بستن پنجره" disabled={busy}><X size={20} aria-hidden /></Button></Dialog.Close>
        </div>
        {children}
      </Dialog.Content>
    </Dialog.Portal>
  </Dialog.Root>
}

export function FormActions({ busy, action = 'ذخیره' }: { busy: boolean; action?: string }) {
  return <div className="inline-actions">
    <Button type="submit" disabled={busy}>{busy ? 'در حال ثبت…' : action}</Button>
    <Dialog.Close asChild><Button variant="outline" disabled={busy}>انصراف</Button></Dialog.Close>
  </div>
}

export function focusOrigin(button: HTMLButtonElement | null) {
  if (button?.isConnected && !button.disabled) button.focus()
  else document.getElementById('panel-main')?.focus()
}

export const dataText = (fields: FormData, name: string) => String(fields.get(name) ?? '').trim()

export function scopeChange(setParams: ReturnType<typeof useSearchParams>[1], name: string, value: string) {
  setParams(current => {
    const next = new URLSearchParams(current)
    if (value) next.set(name, value)
    else next.delete(name)
    return next
  })
}

export function orderedOrganizations(organizations: Organization[], parentId: string | null = null, depth = 0): { org: Organization; depth: number }[] {
  return organizations.filter(org => org.parentId === parentId).flatMap(org => [
    { org, depth },
    ...orderedOrganizations(organizations, org.id, depth + 1),
  ])
}
