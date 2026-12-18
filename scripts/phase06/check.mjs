import assert from 'node:assert/strict'
import { randomBytes, randomUUID } from 'node:crypto'

const base = process.argv[2]
if (process.env.TARAZ_PHASE06_TEST_ONLY !== '1' || !base) throw new Error('Use an isolated, disposable demo database.')
const password = process.env.DEMO_OPERATOR_PASSWORD
assert.ok(password, 'Set the isolated demo operator password via the environment.')
const run = randomUUID().slice(0, 8)
const secret = () => 'Qa7!' + randomBytes(24).toString('base64url')

async function call(client, method, path, body, expected = 200, extraHeaders = {}) {
  const headers = {}
  if (client.cookie) headers.cookie = client.cookie
  if (client.org) headers['X-Taraz-Organization'] = client.org
  if (body !== undefined) headers['Content-Type'] = 'application/json'
  Object.assign(headers, extraHeaders)
  const res = await fetch(base + path, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) })
  const type = res.headers.get('content-type') ?? ''
  const result = type.includes('application/json') ? await res.json() : await res.arrayBuffer()
  assert.equal(res.status, expected, `${method} ${path}: ${result?.error?.code ?? res.status}`)
  const cookie = res.headers.get('set-cookie')
  if (cookie) client.cookie = cookie.split(';')[0]
  return result
}

async function signIn(email, pass) {
  const client = {}
  const session = await call(client, 'POST', '/api/v1/sessions', { email, password: pass }, 201)
  client.org = session.scope?.orgId
  client.id = session.operator.id
  return { client, session }
}

const { client: operator, session: operatorSession } = await signIn(process.env.DEMO_OPERATOR_EMAIL ?? 'demo@taraz.test', password)
assert.equal(operatorSession.platformOperator, true)
const original = await call(operator, 'GET', '/api/v1/dashboard/snapshot')
assert.ok(Array.isArray(original.organizations))

async function organization(label, parentId = null) {
  const { id } = await call(operator, 'POST', '/api/v1/organizations', {
    name: `Phase06 ${run} ${label}`, email: `${run}-${label}@taraz.test`, phone: '', status: 'active', parentId, budget: '10000.00',
  }, 201)
  const project = await call(operator, 'POST', `/api/v1/organizations/${id}/projects`, {
    name: `Phase06 ${label}`, budget: '5000.00', active: true,
  }, 201)
  // Create legacy financial evidence before explicitly enrolling an organization.
  await call(operator, 'POST', `/api/v1/organizations/${id}/top-ups`, { amount: '100.00', description: 'isolated foundation fixture' }, 201,
    { 'Idempotency-Key': randomUUID() })
  const key = await call(operator, 'POST', `/api/v1/projects/${project.id}/keys`, { name: 'legacy fixture', rpm: 30, expiresAt: null }, 201)
  const receipt = await call(operator, 'POST', '/api/v1/simulator/requests', {
    modelCode: 'gpt-demo-mini', promptTokens: 10, completionTokens: 10, latencyMs: 25, simulatedStatus: 200,
  }, 200, { Authorization: `Bearer ${key.secret}`, 'Idempotency-Key': randomUUID() })
  return { id, project: project.id, legacyKey: key.secret, receipt }
}

const first = await organization('first')
const child = await organization('child', first.id)
const second = await organization('second')
const tenantA = (await call(operator, 'POST', '/api/v2/platform/tenants', { name: `QA ${run} A` }, 201)).id
const tenantB = (await call(operator, 'POST', '/api/v2/platform/tenants', { name: `QA ${run} B` }, 201)).id
for (const [tenant, org] of [[tenantA, first], [tenantA, child], [tenantB, second]]) {
  await call(operator, 'POST', `/api/v2/platform/tenants/${tenant}/organizations`, { organizationId: org.id }, 204)
}
await call(operator, 'POST', `/api/v2/platform/tenants/${tenantB}/organizations`, { organizationId: first.id }, 409)
const grant = (tenant, enabled, keysEnabled = enabled, invokeEnabled = enabled) =>
  call(operator, 'POST', `/api/v2/platform/tenants/${tenant}/gateway`, { enabled, keysEnabled, invokeEnabled, validUntil: null }, 204)
