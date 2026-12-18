import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useEffect, type FormEvent } from 'react'
import type { MemberRole, OperatorSession } from '@/api/contract'
import { platformApi } from '@/api/http'
import { Button } from '@/shared/ui/button'
import { Badge, EmptyState, Heading, Notice, Table, useWriteAction } from '@/shared/ui/management'
import { date, time } from '@/lib/format'
import { isAccessError, panelQueryKey, sessionIdentity } from '@/api/permissions'

const roles: Record<MemberRole, string> = { admin: 'مدیر', developer: 'توسعه‌دهنده', finance: 'مالی', viewer: 'مشاهده‌گر' }

export default function AccessPage({ session }: { session: OperatorSession }) {
  const scope = session.scope?.orgId ?? ''
  const query = useQueryClient()
  const key = [...panelQueryKey, sessionIdentity(session), 'access'] as const
  const eventsKey = [...panelQueryKey, sessionIdentity(session), 'audit'] as const
  const details = useQuery({ queryKey: key, queryFn: ({ signal }) => platformApi.organizationAccess(scope, signal) })
  const events = useQuery({ queryKey: eventsKey, queryFn: ({ signal }) => platformApi.organizationAudit(scope, signal) })
  const action = useWriteAction(async () => {
    await Promise.all([query.invalidateQueries({ queryKey: key }, { throwOnError: true }), query.invalidateQueries({ queryKey: eventsKey })])
  })

  useEffect(() => {
    if (isAccessError(details.error) || isAccessError(events.error)) void query.invalidateQueries({ queryKey: ['session'] })
  }, [details.error, events.error, query])

  function member(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = event.currentTarget
    const input = new FormData(form)
    const email = String(input.get('email') ?? '')
    const role = String(input.get('role')) as MemberRole
    void action.run(async () => { await platformApi.setMember(scope, email, role, true); form.reset() }, 'عضویت ثبت شد.', 'وضعیت عضویت را بازخوانی کنید.')
  }

  function createTeam(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = event.currentTarget
    const name = String(new FormData(form).get('name') ?? '')
    void action.run(async () => { await platformApi.createTeam(scope, name); form.reset() }, 'تیم ایجاد شد.', 'وضعیت تیم را بازخوانی کنید.')
  }

  function addToTeam(event: FormEvent<HTMLFormElement>, team: string) {
    event.preventDefault()
    const user = String(new FormData(event.currentTarget).get('user') ?? '')
    void action.run(() => platformApi.setTeamMember(scope, team, user, true), 'عضو به تیم اضافه شد.', 'وضعیت تیم را بازخوانی کنید.')
  }

  if (details.isPending) return <p role="status">در حال دریافت اعضا و تیم‌ها…</p>
  if (details.isError || !details.data) return <section className="panel report-state" role="alert">دسترسی اعضا دریافت نشد.</section>
  const { members, teams } = details.data

  return <>
    <Heading title="اعضا و تیم‌ها" description="عضویت صریح کاربران در سازمان فعال و نقش مجاز هر عضو." />
    <Notice value={action.notice} />
    <section className="module-card">
      <div className="panel-head"><h2>عضویت سازمان</h2></div>
      <form className="form-grid" onSubmit={member}>
        <label className="field"><span>ایمیل حساب ثبت‌شده</span><input name="email" type="email" dir="ltr" required maxLength={254} /></label>
        <label className="field"><span>نقش</span><select name="role" defaultValue="viewer">
          {Object.entries(roles).filter(([role]) => role !== 'admin').map(([role, label]) => <option key={role} value={role}>{label}</option>)}
        </select></label>
        <Button type="submit" disabled={action.busy}>ثبت عضویت</Button>
      </form>
      <Table label="اعضای سازمان" headers={['کاربر', 'ایمیل', 'نقش', 'وضعیت', 'عملیات']}>
        {members.map(item => <tr key={item.id}>
          <td>{item.name}</td><td><bdi dir="ltr">{item.email}</bdi></td><td>{roles[item.role]}</td>
          <td><Badge active={item.active}>{item.active ? 'فعال' : 'لغوشده'}</Badge></td>
          <td>{item.active && item.role !== 'admin' && <Button variant="ghost" disabled={action.busy}
            onClick={() => { void action.run(() => platformApi.setMember(scope, item.email, item.role, false), 'عضویت لغو شد.', 'وضعیت عضویت را بازخوانی کنید.') }}>لغو عضویت</Button>}</td>
        </tr>)}
      </Table>
    </section>
    <section className="module-card">
      <div className="panel-head"><h2>تیم‌های سازمان</h2></div>
      <form className="form-grid" onSubmit={createTeam}>
        <label className="field"><span>نام تیم</span><input name="name" required maxLength={160} /></label>
        <Button type="submit" disabled={action.busy}>ایجاد تیم</Button>
      </form>
      {teams.length === 0 && <EmptyState>تیمی ثبت نشده است.</EmptyState>}
      {teams.map(team => <div className="module-card" key={team.id}>
        <h3>{team.name}</h3>
        {team.members.map(item => <div key={item.userId} className="inline-actions">
          <span>{members.find(user => user.id === item.userId)?.name}</span>
          <Button variant="ghost" disabled={action.busy} onClick={() => { void action.run(() => platformApi.setTeamMember(scope, team.id, item.userId, false), 'عضو از تیم حذف شد.', 'وضعیت تیم را بازخوانی کنید.') }}>حذف از تیم</Button>
        </div>)}
        <form className="inline-actions" onSubmit={event => addToTeam(event, team.id)}>
          <label className="field"><span>عضو فعال</span><select name="user" required>
            <option value="">انتخاب عضو</option>{members.filter(user => user.active && !team.members.some(item => item.userId === user.id)).map(user => <option key={user.id} value={user.id}>{user.name}</option>)}
          </select></label><Button type="submit" disabled={action.busy}>افزودن به تیم</Button>
        </form>
      </div>)}
    </section>
    <section className="module-card">
      <div className="panel-head"><h2>رویدادهای امنیتی سازمان</h2></div>
      {events.isError ? <p role="alert">رویدادها دریافت نشدند.</p> : events.isPending ? <p role="status">در حال دریافت رویدادها…</p> :
        <Table label="رویدادهای امنیتی" headers={['عملیات', 'نتیجه', 'شناسه عامل', 'زمان']}>
          {events.data.map(item => <tr key={item.id}><td><bdi dir="ltr">{item.action}</bdi></td><td><Badge active={item.allowed}>{item.allowed ? 'مجاز' : 'ردشده'}</Badge></td>
            <td>{item.actorId ?? '—'}</td><td>{date(item.recordedAt)}<small>{time(item.recordedAt)}</small></td></tr>)}
        </Table>}
    </section>
  </>
}
