/** Pure presentation helpers; financial aggregation is exclusively server-side. */
import { formatMoney } from './money.js'
const iso = date => date.toISOString().slice(0, 10)
const day = (date, offset) => new Date(date.getTime() + offset * 86400000)
const monday = date => day(date, -((date.getUTCDay() + 6) % 7))
export function periodRange(key, today = new Date(), zone = 'America/Bogota') {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit',
  }).formatToParts(today)
  const get = name => Number(parts.find(part => part.type === name)?.value)
  const year = get('year')
  const month = get('month') - 1
  const current = new Date(Date.UTC(year, month, get('day')))
  const startMonth = new Date(Date.UTC(year, month, 1))
  let from = startMonth
  let to = current
  switch (key) {
    case 'hoy': from = current; break
    case '7d': from = day(current, -6); break
    case '30d': from = day(current, -29); break
    case 'mes_anterior':
      from = new Date(Date.UTC(year, month - 1, 1))
      to = day(startMonth, -1)
      break
    case 'trimestre': from = new Date(Date.UTC(year, Math.floor(month / 3) * 3, 1)); break
    case 'ano': from = new Date(Date.UTC(year, 0, 1)); break
    case 'historico': from = new Date(Date.UTC(2000, 0, 1)); break
    case 'este_mes': break
    default: break
  }
  return { desde: iso(from), hasta: iso(to) }
}
export const periodOptions = [
  { value: 'hoy', label: 'Hoy' },
  { value: '7d', label: 'Últimos 7 días' },
  { value: '30d', label: 'Últimos 30 días' },
  { value: 'este_mes', label: 'Este mes' },
  { value: 'mes_anterior', label: 'Mes anterior' },
  { value: 'trimestre', label: 'Este trimestre' },
  { value: 'ano', label: 'Este año' },
  { value: 'historico', label: 'Histórico completo' },
  { value: 'personalizado', label: 'Periodo personalizado' },
]
export function cop(amount, currency = 'COP') {
  if (amount === null || amount === undefined || amount === '') return '—'
  // numeric(18,2): formatear COP como texto evita pérdida de precisión por floats.
  if (currency === 'COP') {
    const formatted = formatMoney(String(amount))
    return formatted ? `$ ${formatted}` : '—'
  }
  return new Intl.NumberFormat('es-CO', {
    style: 'currency', currency, minimumFractionDigits: 2, maximumFractionDigits: 2,
  }).format(amount)
}
export function ratio(numerator, denominator) {
  return Number(denominator) > 0 ? 100 * Number(numerator) / Number(denominator) : null
}
export function shortDate(value) {
  if (!value) return '—'
  return String(value).slice(0, 10)
}