await grant(tenantA, true)
await grant(tenantB, true)

async function provision(label, role, org) {
  const email = `${run}-${label}-user@taraz.test`
  const pass = secret()
  const { id } = await call(operator, 'POST', '/api/v2/platform/users', { email, name: label, password: pass }, 201)
  await call(operator, 'POST', `/api/v2/platform/organizations/${org.id}/members`, { email, role, active: true }, 204)
  const { client, session } = await signIn(email, pass)
  assert.equal(session.scope.orgId, org.id)
  assert.equal(session.scope.role, role)
  return { client, email, id, pass }
}

const admin = await provision('admin', 'admin', first)
const developer = await provision('developer', 'developer', first)
const finance = await provision('finance', 'finance', first)
const viewer = await provision('viewer', 'viewer', second)
const childViewer = await provision('child', 'viewer', child)
const snapshot = await call(developer.client, 'GET', '/api/v1/dashboard/snapshot')
assert.deepEqual(snapshot.organizations.map(o => o.id), [first.id])
assert.deepEqual(snapshot.projects.map(p => p.id), [first.project])
assert.deepEqual(snapshot.ledger, [])
assert.equal(snapshot.organizations[0].wallet, first.receipt.walletBalance)
const childData = await call(childViewer.client, 'GET', '/api/v1/dashboard/snapshot')
assert.deepEqual(childData.organizations.map(o => o.id), [child.id])
assert.equal(childData.organizations[0].parentId, null)
assert.deepEqual((await call(viewer.client, 'GET', '/api/v1/organizations')).items.map(o => o.id), [second.id])
await call(developer.client, 'GET', `/api/v1/organizations/${second.id}`, undefined, 404)
await call(developer.client, 'GET', `/api/v1/organizations/${child.id}/projects`, undefined, 404)
await call(developer.client, 'GET', `/api/v1/projects/${second.project}/keys`, undefined, 404)
await call(developer.client, 'GET', `/api/v1/reports/projects/${second.project}/usage`, undefined, 404)
await call(developer.client, 'GET', `/api/v1/reports/usage-logs?org=${second.id}`, undefined, 403)
await call(developer.client, 'GET', '/api/v1/dashboard/hierarchy', undefined, 403)
await call(developer.client, 'GET', `/api/v1/organizations/${first.id}/ledger`, undefined, 403)
await call(finance.client, 'GET', `/api/v1/organizations/${second.id}/ledger`, undefined, 404)
const ledger = await call(finance.client, 'GET', `/api/v1/organizations/${first.id}/ledger`)
assert.ok(ledger.items.length >= 2)
assert.ok(ledger.items.every(item => item.orgId === first.id))
const usage = await call(finance.client, 'GET', '/api/v1/reports/usage-logs')
assert.ok(usage.items.length >= 1 && usage.items.every(row => row.orgId === first.id))
await call(finance.client, 'GET', `/api/v1/reports/usage-logs/export/xlsx?org=${second.id}`, undefined, 403)
const xlsx = await call(finance.client, 'GET', '/api/v1/reports/usage-logs/export/xlsx')
assert.equal(Buffer.from(xlsx).subarray(0, 2).toString(), 'PK')
await call(viewer.client, 'GET', '/api/v1/reports/usage-logs/export/pdf', undefined, 403)
await call(admin.client, 'POST', '/api/v1/maintenance/archive', undefined, 403)
await call(finance.client, 'POST', `/api/v1/organizations/${first.id}/top-ups`, { amount: '1.00' }, 403)
await call(operator, 'POST', `/api/v1/organizations/${first.id}/top-ups`, { amount: '1.00', description: 'blocked' }, 403, { 'Idempotency-Key': randomUUID() })
await call(operator, 'PATCH', `/api/v1/projects/${first.project}`, { name: 'blocked', budget: '1.00', active: true }, 403)
await call(operator, 'POST', `/api/v1/projects/${first.project}/keys`, { name: 'blocked', rpm: 30, expiresAt: null }, 403)
console.log('PASS explicit tenant and organization boundaries, parent isolation, ledger and export permissions')

