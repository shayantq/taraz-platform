import { Building2, FolderKanban, Pencil, Plus } from 'lucide-react'
import { useId, useRef, useState } from 'react'
import type { FormEvent, MouseEvent } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import type { DemoSnapshot, Organization, OrgStatus, Project } from '@/api/types'
import { fixedUnits, monthKey, n, parseAmount } from '@/lib/format'
import { Button } from '@/shared/ui/button'
import {
  Badge, Currency, EditorDialog, EmptyState, FormActions, Heading, Identity, Notice, SearchField, Table, dataText,
  focusOrigin, matchesSearch, moneyMax, orderedOrganizations, orgStatusLabels, scopeChange, useWriteAction,
} from '@/shared/ui/management'
import type { ManagementProps } from '@/shared/ui/management'
import { hasPermission, isOperator } from '@/api/permissions'

const walletPath = (orgId: string) => '/dashboard/wallet?' + new URLSearchParams({ org: orgId })
const keysPath = (projectId: string) => '/dashboard/keys?' + new URLSearchParams({ project: projectId })

function monthlyProjectSpend(state: DemoSnapshot) {
  const month = monthKey()
  const totals = new Map<string, number>()
  for (const log of [...state.logs, ...state.archive]) {
    if (log.charged > 0 && monthKey(log.requestedAt) === month) {
      totals.set(log.projectId, (totals.get(log.projectId) ?? 0) + log.charged)
    }
  }
  return totals
}

type OrgEditorState = { org?: Organization }
type ProjectEditorState = { project?: Project; defaultOrgId: string }

