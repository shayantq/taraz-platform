import * as Dialog from '@radix-ui/react-dialog'
import { Ban, Clipboard, Eye, EyeOff, KeyRound, Plus, RotateCw } from 'lucide-react'
import { useRef, useState } from 'react'
import type { FormEvent, MouseEvent } from 'react'
import { useSearchParams } from 'react-router-dom'
import type { DemoSnapshot } from '@/api/types'
import { date, n, parseAmount, time } from '@/lib/format'
import { Button } from '@/shared/ui/button'
import { Badge, EditorDialog, FormActions, Heading, Notice, Table, dataText, focusOrigin, scopeChange, useWriteAction } from '@/shared/ui/management'
import type { ManagementProps } from '@/shared/ui/management'

const rpmMax = 2_147_483_647
type VisibleKey = DemoSnapshot['keys'][number]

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
      <label className="field field-wide"><span>کلید خام API</span><input value={visible ? raw : '••••••••••••••••••••••••••••'} readOnly dir="ltr"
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

export function KeysPage({ api, state, refresh }: ManagementProps<'issueKey' | 'rotateKey' | 'revokeKey'>) {
  const [params, setParams] = useSearchParams()
  const projectId = state.projects.find(project => project.id === params.get('project'))?.id ?? ''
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
  const filteredKeys = state.keys.filter(key => !projectId || key.projectId === projectId).reverse()
    .sort((first, second) => second.createdAt.localeCompare(first.createdAt))
  const now = Date.now()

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
    void action.run(async () => {
      const issued = await api.issueKey({
        name: dataText(fields, 'name'), projectId: selectedProject, rpm, expiresAt: expiresAt?.toISOString() ?? null,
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
      <Button onClick={event => begin(event, { kind: 'issue' })} disabled={issuableProjects.length === 0 || action.busy}><Plus size={18} aria-hidden /> صدور کلید</Button>
    </Heading>
    {!editor && <Notice value={action.notice} />}
    <section className="panel module-card">
      <div className="panel-head"><div><h2>فهرست کلیدها</h2><p>انقضا، محدودیت نرخ و وضعیت هر کلید را بررسی کنید.</p></div><KeyRound size={21} aria-hidden /></div>
      <div className="inline-actions">
        <label className="field"><span>فیلتر پروژه</span><select value={projectId} onChange={event => scopeChange(setParams, 'project', event.target.value)}>
          <option value="">همهٔ پروژه‌ها</option>
          {state.projects.map(project => <option key={project.id} value={project.id}>{project.name} · {orgs.get(project.orgId)?.name}</option>)}
        </select></label>
      </div>
      {issuableProjects.length === 0 && <p className="module-note">برای صدور کلید، دست‌کم یک پروژهٔ فعال در سازمانی فعال لازم است.</p>}
      {filteredKeys.length === 0 ? <p className="empty-state">کلیدی برای نمایش وجود ندارد.</p> :
        <Table label="جدول کلیدهای API" headers={['کلید', 'پروژه و سازمان', 'وضعیت', 'درخواست در دقیقه', 'زمان صدور', 'انقضا', 'عملیات']}>
          {filteredKeys.map(key => {
            const project = projects.get(key.projectId)
            const expired = key.expiresAt !== null && Date.parse(key.expiresAt) <= now
            const status = key.revoked ? 'ابطال‌شده' : expired ? 'منقضی' : 'فعال'
            const rotationAllowed = !key.revoked && !expired
            return <tr key={key.id}>
              <td><strong>{key.name}</strong><small><bdi dir="ltr">{key.prefix}…</bdi></small></td>
              <td>{project?.name ?? '—'}{project && <small>{orgs.get(project.orgId)?.name}</small>}</td>
              <td><Badge active={rotationAllowed}>{status}</Badge></td>
              <td>{n(key.rpm)}</td>
              <td>{date(key.createdAt)}<small>{time(key.createdAt)}</small></td>
              <td>{key.expiresAt ? <>{date(key.expiresAt)}<small>{time(key.expiresAt)}</small></> : 'بدون انقضا'}</td>
              <td>{key.revoked ? '—' : <div className="inline-actions">
                <Button variant="ghost" disabled={!rotationAllowed || action.busy} aria-label={'چرخش ' + key.name} onClick={event => begin(event, { kind: 'rotate', key })}><RotateCw size={15} aria-hidden /> چرخش</Button>
                <Button variant="ghost" disabled={action.busy} aria-label={'ابطال ' + key.name} onClick={event => begin(event, { kind: 'revoke', key })}><Ban size={15} aria-hidden /> ابطال</Button>
              </div>}</td>
            </tr>
          })}
        </Table>}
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
        </> : <dl className="request-details field-wide">
          <div><dt>پروژه</dt><dd>{projects.get(editor.key.projectId)?.name ?? '—'}</dd></div>
          <div><dt>کلید فعلی</dt><dd>{editor.key.name}</dd></div>
          <div><dt>پیشوند فعلی</dt><dd><bdi dir="ltr">{editor.key.prefix}</bdi></dd></div>
        </dl>}
        <Notice value={action.notice} />
        {action.notice?.uncertain ? <div className="inline-actions"><Button disabled={refreshing} onClick={() => { void refreshKeys() }}>بازخوانی کلیدها</Button></div> :
          <FormActions busy={action.busy || refreshing} action={editor.kind === 'issue' ? 'صدور کلید' : editor.kind === 'rotate' ? 'تأیید چرخش' : 'تأیید ابطال'} />}
      </form>
    </EditorDialog>}
    {secret !== null && <SecretDialog raw={secret} onClose={() => { secretOpen.current = false; setSecret(null) }}
      restoreFocus={() => focusOrigin(origin.current)} />}
  </>
}
