import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'

const [origin, mode] = process.argv.slice(2)
assert.equal(origin, 'http://web', 'Use the isolated Compose network from Test-Demo.ps1')
assert.ok(['login', 'regression', 'load'].includes(mode))
const base = origin + '/api/v1'
const modelCode = 'gpt-demo-mini'
const seedKey = number => 'taraz-phase2-fixture:' + number
const operatorPassword = readFileSync('/run/secrets/demo_operator_password', 'utf8').trim()
assert.ok(operatorPassword.length > 0, 'Demo operator password file is empty')

async function call(path, { method = 'GET', body, cookie, headers = {}, status = 200, binary = false } = {}) {
  const start = performance.now()
  const response = await fetch(base + path, {
    method, signal: AbortSignal.timeout(binary ? 60_000 : 18_000),
    headers: {
      ...headers, ...(cookie ? { Cookie: cookie } : {}),
      ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  assert.ok((Array.isArray(status) ? status : [status]).includes(response.status),
    method + ' ' + path + ' returned HTTP ' + response.status)
  let data
  if (response.status !== 204) {
    data = binary ? new Uint8Array(await response.arrayBuffer()) : await response.json()
  }
  return { data, status: response.status, headers: response.headers, ms: performance.now() - start }
}

async function signIn() {
  const result = await call('/sessions', {
    method: 'POST', status: 201,
    body: { email: process.env.DEMO_OPERATOR_EMAIL || 'demo@taraz.test',
      password: operatorPassword },
  })
  const cookie = result.headers.get('set-cookie')
  assert.ok(cookie?.includes('HttpOnly') && cookie.includes('SameSite=Strict'))
  return cookie.split(';', 1)[0]
}

const cookie = await signIn()
const read = async path => (await call(path, { cookie })).data
const send = async (path, method, body, status, headers) =>
  (await call(path, { cookie, method, body, status, headers })).data

function evidence(test, observed) {
  console.log(JSON.stringify({ test, result: 'PASS', observed }))
}

const organizationDraft = (slug, overrides = {}) => ({
  name: 'Phase 7 ' + slug, email: 'phase7-' + slug + '@taraz.test', phone: '',
  parentId: null, budget: null, status: 'active', ...overrides,
})
const organizations = async () => (await read('/organizations')).items
const addOrganization = (slug, overrides) => send('/organizations', 'POST', organizationDraft(slug, overrides), 201)
const addProject = (orgId, budget = '1000.00', name = 'Phase 7 project') =>
  send('/organizations/' + orgId + '/projects', 'POST', { name, budget, active: true }, 201)
const addKey = (projectId, name = 'کلید آزمایش فاز ۷') =>
  send('/projects/' + projectId + '/keys', 'POST', { name, rpm: 60, expiresAt: null }, 201)
const topUp = (orgId, amount, operation = randomUUID()) =>
  send('/organizations/' + orgId + '/top-ups', 'POST',
    { amount, description: 'Phase 7 fixture' }, 201, { 'Idempotency-Key': operation })

async function scope(slug, wallet, budget = '1000.00') {
  const org = await addOrganization(slug)
  const project = await addProject(org.id, budget)
  await topUp(org.id, wallet)
  return { org, project, key: await addKey(project.id) }
}

function simulate(secret, input = {}, { id = randomUUID(), session = cookie, status = 200, extraHeaders } = {}) {
  return call('/simulator/requests', {
    cookie: session, method: 'POST', status,
    headers: { Authorization: 'Bearer ' + secret, 'Idempotency-Key': id, ...extraHeaders },
    body: { modelCode, promptTokens: 700, completionTokens: 0, latencyMs: 240, simulatedStatus: 200, ...input },
  })
}

async function ledger(orgId) {
  return (await read('/organizations/' + orgId + '/ledger')).items
}

async function verifyBalance(orgId, expected, deductions, amount) {
  const scope = await read('/organizations/' + orgId)
  assert.equal(scope.wallet, expected)
  const bills = (await ledger(orgId)).filter(row => row.type === 'UsageDeduction')
  assert.equal(bills.length, deductions)
  assert.ok(bills.every(row => row.amount === amount))
  return scope
}

async function assertRejected(secret, code, status, input = {}) {
  const id = randomUUID()
  const response = await simulate(secret, input, { id, status })
  assert.equal(response.data.error.code, code)
  assert.equal((await read('/reports/usage-logs?request=' + id)).items.length, 0)
}

async function regression() {
  assert.equal((await organizations()).length, 5, 'Expected freshly seeded phase 2 data')
  assert.equal((await read('/reports/usage-logs?limit=500')).items.length, 240)
  const noSession = await call('/dashboard/snapshot', { status: 401 })
  assert.equal(noSession.data.error.code, 'AUTH_REQUIRED')
  const secondCookie = await signIn()
  assert.notEqual(cookie, secondCookie)

  const parent = await addOrganization('parent', { name: "تیم O'Neil" })
  const child = await addOrganization('child', { parentId: parent.id })
  const project = await addProject(child.id)
  const savedChild = await read('/organizations/' + child.id)
  assert.equal(savedChild.parentId, parent.id)
  assert.equal((await read('/projects/' + project.id)).orgId, child.id)
  const duplicates = await send('/organizations', 'POST', organizationDraft('child'), 409)
  assert.equal(duplicates.error.code, 'DUPLICATE_EMAIL')
  await send('/organizations', 'POST', organizationDraft('missing', { parentId: '2147483647' }), 404)
  assert.equal((await read('/organizations/' + parent.id)).name, "تیم O'Neil")
  evidence('A01', 'Root, child and project persisted; duplicate and missing parent rejected')

  const reference = { promptTokens: 1500, completionTokens: 250 }
  const first = (await simulate(seedKey(1), reference)).data
  assert.equal(first.calculatedCost, '250.0000')
  assert.equal(first.chargedCost, '250.00')
  assert.equal(first.walletBalance, '4750.00')
  assert.equal(first.periodSpend, '850.00')
  const replay = (await simulate(seedKey(1), reference, { id: first.requestId })).data
  assert.equal(replay.replayed, true)
  assert.equal(replay.usageLogId, first.usageLogId)
  const conflict = await simulate(seedKey(1), { ...reference, promptTokens: 1501 }, { id: first.requestId, status: 409 })
  assert.equal(conflict.data.error.code, 'IDEMPOTENCY_CONFLICT')
  const matchingBill = async () => (await ledger(first.organizationId)).filter(row => row.logId === first.usageLogId)
  assert.deepEqual((await matchingBill()).map(row => [row.type, row.amount]), [['UsageDeduction', '250.00']])
  evidence('A02', '250.0000 calculated, 250.00 debited once, wallet 4750.00, project spend 850.00')

  await assertRejected(seedKey(11), 'KEY_REVOKED', 401)
  await assertRejected(seedKey(12), 'KEY_EXPIRED', 401)
  evidence('A03', 'Both revoked and expired keys returned 401 with zero new history rows')

  await assertRejected(seedKey(1), 'PROJECT_BUDGET_EXCEEDED', 409, reference)
  const alerts = (await read('/dashboard/alerts?org=' + first.organizationId)).items
  assert.equal(alerts.filter(item => item.kind === 'threshold_80' && item.spend === '850.00').length, 1)
  assert.equal(alerts.filter(item => item.kind === 'project_budget').length, 1)
  assert.equal((await read('/organizations/' + first.organizationId)).wallet, '4750.00')
  assert.equal((await matchingBill()).length, 1)
  evidence('A04', 'One budget rejection alert and no new debit')

  const credit = await scope('credit', '50.00')
  await assertRejected(credit.key.secret, 'CREDIT_INSUFFICIENT', 402)
  await verifyBalance(credit.org.id, '50.00', 0, '70.00')
  evidence('A05', '70.00 rejected against 50.00; balance preserved')

  for (const item of [
    { test: 'A06', slug: 'race-wallet', wallet: '100.00', budget: '1000.00',
      error: 'CREDIT_INSUFFICIENT', status: 402, after: '30.00' },
    { test: 'A07', slug: 'race-cap', wallet: '200.00', budget: '100.00',
      error: 'PROJECT_BUDGET_EXCEEDED', status: 409, after: '130.00' },
  ]) {
    const race = await scope(item.slug, item.wallet, item.budget)
    const keyB = await addKey(race.project.id)
    const [a, b] = await Promise.all([
      simulate(race.key.secret, {}, { status: [200, item.status] }),
      simulate(keyB.secret, {}, { session: secondCookie, status: [200, item.status] }),
    ])
    assert.deepEqual([a.status, b.status].sort((x, y) => x - y), [200, item.status])
    assert.equal([a, b].find(result => result.status !== 200).data.error.code, item.error)
    await verifyBalance(race.org.id, item.after, 1, '70.00')
    evidence(item.test, { debits: 1, balance: item.after, secondRequest: item.error })
  }

  await topUp(child.id, '1500.00')
  const key = await addKey(project.id)
  const model = (await read('/models')).items.find(item => item.code === modelCode)
  assert.ok(model)
  const pricingPath = '/models/' + model.id + '/pricing'
  await send(pricingPath, 'PATCH', { inputCostPer1K: '100.1234', outputCostPer1K: model.outputRate, deprecated: false }, 204)
  try {
    const changed = (await simulate(key.secret, { promptTokens: 1000 })).data
    assert.equal(changed.calculatedCost, '100.1234')
    assert.equal(changed.chargedCost, '100.12')
    assert.equal((await read('/reports/usage-logs?request=' + first.requestId)).items[0].inputRate, '100.0000')
    const audit = (await read('/models/' + model.id + '/pricing-history')).items
    assert.equal(audit.filter(row => row.beforeInput === '100.0000' && row.afterInput === '100.1234').length, 1)
    evidence('A08', 'Historical rate 100.0000 preserved; new 100.1234 calculated and 100.12 debited')
  } finally {
    await send(pricingPath, 'PATCH', { inputCostPer1K: model.inputRate, outputCostPer1K: model.outputRate, deprecated: model.deprecated }, 204)
  }

  const zero = await scope('zero', '70.00')
  await simulate(zero.key.secret)
  const suspended = await verifyBalance(zero.org.id, '0.00', 1, '70.00')
  assert.equal(suspended.status, 'suspended')
  assert.equal(suspended.suspensionReason, 'credit')
  assert.equal((await read('/dashboard/alerts?org=' + zero.org.id)).items.filter(item => item.kind === 'suspension').length, 1)
  const topUpID = randomUUID()
  const creditTopUp = await topUp(zero.org.id, '20.00', topUpID)
  assert.equal((await topUp(zero.org.id, '20.00', topUpID)).id, creditTopUp.id)
  assert.equal((await read('/organizations/' + zero.org.id)).status, 'active')
  const manual = await addOrganization('manual', { status: 'suspended' })
  await topUp(manual.id, '20.00')
  assert.equal((await read('/organizations/' + manual.id)).suspensionReason, 'manual')
  evidence('A13', 'Zero wallet suspended once; replay-safe top-up reactivated only the credit case')

  const rotated = await send('/keys/' + key.id + '/rotate', 'POST', undefined, 200)
  assert.notEqual(rotated.id, key.id)
  assert.ok(rotated.secret !== key.secret, 'Rotation must return a distinct secret')
  const keys = (await read('/projects/' + project.id + '/keys')).items
  assert.ok(keys.every(item => !Object.hasOwn(item, 'secret') && !Object.hasOwn(item, 'hash')))
  assert.equal(keys.find(item => item.id === key.id).revoked, true)
  assert.equal(keys.find(item => item.id === rotated.id).name, keys.find(item => item.id === key.id).name)
  await assertRejected(key.secret, 'KEY_REVOKED', 401)
  const failed = (await simulate(rotated.secret, { simulatedStatus: 500 })).data
  assert.equal(failed.chargedCost, '0.00')
  assert.equal(failed.outcome, 'upstream_failed')
  assert.equal((await ledger(child.id)).filter(item => item.logId === failed.usageLogId).length, 0)
  const delayed = randomUUID()
  await simulate(rotated.secret, {}, { id: delayed, status: 504, extraHeaders: { 'X-Taraz-Simulate-Response-Loss': '1' } })
  assert.equal((await simulate(rotated.secret, {}, { id: delayed })).data.replayed, true)
  evidence('A14', 'Rotation preserved the name and project; old key disabled and new key processed a request')

  const oddSearch = new URLSearchParams({ q: "متن O'Neil" })
  assert.equal((await read('/reports/usage-logs?' + oddSearch)).items.length, 0)
  await assertRejected(rotated.secret, 'INVALID_INPUT', 400, { promptTokens: -1 })
  const one = await read('/reports/usage-logs?limit=1')
  const next = await read('/reports/usage-logs?limit=1&cursor=' + encodeURIComponent(one.nextCursor))
  assert.notEqual(one.items[0].id, next.items[0].id)
  evidence('A16', 'Unicode/apostrophe preserved, negative tokens rejected, cursor advanced')

  for (const [format, mime, signature] of [
    ['xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'PK'],
    ['pdf', 'application/pdf', '%PDF-'],
  ]) {
    const file = await call('/reports/usage-logs/export/' + format + '?request=' + first.requestId, { cookie, binary: true })
    assert.equal(file.headers.get('content-type'), mime)
    assert.ok(file.headers.get('content-disposition')?.endsWith('.' + format + '"'))
    assert.equal(Buffer.from(file.data.subarray(0, signature.length)).toString(), signature)
  }
  await call('/reports/usage-logs/export/csv', { cookie, status: 404 })
  evidence('A17-exports', 'Filtered XLSX/PDF signatures and download headers; CSV route 404')

  const oldWindow = new URLSearchParams({ source: 'active', status: '200',
    to: new Date(Date.now() - 91 * 86_400_000).toISOString(), limit: '500' })
  const old = (await read('/reports/usage-logs?' + oldWindow)).items.find(row => row.keyPrefix === 'tz_sample_product')
  assert.ok(old, 'Expected an eligible active fixture request')
  const oldBillCount = () => ledger(old.orgId).then(items => items.filter(line => line.logId === old.id).length)
  assert.equal(await oldBillCount(), 1)
  const archived = await send('/maintenance/archive', 'POST', undefined, 200)
  assert.equal(archived.moved, 15)
  const cold = (await read('/reports/usage-logs?source=archive&request=' + old.requestId)).items
  assert.equal(cold.length, 1)
  assert.equal(cold[0].id, old.id)
  assert.equal(cold[0].charged, old.charged)
  const recaptured = await simulate(seedKey(3), {
    modelCode: old.modelCode, promptTokens: old.input, completionTokens: old.output,
    latencyMs: old.latency, simulatedStatus: old.status,
  }, { id: old.requestId })
  assert.equal(recaptured.data.replayed, true)
  assert.equal(recaptured.data.usageLogId, old.id)
  assert.equal(recaptured.data.chargedCost, old.charged)
  assert.equal(await oldBillCount(), 1)
  assert.equal((await send('/maintenance/archive', 'POST', undefined, 200)).moved, 0)
  evidence('A19', { archived: 15, replayed: true, matchingLedgerEntries: 1 })

  await call('/sessions/current', { cookie: secondCookie, method: 'DELETE', status: 204 })
  await call('/sessions/current', { cookie: secondCookie, status: 401 })
}

function summarize(name, results, concurrency) {
  const durations = results.map(result => result.ms).sort((a, b) => a - b)
  const at = ratio => Number(durations[Math.ceil(durations.length * ratio) - 1].toFixed(2))
  evidence(name, {
    samples: results.length, concurrency, asExpected: results.filter(result => result.status === 200).length,
    p50ms: at(0.5), p95ms: at(0.95),
  })
}

async function load() {
  const org = (await organizations()).find(item => item.email === 'phase7-benchmark@taraz.test')
  assert.ok(org, 'Install the 10,000-row benchmark fixture first')
  const project = (await read('/organizations/' + org.id + '/projects')).items[0]
  const report = '/reports/projects/' + project.id + '/usage?period=month'
  const historyParams = new URLSearchParams({ org: org.id, status: '500', q: 'phase7-load-model', limit: '50' })
  const history = '/reports/usage-logs?' + historyParams
  for (const [name, path, verify] of [
    ['LOAD-project-month', report, data => assert.equal(data.items[0].requestCount, 10_000)],
    ['LOAD-filtered-history', history, data => {
      assert.equal(data.items.length, 50)
      assert.ok(data.items.every(row => row.status === 500 && row.modelCode === 'phase7-load-model'))
    }],
  ]) {
    for (let i = 0; i < 3; i++) verify(await read(path))
    const results = []
    for (let i = 0; i < 24; i++) {
      const result = await call(path, { cookie })
      verify(result.data)
      results.push(result)
    }
    summarize(name, results, 1)
  }

  const shared = await scope('load-shared', '1000.00')
  const sharedKeys = [shared.key, ...await Promise.all(Array.from({ length: 5 }, () => addKey(shared.project.id)))]
  const distinct = []
  for (let i = 0; i < 6; i++) distinct.push(await scope('load-org-' + i, '1000.00'))
  const distinctKeys = distinct.map(item => item.key)
  for (const [name, keys] of [['LOAD-one-wallet', sharedKeys], ['LOAD-distinct-wallets', distinctKeys]]) {
    const results = []
    for (let wave = 0; wave < 4; wave++) {
      results.push(...await Promise.all(keys.map(item => simulate(item.secret, { promptTokens: 10 }))))
    }
    assert.ok(results.every(item => item.data.chargedCost === '1.00'))
    summarize(name, results, keys.length)
  }
  await verifyBalance(shared.org.id, '976.00', 24, '1.00')
  await Promise.all(distinct.map(item => verifyBalance(item.org.id, '996.00', 4, '1.00')))
  evidence('LOAD-ledger', '48 one-toman deductions, one wallet at 976.00 and six at 996.00')
}

console.log(JSON.stringify({ node: process.version, mode, startedAtUtc: new Date().toISOString() }))
if (mode === 'login') {
  evidence('demo-operator-login', 'HTTP 201 and a session cookie')
} else {
  await (mode === 'regression' ? regression() : load())
}
await call('/sessions/current', { cookie, method: 'DELETE', status: 204 })
