import * as Dialog from '@radix-ui/react-dialog'
import { Inbox, Search, X } from 'lucide-react'
import { useRef, useState } from 'react'
import type { ReactNode } from 'react'
import type { useSearchParams } from 'react-router-dom'
import type { BillingApi, DemoSnapshot, Organization, OrgStatus } from '@/api/types'
import type { OperatorSession } from '@/api/contract'
import { money } from '@/lib/format'
import { Button } from '@/shared/ui/button'

export type ManagementProps<Command extends keyof BillingApi = keyof BillingApi> = {
  api: Pick<BillingApi, Command>
  state: DemoSnapshot
  refresh: () => Promise<void>
  session?: OperatorSession
}
type NoticeState = { message: string; kind: 'error' | 'success'; code?: string; uncertain?: boolean }

export const moneyMax = Number.MAX_SAFE_INTEGER
export const orgStatusLabels: Record<OrgStatus, string> = { active: 'فعال', suspended: 'معلق', closed: 'بسته' }
export function Currency({ value }: { value: number | bigint }) {
  return <span className="amount"><bdi>{money(value, true)}</bdi> <small>تومان</small></span>
}

type BadgeTone = 'success' | 'warning' | 'error' | 'neutral' | 'info'

export function Badge({ active, tone, children }: { active?: boolean; tone?: BadgeTone; children: ReactNode }) {
  return <span className={'status-badge status-' + (tone ?? (active ? 'success' : 'error'))}>{children}</span>
}

export function SearchField({ value, onChange, label, placeholder = label }: {
  value: string
  onChange: (value: string) => void
  label: string
  placeholder?: string
}) {
  return (
    <label className="search-field">
      <Search size={17} aria-hidden />
      <span className="sr-only">{label}</span>
      <input type="search" dir="auto" value={value} placeholder={placeholder} onChange={event => onChange(event.target.value)} />
    </label>
  )
}

export function matchesSearch(query: string, ...values: (string | null | undefined)[]) {
  const needle = query.trim().toLocaleLowerCase()
  return !needle || values.some(value => value?.toLocaleLowerCase().includes(needle))
}

export function EmptyState({ children }: { children: ReactNode }) {
  return <div className="empty-state"><Inbox size={24} strokeWidth={1.6} aria-hidden /><p>{children}</p></div>
}

export function Identity({ icon, title, secondary }: { icon: ReactNode; title: ReactNode; secondary?: ReactNode }) {
  return <div className="row-identity">
    <span className="row-symbol" aria-hidden>{icon}</span>
    <div><strong>{title}</strong>{secondary && <small>{secondary}</small>}</div>
  </div>
}

export function ViewTabs<T extends string>({ label, value, options, onChange }: {
  label: string
  value: T
  options: readonly { value: T; label: string }[]
  onChange: (value: T) => void
}) {
  return <div className="view-tabs" role="group" aria-label={label}>
    {options.map(option => <button key={option.value} type="button" aria-pressed={option.value === value}
      onClick={() => onChange(option.value)}>{option.label}</button>)}
  </div>
}

export function Notice({ value }: { value: NoticeState | null }) {
  if (!value) return null
  return <p className={'notice' + (value.kind === 'error' ? ' notice-error' : ' notice-success')} role={value.kind === 'error' ? 'alert' : 'status'}>{value.message}</p>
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
    {children && <div className="heading-actions">{children}</div>}
  </div>
}

export function Table({ label, headers, children, numericColumns = [] }: { label: string; headers: string[]; children: ReactNode; numericColumns?: readonly number[] }) {
  return <div className="table-scroll" role="region" aria-label={label} tabIndex={0}>
    <table className="module-table">
      <thead><tr>{headers.map((header, index) => <th key={header} scope="col" className={numericColumns.includes(index) ? 'numeric-cell' : undefined}>{header}</th>)}</tr></thead>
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
        <div className="dialog-body">{children}</div>
      </Dialog.Content>
    </Dialog.Portal>
  </Dialog.Root>
}

export function FormActions({ busy, action = 'ذخیره', danger = false }: { busy: boolean; action?: string; danger?: boolean }) {
  return <div className="inline-actions form-actions">
    <Button type="submit" variant={danger ? 'danger' : 'primary'} disabled={busy}>{busy ? 'در حال ثبت…' : action}</Button>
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