await call(developer.client, 'POST', '/api/v2/session/scope', { organizationId: child.id }, 403)
await call(developer.client, 'GET', '/api/v1/dashboard/snapshot', undefined, 409, { 'X-Taraz-Organization': second.id })
await call(developer.client, 'POST', '/api/v2/platform/users', { email: 'blocked@taraz.test' }, 403)
await call(admin.client, 'POST', '/api/v2/organization/members', { email: viewer.email, role: 'admin', active: true }, 403)
await call(admin.client, 'POST', '/api/v2/organization/members', { email: viewer.email, role: 'viewer', active: true }, 204)
const team = (await call(admin.client, 'POST', '/api/v2/organization/teams', { name: 'QA team' }, 201)).id
await call(admin.client, 'POST', `/api/v2/organization/teams/${team}/members`, { userId: childViewer.id, active: true }, 404)
await call(admin.client, 'POST', `/api/v2/organization/teams/${team}/members`, { userId: viewer.id, active: true }, 204)
const teamState = await call(admin.client, 'GET', '/api/v2/organization/access')
assert.equal(teamState.teams.find(t => t.id === team).members[0].userId, viewer.id)
const scopes = await call(viewer.client, 'GET', '/api/v2/session/scopes')
assert.deepEqual(new Set(scopes.items.map(scope => scope.orgId)), new Set([first.id, second.id]))
const oldSession = { ...viewer.client }
const switched = await call(viewer.client, 'POST', '/api/v2/session/scope', { organizationId: first.id })
viewer.client.org = switched.scope.orgId
assert.equal(viewer.client.org, first.id)
await call(oldSession, 'GET', '/api/v1/sessions/current', undefined, 401)
assert.deepEqual((await call(viewer.client, 'GET', '/api/v1/organizations')).items.map(o => o.id), [first.id])
await call(admin.client, 'POST', '/api/v2/organization/members', { email: viewer.email, role: 'viewer', active: false }, 204)
await call(viewer.client, 'GET', '/api/v1/sessions/current', undefined, 401)
assert.deepEqual((await call(admin.client, 'GET', '/api/v2/organization/access')).teams.find(t => t.id === team).members, [])
console.log('PASS role enforcement, explicit membership, team ownership, rotated scope session and revocation')

const draft = { name: 'scoped key', rpm: 30, expiresAt: null, scopes: ['gateway:invoke'] }
await call(developer.client, 'POST', `/api/v1/projects/${second.project}/keys`, draft, 404)
await call(childViewer.client, 'POST', `/api/v1/projects/${child.project}/keys`, draft, 403)
await call(developer.client, 'POST', `/api/v1/projects/${first.project}/keys`, { ...draft, scopes: [] }, 400)
const key = await call(developer.client, 'POST', `/api/v1/projects/${first.project}/keys`, draft, 201)
await call(operator, 'POST', `/api/v1/keys/${key.id}/rotate`, undefined, 403)
await call(operator, 'POST', `/api/v1/keys/${key.id}/revoke`, undefined, 403)
const keyList = await call(developer.client, 'GET', `/api/v1/projects/${first.project}/keys`)
const listed = keyList.items.find(item => item.id === key.id)
assert.deepEqual(listed.scopes, ['gateway:invoke'])
assert.ok(!JSON.stringify(keyList).includes(key.secret))
const probe = (client, value, scope, status = 200) => call(client, 'POST', '/api/v2/gateway/access-check', { scope }, status, { Authorization: `Bearer ${value}` })
await probe(developer.client, key.secret, 'gateway:invoke')
const financial = '/api/v2/financial'
const requestId = randomUUID()
const simulation = { modelCode: 'gpt-demo-mini', promptTokens: 10, completionTokens: 0, scenario: 'unknown' }
const simulationHeaders = { Authorization: `Bearer ${key.secret}`, 'Idempotency-Key': requestId }
const submit = () => call(developer.client, 'POST', financial + '/simulations', simulation, 202, simulationHeaders)
const receipts = await Promise.all([submit(), submit(), submit()])
assert.ok(receipts.every(result => ['Held', 'Dispatching', 'Unknown'].includes(result.state)
  && result.reserved === receipts[0].reserved))