function OrganizationForm({ organizations, org, action, save }: {
  organizations: Organization[]
  org?: Organization
  action: ReturnType<typeof useWriteAction>
  save: (event: FormEvent<HTMLFormElement>) => void
}) {
  const ineligible = new Set(org ? [org.id, ...orderedOrganizations(organizations, org.id).map(row => row.org.id)] : [])
  const duplicateEmail = action.notice?.code === 'DUPLICATE_EMAIL'
  const emailId = useId()
  const emailErrorId = emailId + '-error'
  return <form className="form-grid" onSubmit={save} aria-busy={action.busy}>
    <label className="field"><span>نام سازمان</span><input name="name" defaultValue={org?.name} required maxLength={160} /></label>
    <div className="field">
      <label htmlFor={emailId}>ایمیل سازمان</label>
      <input id={emailId} name="email" type="email" dir="ltr" defaultValue={org?.email} required maxLength={254}
        aria-invalid={duplicateEmail || undefined} aria-describedby={duplicateEmail ? emailErrorId : undefined} onChange={() => { if (duplicateEmail) action.clear() }} />
      {duplicateEmail && <span id={emailErrorId} className="field-error" role="alert">{action.notice?.message}</span>}
    </div>
    <label className="field"><span>تلفن (اختیاری)</span><input name="phone" type="tel" dir="ltr" defaultValue={org?.phone} maxLength={32} /></label>
    <label className="field"><span>سازمان والد</span><select name="parent" defaultValue={org?.parentId ?? ''}>
      <option value="">بدون والد</option>
      {orderedOrganizations(organizations).filter(({ org: candidate }) => !ineligible.has(candidate.id)).map(({ org: candidate, depth }) => (
        <option key={candidate.id} value={candidate.id}>{'↳ '.repeat(depth)}{candidate.name}</option>
      ))}
    </select></label>
    <div className="field">
      <label htmlFor={emailId + '-budget'}>سقف ماهانهٔ سازمان (تومان)</label>
      <input id={emailId + '-budget'} name="budget" inputMode="decimal" dir="ltr"
        defaultValue={org?.budget == null ? '' : fixedUnits(org.budget)} aria-describedby={emailId + '-budget-help'} />
      <small id={emailId + '-budget-help'}>خالی یعنی بدون سقف سازمان.</small>
    </div>
    <label className="field"><span>وضعیت سازمان</span><select name="status" defaultValue={org?.status ?? 'active'}>
      {Object.entries(orgStatusLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
    </select></label>
    {!duplicateEmail && <Notice value={action.notice} />}
    <FormActions busy={action.busy} />
  </form>
}

function ProjectForm({ editor, organizations, spent, action, save }: {
  editor: ProjectEditorState
  organizations: Organization[]
  spent: number
  action: ReturnType<typeof useWriteAction>
  save: (event: FormEvent<HTMLFormElement>) => void
}) {
  const [budget, setBudget] = useState(editor.project ? fixedUnits(editor.project.budget, 2) : '')
  const amount = parseAmount(budget, 2, moneyMax)
  const belowSpending = amount !== null && amount < spent
  const duplicateName = action.notice?.code === 'DUPLICATE_PROJECT_NAME'
  const nameId = useId()
  const nameErrorId = nameId + '-error'
  return <form className="form-grid" onSubmit={save} aria-busy={action.busy}>
    <div className="field">
      <label htmlFor={nameId}>نام پروژه</label>
      <input id={nameId} name="name" defaultValue={editor.project?.name} required maxLength={160}
        aria-invalid={duplicateName || undefined} aria-describedby={duplicateName ? nameErrorId : undefined} onChange={() => { if (duplicateName) action.clear() }} />
      {duplicateName && <span id={nameErrorId} className="field-error" role="alert">{action.notice?.message}</span>}
    </div>
    <label className="field"><span>سازمان پروژه</span>
      {editor.project ? <input readOnly value={organizations.find(org => org.id === editor.project?.orgId)?.name ?? ''} /> :
        <select name="org" defaultValue={editor.defaultOrgId} required>
          {orderedOrganizations(organizations).map(({ org, depth }) => <option key={org.id} value={org.id}>{'↳ '.repeat(depth)}{org.name}</option>)}
        </select>}
    </label>
    <label className="field"><span>سقف ماهانهٔ پروژه (تومان)</span><input name="budget" inputMode="decimal" dir="ltr" value={budget}
      onChange={event => setBudget(event.target.value)} required /></label>
    <label className="field"><span>وضعیت پروژه</span><select name="active" defaultValue={editor.project?.active === false ? 'false' : 'true'}>
      <option value="true">فعال</option><option value="false">غیرفعال</option>
    </select></label>
    {belowSpending && <p className="notice" role="status">مصرف ماه <Currency value={spent} /> است. با این سقف، درخواست‌های هزینه‌دار پروژه تا زمان افزایش سقف یا شروع ماه بعد رد می‌شوند.</p>}
    {!duplicateName && <Notice value={action.notice} />}
    <FormActions busy={action.busy} />
  </form>
}

export function OrganizationsPage({ api, state, refresh, session }: ManagementProps<'saveOrganization' | 'saveProject'>) {
  const operator = isOperator(session)
  const [params, setParams] = useSearchParams()
  const orgId = state.organizations.find(org => org.id === params.get('org'))?.id ?? ''
  const [orgQuery, setOrgQuery] = useState('')
  const [projectQuery, setProjectQuery] = useState('')
  const [orgEditor, setOrgEditor] = useState<OrgEditorState | null>(null)
  const [projectEditor, setProjectEditor] = useState<ProjectEditorState | null>(null)
  const origin = useRef<HTMLButtonElement | null>(null)
  const action = useWriteAction(refresh)
  const organizations = orderedOrganizations(state.organizations)
  const names = new Map(state.organizations.map(org => [org.id, org.name]))
  const visibleOrganizations = organizations.filter(({ org }) => matchesSearch(orgQuery, org.name, org.email, org.parentId ? names.get(org.parentId) : ''))
  const projects = state.projects.filter(project => (!orgId || project.orgId === orgId)
    && matchesSearch(projectQuery, project.name, names.get(project.orgId)))
  const spending = monthlyProjectSpend(state)
  const restoreFocus = () => focusOrigin(origin.current)

  function editOrg(event: MouseEvent<HTMLButtonElement>, org?: Organization) {
    origin.current = event.currentTarget
    action.clear()
    setOrgEditor({ org })
  }

  function editProject(event: MouseEvent<HTMLButtonElement>, project?: Project) {
    origin.current = event.currentTarget
    action.clear()
    setProjectEditor({ project, defaultOrgId: orgId || organizations[0]?.org.id || '' })
  }

  function saveOrg(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const fields = new FormData(event.currentTarget)
    const budgetText = dataText(fields, 'budget')
    const budget = budgetText ? parseAmount(budgetText, 2, moneyMax) : null
    if (budgetText && budget === null) {
      action.fail('سقف ماهانه را با حداکثر دو رقم اعشار وارد کنید.')
      return
    }
    const org = orgEditor?.org
    const status = dataText(fields, 'status') as OrgStatus
    void action.run(async () => {
      await api.saveOrganization({
        name: dataText(fields, 'name'), email: dataText(fields, 'email'), phone: dataText(fields, 'phone'),
        parentId: dataText(fields, 'parent') || null, budget, status,
      }, org?.id)
      setOrgEditor(null)
    }, org ? 'سازمان به‌روزرسانی شد.' : 'سازمان ایجاد شد.')
  }

  function saveProject(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const fields = new FormData(event.currentTarget)
    const budget = parseAmount(dataText(fields, 'budget'), 2, moneyMax)
    if (budget === null || budget <= 0) {
      action.fail('سقف ماهانهٔ پروژه باید مثبت و حداکثر دو رقم اعشار داشته باشد.')
      return
    }
    const project = projectEditor?.project
    void action.run(async () => {
      const selectedOrg = project?.orgId ?? dataText(fields, 'org')
      await api.saveProject({ name: dataText(fields, 'name'), orgId: selectedOrg, budget, active: dataText(fields, 'active') === 'true' }, project?.id)
      if (orgId && orgId !== selectedOrg) scopeChange(setParams, 'org', selectedOrg)
      setProjectEditor(null)
    }, project ? 'پروژه به‌روزرسانی شد.' : 'پروژه ایجاد شد.')
  }

  return <>
    <Heading title="سازمان‌ها و پروژه‌ها" description="ساختار تیم‌ها، بودجه‌ها و وضعیت دسترسی را مدیریت کنید.">
      <Button variant="outline" asChild><a href="#organization-projects">پروژه‌ها</a></Button>
      {operator && <Button onClick={event => editOrg(event)} disabled={action.busy}><Plus size={18} aria-hidden /> سازمان تازه</Button>}
    </Heading>
    {!orgEditor && !projectEditor && <Notice value={action.notice} />}
    <section className="module-card">
      <div className="panel-head"><div><h2>سازمان‌ها و زیرتیم‌ها</h2><p>کیف پول و سقف اعتبار هر تیم</p></div><Building2 size={20} aria-hidden /></div>
      <div className="table-toolbar">
        <SearchField value={orgQuery} onChange={setOrgQuery} label="جست‌وجوی سازمان" placeholder="نام یا ایمیل سازمان…" />
        <span className="result-count" aria-live="polite">{n(visibleOrganizations.length)} سازمان</span>
      </div>
      {visibleOrganizations.length === 0 ? <EmptyState>{organizations.length === 0 ? 'سازمانی ثبت نشده است.' : 'سازمانی مطابق جست‌وجو پیدا نشد.'}</EmptyState> :
        <Table label="جدول سازمان‌ها" numericColumns={[3, 4]} headers={['نام و ایمیل', 'سازمان والد', 'وضعیت', 'ماندهٔ کیف پول', 'سقف ماهانه', 'عملیات']}>
          {visibleOrganizations.map(({ org, depth }) => <tr key={org.id}>
            <td style={{ paddingInlineStart: 16 + Math.min(depth, 5) * 12 }}>
              <Identity icon={<Building2 size={17} />} title={<>{depth > 0 && <span className="tree-branch" aria-hidden="true">↳ </span>}{org.name}</>}
                secondary={<bdi dir="ltr">{org.email}</bdi>} />
            </td>
            <td>{org.parentId ? names.get(org.parentId) ?? '—' : '—'}</td>
            <td><Badge tone={org.status === 'active' ? 'success' : org.status === 'suspended' ? 'warning' : 'neutral'}>{orgStatusLabels[org.status]}</Badge>
              {org.suspensionReason === 'credit' && <small>کمبود اعتبار</small>}
            </td>
            <td className="numeric-cell"><strong><Currency value={org.wallet} /></strong></td>
            <td className="numeric-cell">{org.budget === null ? 'بدون سقف' : <Currency value={org.budget} />}</td>
            <td><div className="row-actions">
              {hasPermission(session, 'finance.read') && <Button variant="ghost" asChild><Link to={walletPath(org.id)} aria-label={'کیف پول ' + org.name}>کیف پول</Link></Button>}
              <Button variant="ghost" asChild><a href={'?' + new URLSearchParams({ org: org.id }) + '#organization-projects'} onClick={event => {
                if (event.ctrlKey || event.metaKey || event.altKey || event.shiftKey) return
                event.preventDefault()
                setProjectQuery('')
                scopeChange(setParams, 'org', org.id)
                document.getElementById('organization-projects')?.focus()
                document.getElementById('organization-projects')?.scrollIntoView({ block: 'start' })
              }} aria-label={'مشاهدهٔ پروژه‌های ' + org.name}>پروژه‌ها</a></Button>
              {operator && <Button variant="ghost" size="icon" aria-label={'ویرایش سازمان ' + org.name} title="ویرایش" onClick={event => editOrg(event, org)} disabled={action.busy}><Pencil size={17} aria-hidden /></Button>}
            </div></td>
          </tr>)}
        </Table>}
    </section>
    <section className="module-card" id="organization-projects" tabIndex={-1} aria-labelledby="organization-projects-title">
      <div className="panel-head">
        <div><h2 id="organization-projects-title">پروژه‌ها</h2><p>سقف، مصرف و ماندهٔ ماه جاری</p></div>
        {operator && <Button variant="outline" onClick={event => editProject(event)} disabled={organizations.length === 0 || action.busy}><Plus size={18} aria-hidden /> پروژهٔ تازه</Button>}
      </div>
      <div className="table-toolbar">
        <SearchField value={projectQuery} onChange={setProjectQuery} label="جست‌وجوی پروژه" placeholder="نام پروژه یا سازمان…" />
        <label className="field toolbar-field"><span>سازمان پروژه‌ها</span>
          <select value={orgId} onChange={event => scopeChange(setParams, 'org', event.target.value)}>
            <option value="">همهٔ سازمان‌ها</option>
            {organizations.map(({ org, depth }) => <option key={org.id} value={org.id}>{'↳ '.repeat(depth)}{org.name}</option>)}
          </select>
        </label>
        <span className="result-count" aria-live="polite">{n(projects.length)} پروژه</span>
      </div>
      {projects.length === 0 ? <EmptyState>پروژه‌ای مطابق این محدوده وجود ندارد.</EmptyState> :
        <Table label="جدول پروژه‌ها" numericColumns={[2, 3, 4]} headers={['پروژه و سازمان', 'وضعیت', 'سقف ماهانه', 'مصرف ماه جاری', 'ماندهٔ بودجه', 'عملیات']}>
          {projects.map(project => {
            const spent = spending.get(project.id) ?? 0
            const percentage = project.budget > 0 ? Math.min(100, Math.max(0, spent / project.budget * 100)) : 0
            return <tr key={project.id}>
              <td><Identity icon={<FolderKanban size={17} />} title={project.name} secondary={names.get(project.orgId)} /></td>
              <td><Badge tone={project.active ? 'success' : 'neutral'}>{project.active ? 'فعال' : 'غیرفعال'}</Badge></td>
              <td className="numeric-cell"><Currency value={project.budget} /></td>
              <td className="numeric-cell"><Currency value={spent} /><div className="quota-line" aria-hidden><span style={{ width: percentage + '%', backgroundColor: percentage >= 100 ? 'var(--error-text)' : percentage >= 80 ? 'var(--warning-text)' : 'var(--iris)' }} /></div></td>
              <td className="numeric-cell"><strong><Currency value={Math.max(0, project.budget - spent)} /></strong>{spent > project.budget && <small>عبور از سقف</small>}</td>
              <td><div className="row-actions">
                <Button variant="ghost" asChild><Link to={keysPath(project.id)} aria-label={'کلیدهای پروژهٔ ' + project.name}>کلیدها</Link></Button>
                {operator && <Button variant="ghost" size="icon" aria-label={'ویرایش پروژهٔ ' + project.name} title="ویرایش" onClick={event => editProject(event, project)} disabled={action.busy}><Pencil size={17} aria-hidden /></Button>}
              </div></td>
            </tr>
          })}
        </Table>}
    </section>
    {orgEditor && <EditorDialog title={orgEditor.org ? 'ویرایش سازمان' : 'ایجاد سازمان'} description="هر سازمان کیف پول و سهمیهٔ مخصوص خود را دارد."
      busy={action.busy} onClose={() => { setOrgEditor(null); action.clear() }} restoreFocus={restoreFocus}>
      <OrganizationForm organizations={state.organizations} org={orgEditor.org} action={action} save={saveOrg} />
    </EditorDialog>}
    {projectEditor && <EditorDialog title={projectEditor.project ? 'ویرایش پروژه' : 'ایجاد پروژه'} description="درخواست‌های پروژه با اعتبار سازمان و سقف پروژه سنجیده می‌شوند."
      busy={action.busy} onClose={() => { setProjectEditor(null); action.clear() }} restoreFocus={restoreFocus}>
      <ProjectForm editor={projectEditor} organizations={state.organizations} spent={spending.get(projectEditor.project?.id ?? '') ?? 0} action={action} save={saveProject} />
    </EditorDialog>}
  </>
}
