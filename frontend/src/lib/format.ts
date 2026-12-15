const timeZone = 'Asia/Tehran'
const numberFormat = new Intl.NumberFormat('fa-IR')
const dayFormat = new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' })
const dateFormat = new Intl.DateTimeFormat('fa-IR', { timeZone, year: 'numeric', month: 'short', day: 'numeric' })
const timeFormat = new Intl.DateTimeFormat('fa-IR', { timeZone, hour: '2-digit', minute: '2-digit', hourCycle: 'h23' })
const monthFormat = new Intl.DateTimeFormat('fa-IR-u-ca-gregory', { timeZone, year: 'numeric', month: 'long' })
const compactFormat = new Intl.NumberFormat('fa-IR', { notation: 'compact', maximumFractionDigits: 1 })
export const DAY_MS = 86_400_000

export const n = (value: number) => numberFormat.format(value)
export const compact = (value: number) => compactFormat.format(value)
export const dayKey = (value: Date | string = new Date()) => dayFormat.format(new Date(value))
export const monthKey = (value: Date | string = new Date()) => dayKey(value).slice(0, 7)
export const date = (value: Date | string) => dateFormat.format(new Date(value))
export const time = (value: Date | string) => timeFormat.format(new Date(value))
export const monthLabel = (value: string) => monthFormat.format(new Date(`${value}-15T12:00:00Z`))
export function fixedUnits(units: number | bigint, places = 2) {
  const sign = units < 0 ? '-' : ''
  const digits = String(units).slice(sign.length).padStart(places + 1, '0')
  return sign + digits.slice(0, -places) + '.' + digits.slice(-places)
}

function fixedAmount(units: number | bigint, places: number, precise: boolean) {
  const [whole, fixedFraction] = fixedUnits(units, places).split('.')
  const localizedWhole = numberFormat.format(BigInt(whole))
  const fraction = precise ? fixedFraction : fixedFraction.replace(/0+$/, '')
  const localizedFraction = Array.from(fraction, digit => n(Number(digit))).join('')
  const sign = whole === '-0' ? '−' : ''
  return sign + localizedWhole + (localizedFraction ? '٫' + localizedFraction : '')
}

export const money = (cents: number | bigint, precise = false) => fixedAmount(cents, 2, precise)
export const rate = (units: number | bigint) => fixedAmount(units, 4, true)
export const pct = (part: number, whole: number) => whole > 0 ? Math.round(part / whole * 100) : 0

export function parseAmount(text: string, decimalPlaces: number, max: number) {
  const normalized = text.trim().replace(/[۰-۹]/g, c => String(c.charCodeAt(0) - 1776))
    .replace(/[٠-٩]/g, c => String(c.charCodeAt(0) - 1632)).replace(/[٬,]/g, '').replace('٫', '.')
  if (!/^\d+(\.\d+)?$/.test(normalized)) return null
  const [whole, fraction = ''] = normalized.split('.')
  if (fraction.length > decimalPlaces || whole.length > 14) return null
  const value = Number(whole + fraction.padEnd(decimalPlaces, '0'))
  return Number.isSafeInteger(value) && value <= max ? value : null
}

export function recentDays(count: number, now = new Date()) {
  const today = Date.parse(`${dayKey(now)}T12:00:00Z`)
  return Array.from({ length: count }, (_, index) => new Date(today - (count - index - 1) * DAY_MS).toISOString().slice(0, 10))
}
