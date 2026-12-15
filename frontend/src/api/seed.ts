import { DAY_MS, monthKey } from '@/lib/format'
import type { ApiKey, CreditEntry, DemoState, Model, Organization, Project, UsageLog } from './types'

export const MAIN_ORG = 'org-main'
export const MAIN_KEY = 'key-main'
export const MAIN_MODEL = 'model-gpt'

export function costs(input: number, output: number, inputRate: number, outputRate: number) {
  const numerator = BigInt(input) * BigInt(inputRate) + BigInt(output) * BigInt(outputRate)
  return {
    calculated: Number((numerator + 500n) / 1000n),
    charged: Number((numerator + 50000n) / 100000n),
  }
}

export function seedDemo(now: Date): DemoState {
  const past = (days: number, minutes = 0) => new Date(now.getTime() - days * DAY_MS - minutes * 60_000).toISOString()
  const future = (days: number) => new Date(now.getTime() + days * DAY_MS).toISOString()
  const organizations: Organization[] = [
    { id: MAIN_ORG, name: 'استودیو مدار', parentId: null, wallet: 12845000, budget: 8500000 },
    { id: 'org-platform', name: 'تیم زیرساخت', parentId: MAIN_ORG, wallet: 4115000, budget: 9500000 },
    { id: 'org-lab', name: 'آزمایشگاه مدل‌ها', parentId: MAIN_ORG, wallet: 6270000, budget: 7200000 },
    { id: 'org-quota', name: 'تیم آزمایشی سهمیه', parentId: null, wallet: 9000000, budget: 2000000 },
    { id: 'org-credit', name: 'تیم آزمایشی اعتبار', parentId: null, wallet: 1200, budget: 10000000 },
    { id: 'org-reference', name: 'آوند', parentId: null, wallet: 500000, budget: 1000000 },
  ].map((org, index) => ({ ...org, email: `team${index + 1}@taraz.test`, phone: '', status: 'active', suspensionReason: null, createdAt: past(152) }))

  const projects: Project[] = [
    { id: 'pr-support', orgId: MAIN_ORG, name: 'دستیار پشتیبانی', budget: 6000000, active: true },
    { id: 'pr-content', orgId: MAIN_ORG, name: 'تولید محتوا', budget: 3500000, active: true },
    { id: 'pr-review', orgId: MAIN_ORG, name: 'تحلیل بازخورد', budget: 2000000, active: true },
    { id: 'pr-sdk', orgId: 'org-platform', name: 'کیت توسعه', budget: 4200000, active: true },
    { id: 'pr-proxy', orgId: 'org-platform', name: 'درگاه API', budget: 2800000, active: true },
    { id: 'pr-lab', orgId: 'org-lab', name: 'ارزیابی مدل‌ها', budget: 4000000, active: true },
    { id: 'pr-rag', orgId: 'org-lab', name: 'جست‌وجوی معنایی', budget: 2500000, active: true },
    { id: 'pr-quota', orgId: 'org-quota', name: 'پروژه با سقف محدود', budget: 5000, active: true },
    { id: 'pr-credit', orgId: 'org-credit', name: 'آزمون کمبود اعتبار', budget: 9000000, active: true },
    { id: 'pr-legacy', orgId: MAIN_ORG, name: 'پردازش قدیمی', budget: 800000, active: false },
    { id: 'pr-reference', orgId: 'org-reference', name: 'چت پشتیبانی', budget: 100000, active: true },
  ]

  const models: Model[] = [
    { id: MAIN_MODEL, code: 'gpt-4.1-mini', name: 'GPT-4.1 Mini', provider: 'OpenAI', inputRate: 880000, outputRate: 3200000, deprecated: false, tone: 'violet' },
    { id: 'model-claude', code: 'claude-3.7-sonnet', name: 'Claude 3.7 Sonnet', provider: 'Anthropic', inputRate: 3100000, outputRate: 9600000, deprecated: false, tone: 'amber' },
    { id: 'model-gemini', code: 'gemini-2.5-flash', name: 'Gemini 2.5 Flash', provider: 'Google', inputRate: 540000, outputRate: 2700000, deprecated: false, tone: 'blue' },
    { id: 'model-deepseek', code: 'deepseek-v3', name: 'DeepSeek V3', provider: 'DeepSeek', inputRate: 610000, outputRate: 1650000, deprecated: false, tone: 'mint' },
    { id: 'model-llama', code: 'llama-3.3-70b', name: 'Llama 3.3 70B', provider: 'Meta', inputRate: 390000, outputRate: 1020000, deprecated: true, tone: 'rose' },
  ]

  const names: Record<string, [string, string]> = {
    'pr-support': [MAIN_KEY, 'کلید دستیار'], 'pr-quota': ['key-quota', 'آزمون سقف بودجه'],
    'pr-credit': ['key-credit', 'آزمون اعتبار'], 'pr-reference': ['key-reference', 'کلید چت پشتیبانی آوند'],
  }
  const keys: ApiKey[] = projects.map((project, index) => {
    const [id, name] = names[project.id] ?? [`key-${project.id}`, `${project.name} · اصلی`]
    return {
      id, name, projectId: project.id, prefix: `tz_demo_${(0x1b2a + index * 739).toString(16)}`,
      hash: (index + 1).toString(16).padStart(64, '0'), rpm: 60, expiresAt: future(55), revoked: false, createdAt: past(139),
    }
  })
  for (const extra of [
    { id: 'key-revoked', name: 'نمونهٔ ابطال‌شده', revoked: true },
    { id: 'key-expired', name: 'نمونهٔ منقضی', expiresAt: past(3) },
    { id: 'key-idle', name: 'کلید راکد تیم محصول' },
    { id: 'key-rate', name: 'کلید تست محدودیت نرخ', rpm: 1 },
    { id: 'key-rollover', name: 'کلید تست چرخش' },
  ]) {
    const sequence = keys.length + 1
    keys.push({
      id: extra.id, projectId: 'pr-support', name: extra.name, prefix: `tz_demo_${(0x9e12 + sequence * 37).toString(16)}`,
      hash: sequence.toString(16).padStart(64, '0'), rpm: extra.rpm ?? 60, revoked: extra.revoked ?? false,
      expiresAt: extra.expiresAt ?? null, createdAt: past(44),
    })
  }

  const logs: UsageLog[] = []
  const volumes = [7, 4, 9, 5, 11, 4, 6, 10, 5, 8, 6, 3, 8, 9, 6, 5]
  for (let day = 0; day < 40; day++) {
    for (let slot = 0; slot < volumes[day % volumes.length]; slot++) {
      const index = logs.length + 1
      const projectIndex = slot % 5 < 3 ? (day + slot) % 3 : 3 + (day + slot) % 4
      const model = models[(index * 3 + day) % models.length]
      const project = projects[projectIndex]
      const key = keys[projectIndex]
      const input = 480 + (index * 311 + day * 113) % 3400
      const output = 140 + (index * 57 + day * 13) % 940
      const status = index % 17 === 0 ? 500 : index % 13 === 0 ? 429 : 200
      const requestedAt = past(day, slot * 19 + 2)
      logs.push({
        id: `log-${4100 + index}`, requestId: `seed-${4100 + index}`, keyId: key.id, orgId: project.orgId, projectId: project.id, modelId: model.id,
        input, output, inputRate: model.inputRate, outputRate: model.outputRate,
        ...(status === 200 ? costs(input, output, model.inputRate, model.outputRate) : { calculated: 0, charged: 0 }),
        latency: 190 + (index * 181 % 610) + (model.id === 'model-claude' ? 450 : 0), status, requestedAt,
      })
      if (day < 3 && slot < 4) logs.push({ ...logs.at(-1)!, id: `log-old-${index}`, requestId: `seed-old-${index}`, requestedAt: past(111 + 5 * day, slot * 9) })
    }
  }

  const referenceModel: Model = {
    id: 'model-reference', code: 'taraz-reference', name: 'مدل نمونهٔ آوند', provider: 'Taraz Demo',
    inputRate: 1000000, outputRate: 4000000, deprecated: false, tone: 'violet',
  }
  models.push(referenceModel)
  logs.push({
    id: 'log-reference-opening', requestId: 'seed-reference-opening', keyId: 'key-reference',
    orgId: 'org-reference', projectId: 'pr-reference', modelId: referenceModel.id,
    input: 6000, output: 0, inputRate: referenceModel.inputRate, outputRate: referenceModel.outputRate,
    ...costs(6000, 0, referenceModel.inputRate, referenceModel.outputRate),
    latency: 240, status: 200, requestedAt: now.toISOString(),
  })

  const ledger: CreditEntry[] = []
  for (const org of organizations) {
    const chargedLogs = logs.filter(log => log.orgId === org.id && log.status === 200)
      .sort((a, b) => a.requestedAt.localeCompare(b.requestedAt))
    let balance = org.wallet + chargedLogs.reduce((total, log) => total + log.charged, 0)
    ledger.push({ id: `credit-${org.id}`, orgId: org.id, logId: null, kind: 'top_up', amount: balance, balance, note: 'شارژ آغازین دمو', createdAt: past(145) })
    for (const log of chargedLogs) {
      balance -= log.charged
      ledger.push({ id: `credit-${log.id}`, orgId: org.id, logId: log.id, kind: 'deduction', amount: log.charged, balance, note: 'هزینهٔ مصرف API', createdAt: log.requestedAt })
    }
  }

  return {
    version: 1, organizations, projects, keys, models, logs, archive: [], ledger, receipts: {},
    alerts: [{ id: 'alert-quota-sample', kind: 'project_budget', orgId: MAIN_ORG, projectId: 'pr-support', month: monthKey(past(33)), createdAt: past(33), read: false }],
    pricing: [{ id: 'price-initial', modelId: MAIN_MODEL, beforeInput: 800000, beforeOutput: 2990000, afterInput: models[0].inputRate, afterOutput: models[0].outputRate, createdAt: past(147) }],
  }
}
