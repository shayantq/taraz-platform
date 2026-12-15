import { describe, expect, it } from 'vitest'
import { dayKey, money, monthKey, parseAmount, rate } from '@/lib/format'

describe('demo locale boundaries', () => {
  it('uses Tehran for the Gregorian daily and monthly keys', () => {
    expect(dayKey('2026-11-30T20:35:00Z')).toBe('2026-12-01')
    expect(monthKey('2026-11-30T20:29:59Z')).toBe('2026-11')
  })

  it('accepts Persian digits without discarding fractional precision', () => {
    expect(parseAmount('۱٬۲۳۴٫۵۰', 2, 200_000)).toBe(123450)
    expect(parseAmount('۱٫۲۳۴', 2, 200_000)).toBeNull()
  })

  it('formats minor units without rounding away the final digit', () => {
    expect(money(Number.MAX_SAFE_INTEGER, true)).toBe('۹۰٬۰۷۱٬۹۹۲٬۵۴۷٬۴۰۹٫۹۱')
    expect(rate(500001)).toBe('۵۰٫۰۰۰۱')
  })
})