const receiptPath = financial + '/operations/' + requestId
assert.equal((await call(finance.client, 'GET', receiptPath, undefined, 202)).state, 'Unknown')
await call(childViewer.client, 'GET', receiptPath, undefined, 403)
await call(finance.client, 'POST', financial + '/changes/refund', { requestId, amount: '0.01' }, 403,
  { 'Idempotency-Key': randomUUID() })
await call(developer.client, 'POST', financial + '/simulations', { ...simulation, promptTokens: 11 }, 409, simulationHeaders)
console.log('PASS financial HTTP receipt scope, rejected refund, idempotency and unknown state')
await probe(developer.client, key.secret, 'models:read', 403)
const readKey = await call(developer.client, 'POST', `/api/v1/projects/${first.project}/keys`, { ...draft, scopes: ['models:read'] }, 201)
await probe(developer.client, readKey.secret, 'models:read')
await probe(developer.client, readKey.secret, 'gateway:invoke', 403)
await call(developer.client, 'POST', `/api/v1/keys/${readKey.id}/revoke`, undefined, 204)
await probe(developer.client, second.legacyKey, 'gateway:invoke', 403)
await probe(developer.client, first.legacyKey, 'gateway:invoke', 403)
await probe(admin.client, key.secret, 'gateway:invoke', 403)
await call(operator, 'POST', '/api/v1/simulator/requests', { modelCode: 'gpt-demo-mini', promptTokens: 10, completionTokens: 10, latencyMs: 1, simulatedStatus: 200 }, 403,
  { Authorization: `Bearer ${key.secret}`, 'Idempotency-Key': randomUUID() })
const rotated = await call(developer.client, 'POST', `/api/v1/keys/${key.id}/rotate`, undefined)
await probe(developer.client, key.secret, 'gateway:invoke', 403)
await probe(developer.client, rotated.secret, 'gateway:invoke')
await probe(developer.client, rotated.secret, 'models:read', 403)
await grant(tenantA, true, true, false)
await probe(developer.client, rotated.secret, 'gateway:invoke', 403)
await grant(tenantA, false, true, true)
await call(developer.client, 'GET', '/api/v1/dashboard/snapshot', undefined, 403)
await call(developer.client, 'POST', `/api/v1/keys/${rotated.id}/revoke`, undefined, 204)
await grant(tenantA, true)
await probe(developer.client, rotated.secret, 'gateway:invoke', 403)
const audit = await call(admin.client, 'GET', '/api/v2/organization/audit')
assert.ok(audit.items.some(item => item.action === 'gateway.key.rotate'))
assert.ok(audit.items.some(item => item.action === 'access.denied' && !item.allowed))
assert.ok(!JSON.stringify(audit).includes(key.secret))
await call(developer.client, 'DELETE', '/api/v1/sessions/current', undefined, 204)
await call(developer.client, 'GET', '/api/v1/sessions/current', undefined, 401)
console.log('PASS scoped key admission, rotation, feature and entitlement denial, revocation and security audit')

for (let attempt = 0; attempt < 19; attempt++) {
  await call({}, 'POST', '/api/v1/sessions', { email: childViewer.email, password: 'wrong-password-fixture' }, 401)
}
await call({}, 'POST', '/api/v1/sessions', { email: childViewer.email, password: childViewer.pass }, 429)
// Existing sessions stay valid during account login throttling.
await call(childViewer.client, 'GET', '/api/v1/sessions/current')
console.log('PASS persistent account throttling without invalidating existing sessions')
