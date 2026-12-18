import * as Dialog from '@radix-ui/react-dialog'
import { Ban, Clipboard, Eye, EyeOff, KeyRound, Plus, RotateCw } from 'lucide-react'
import { useRef, useState } from 'react'
import type { FormEvent, MouseEvent } from 'react'
import { useSearchParams } from 'react-router-dom'
import type { DemoSnapshot, KeyScope } from '@/api/types'
import { hasPermission, isOperator } from '@/api/permissions'
import { date, n, parseAmount, time } from '@/lib/format'
import { Button } from '@/shared/ui/button'
import { Badge, EditorDialog, EmptyState, FormActions, Heading, Identity, Notice, SearchField, Table, dataText, focusOrigin, matchesSearch, scopeChange, useWriteAction } from '@/shared/ui/management'
import type { ManagementProps } from '@/shared/ui/management'

const rpmMax = 2_147_483_647
type VisibleKey = DemoSnapshot['keys'][number]

function keyStatus(key: VisibleKey, now: number) {
  return key.revoked ? 'revoked' : key.expiresAt !== null && Date.parse(key.expiresAt) <= now ? 'expired' : 'active'
}
const statusLabels = { active: 'فعال', expired: 'منقضی', revoked: 'ابطال‌شده' } as const

type KeyEditorState = { kind: 'issue' } | { kind: 'rotate' | 'revoke'; key: VisibleKey }

function SecretDialog({ raw, onClose, restoreFocus }: { raw: string; onClose: () => void; restoreFocus: () => void }) {
  const [visible, setVisible] = useState(false)
  const [message, setMessage] = useState('')

  async function copy() {
    try {
      await navigator.clipboard.writeText(raw)
      setMessage('کلید کپی شد.')
    } catch {
      setVisible(true)
      setMessage('دسترسی به کلیپ‌بورد ممکن نیست. کلید را از کادر کپی کنید.')
    }
  }

  return <EditorDialog title="کلید آماده است" description="کلید کامل فقط در این پنجره در دسترس است. قبل از بستن، آن را در جای امنی نگه دارید."
    onClose={onClose} restoreFocus={restoreFocus}>
    <div className="form-grid">
      <label className="field field-wide"><span>کلید خام API</span><input className="technical" value={visible ? raw : '••••••••••••••••••••••••••••'} readOnly dir="ltr"
        autoComplete="off" spellCheck={false} onFocus={event => { if (visible) event.target.select() }} /></label>
      <div className="inline-actions">
        <Button onClick={() => { void copy() }}><Clipboard size={17} aria-hidden /> کپی کلید</Button>
        <Button variant="outline" aria-pressed={visible} onClick={() => setVisible(!visible)}>
          {visible ? <EyeOff size={17} aria-hidden /> : <Eye size={17} aria-hidden />}
          {visible ? 'پنهان‌کردن کلید' : 'نمایش کلید'}
        </Button>
        <Dialog.Close asChild><Button variant="ghost">بستن</Button></Dialog.Close>
      </div>
      {message && <p className="module-note field-wide" role="status">{message}</p>}
    </div>
  </EditorDialog>
}

export function KeysPage({ api, state, refresh, session }: ManagementProps<'issueKey' | 'rotateKey' | 'revokeKey'>) {
  const operator = isOperator(session)
  const canIssue = hasPermission(session, 'keys.manage')
  const canRevoke = hasPermission(session, 'keys.revoke')
  const [params, setParams] = useSearchParams()
  const projectId = state.projects.find(project => project.id === params.get('project'))?.id ?? ''
  const [query, setQuery] = useState('')
  const [statusFilter, setStatusFilter] = useState('')
  const [editor, setEditor] = useState<KeyEditorState | null>(null)
  const [secret, setSecret] = useState<string | null>(null)
  const [refreshing, setRefreshing] = useState(false)
  const origin = useRef<HTMLButtonElement | null>(null)
  const secretOpen = useRef(false)
  const action = useWriteAction(refresh)
  const orgs = new Map(state.organizations.map(org => [org.id, org]))
  const projects = new Map(state.projects.map(project => [project.id, project]))
  const issuableProjects = state.projects.filter(project => project.active && orgs.get(project.orgId)?.status === 'active')
  const issuableProjectId = issuableProjects.find(project => project.id === projectId)?.id ?? issuableProjects[0]?.id ?? ''
  const now = Date.now()
  const filteredKeys = state.keys.filter(key => (!projectId || key.projectId === projectId)
    && (!statusFilter || keyStatus(key, now) === statusFilter)
    && matchesSearch(query, key.name, key.prefix, projects.get(key.projectId)?.name))
    .reverse()
    .sort((first, second) => second.createdAt.localeCompare(first.createdAt))

  function begin(event: MouseEvent<HTMLButtonElement>, next: KeyEditorState) {
    origin.current = event.currentTarget
    action.clear()
    setEditor(next)
  }

  function showSecret(raw: string) {
    secretOpen.current = true
    setSecret(raw)
    setEditor(null)
  }

  async function refreshKeys() {
    setRefreshing(true)
    try {
      await refresh()
      action.clear()
      setEditor(null)
    } catch {
      action.fail('فهرست کلیدها دریافت نشد. دوباره تلاش کنید.', true)
    } finally {
      setRefreshing(false)
    }
  }

  function issue(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (action.notice?.uncertain) return
    const fields = new FormData(event.currentTarget)
    const rpm = parseAmount(dataText(fields, 'rpm'), 0, rpmMax)
    const expiry = dataText(fields, 'expiry')
    const expiresAt = expiry ? new Date(expiry) : null
    if (rpm === null || rpm < 1) {
      action.fail('تعداد درخواست در دقیقه باید یک عدد صحیح مثبت باشد.')
      return
    }
    if (expiresAt && !(expiresAt.getTime() > Date.now())) {
      action.fail('زمان انقضا باید در آینده باشد.')
      return
    }
    const selectedProject = dataText(fields, 'project')
    const scopes = fields.getAll('scope') as KeyScope[]
    if (!operator && scopes.length === 0) {
      action.fail('دست‌کم یک مجوز عملیات انتخاب کنید.')
      return
    }
    void action.run(async () => {
      const issued = await api.issueKey({
        name: dataText(fields, 'name'), projectId: selectedProject, rpm, expiresAt: expiresAt?.toISOString() ?? null,
        ...(operator ? {} : { scopes }),
      })
      if (projectId && projectId !== selectedProject) scopeChange(setParams, 'project', selectedProject)
      showSecret(issued.raw)
    }, 'کلید صادر شد.', 'نتیجهٔ صدور نامعلوم است. ابتدا فهرست کلیدها را بازخوانی کنید.')
  }

  function update(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (action.notice?.uncertain || !editor || editor.kind === 'issue') return
    const { key, kind } = editor
    if (kind === 'rotate') {
      void action.run(async () => {
        const rotated = await api.rotateKey(key.id)
        showSecret(rotated.raw)
      }, 'کلید جایگزین صادر و کلید قبلی ابطال شد.', 'نتیجهٔ چرخش نامعلوم است. ابتدا فهرست کلیدها را بازخوانی کنید.')
    } else {
      void action.run(async () => {
        await api.revokeKey(key.id)
        setEditor(null)
      }, 'کلید ابطال شد.', 'نتیجهٔ ابطال نامعلوم است. ابتدا فهرست کلیدها را بازخوانی کنید.')
    }
  }

  return <>
    <Heading title="کلیدهای API" description="برای هر پروژه کلید صادر، جایگزین یا ابطال کنید.">
      {canIssue && <Button onClick={event => begin(event, { kind: 'issue' })} disabled={issuableProjects.length === 0 || action.busy}><Plus size={18} aria-hidden /> صدور کلید</Button>}
    </Heading>
    {!editor && <Notice value={action.notice} />}
    <section className="module-card">
      <div className="panel-head"><div><h2>فهرست کلیدها</h2><p>کلیدهای صادرشده و تنظیمات دسترسی پروژه</p></div><KeyRound size={20} aria-hidden /></div>
      <div className="table-toolbar">
        <SearchField value={query} onChange={setQuery} label="جست‌وجوی کلید" placeholder="نام یا پیشوند کلید…" />
        <label className="field toolbar-field"><span>پروژه</span><select value={projectId} onChange={event => scopeChange(setParams, 'project', event.target.value)}>
          <option value="">همهٔ پروژه‌ها</option>
          {state.projects.map(project => <option key={project.id} value={project.id}>{project.name} · {orgs.get(project.orgId)?.name}</option>)}
        </select></label>
        <label className="field toolbar-field"><span>وضعیت</span><select value={statusFilter} onChange={event => setStatusFilter(event.target.value)}>
          <option value="">همهٔ وضعیت‌ها</option>
          {Object.entries(statusLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
        </select></label>
        <span className="result-count" aria-live="polite">{n(filteredKeys.length)} کلید</span>
      </div>
      {issuableProjects.length === 0 && <p className="notice">برای صدور کلید، دست‌کم یک پروژهٔ فعال در سازمانی فعال لازم است.</p>}
      {filteredKeys.length === 0 ? <EmptyState>کلیدی مطابق این محدوده وجود ندارد.</EmptyState> :
        <Table label="جدول کلیدهای API" numericColumns={[3]} headers={['کلید', 'پروژه و سازمان', 'وضعیت', 'درخواست در دقیقه', 'زمان صدور', 'انقضا', 'عملیات']}>
          {filteredKeys.map(key => {
            const project = projects.get(key.projectId)
            const status = keyStatus(key, now)
            const rotationAllowed = status === 'active'
            return <tr key={key.id}>
              <td><Identity icon={<KeyRound size={18} />} title={key.name === key.prefix ? <bdi dir="ltr">{key.prefix}…</bdi> : key.name} secondary={key.name === key.prefix ? undefined : <bdi className="technical" dir="ltr">{key.prefix}…</bdi>} />
                {key.scopes?.map(scope => <small key={scope}><bdi dir="ltr">{scope}</bdi></small>)}</td>
              <td><strong>{project?.name ?? '—'}</strong>{project && <small>{orgs.get(project.orgId)?.name}</small>}</td>
              <td><Badge tone={status === 'active' ? 'success' : status === 'expired' ? 'warning' : 'error'}>{statusLabels[status]}</Badge></td>
              <td className="numeric-cell">{n(key.rpm)}</td>
              <td>{date(key.createdAt)}<small>{time(key.createdAt)}</small></td>
              <td>{key.expiresAt ? <>{date(key.expiresAt)}<small>{time(key.expiresAt)}</small></> : 'بدون انقضا'}</td>
              <td>{key.revoked ? '—' : <div className="row-actions">
                {canIssue && <Button variant="ghost" disabled={!rotationAllowed || action.busy} aria-label={'چرخش ' + key.name} onClick={event => begin(event, { kind: 'rotate', key })}><RotateCw size={16} aria-hidden /> چرخش</Button>}
                {canRevoke && <Button className="danger-text" variant="ghost" disabled={action.busy} aria-label={'ابطال ' + key.name} onClick={event => begin(event, { kind: 'revoke', key })}><Ban size={16} aria-hidden /> ابطال</Button>}
              </div>}</td>
            </tr>
          })}
        </Table>}
      <div className="table-footer"><span>کلید کامل فقط هنگام صدور یا چرخش قابل دریافت است.</span><span>{n(filteredKeys.length)} از {n(state.keys.length)} کلید</span></div>
    </section>
    {editor && <EditorDialog
      title={editor.kind === 'issue' ? 'صدور کلید API' : editor.kind === 'rotate' ? 'چرخش کلید API' : 'ابطال کلید API'}
      description={editor.kind === 'issue' ? 'کلید کامل پس از صدور، یک‌بار نمایش داده می‌شود.' :
        editor.kind === 'rotate' ? 'کلید قبلی ابطال و کلید تازه با تنظیمات همین کلید صادر می‌شود.' : 'درخواست‌های بعدی با این کلید رد می‌شوند.'}
      busy={action.busy || refreshing} onClose={() => { setEditor(null); action.clear() }}
      restoreFocus={() => { if (!secretOpen.current) focusOrigin(origin.current) }}>
      <form className="form-grid" aria-busy={action.busy || refreshing} onSubmit={editor.kind === 'issue' ? issue : update}>
        {editor.kind === 'issue' ? <>
          <label className="field"><span>نام کلید</span><input name="name" required maxLength={160} /></label>
          <label className="field"><span>پروژهٔ کلید</span><select name="project" defaultValue={issuableProjectId} required>
            {issuableProjects.map(project => <option key={project.id} value={project.id}>{project.name} · {orgs.get(project.orgId)?.name}</option>)}
          </select></label>
          <label className="field"><span>سقف درخواست در دقیقه</span><input name="rpm" defaultValue="60" inputMode="numeric" dir="ltr" required /></label>
          <label className="field"><span>زمان انقضا به وقت دستگاه (اختیاری)</span><input name="expiry" dir="ltr" type="datetime-local" /></label>
          {!operator && <fieldset className="field field-wide"><legend>مجوزهای کلید</legend>
            <label className="checkbox-row"><input type="checkbox" name="scope" value="gateway:invoke" /> <bdi dir="ltr">gateway:invoke</bdi></label>
            <label className="checkbox-row"><input type="checkbox" name="scope" value="models:read" /> <bdi dir="ltr">models:read</bdi></label>
          </fieldset>}
        </> : <dl className="request-details field-wide">
          <div><dt>پروژه</dt><dd>{projects.get(editor.key.projectId)?.name ?? '—'}</dd></div>
          <div><dt>کلید فعلی</dt><dd>{editor.key.name}</dd></div>
          <div><dt>پیشوند فعلی</dt><dd><bdi dir="ltr">{editor.key.prefix}</bdi></dd></div>
        </dl>}
        <Notice value={action.notice} />
        {action.notice?.uncertain ? <div className="inline-actions"><Button disabled={refreshing} onClick={() => { void refreshKeys() }}>بازخوانی کلیدها</Button></div> :
          <FormActions busy={action.busy || refreshing} danger={editor.kind === 'revoke'} action={editor.kind === 'issue' ? 'صدور کلید' : editor.kind === 'rotate' ? 'تأیید چرخش' : 'تأیید ابطال'} />}
      </form>
    </EditorDialog>}
    {secret !== null && <SecretDialog raw={secret} onClose={() => { secretOpen.current = false; setSecret(null) }}
      restoreFocus={() => focusOrigin(origin.current)} />}
  </>
}
