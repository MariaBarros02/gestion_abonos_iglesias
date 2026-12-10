/** Convert a Colombian currency entry to the decimal string expected by the API. */
export function parseMoney(value, allowZero = false) {
  const input = String(value ?? '').trim().replace(/\s/g, '').replace(/^\$|COP$/gi, '')
  if (!input) return ''
  if (!/^[\d.,]+$/.test(input)) return null

  let whole = input
  let fraction = ''
  if (input.includes(',')) {
    const comma = input.lastIndexOf(',')
    if (input.indexOf(',') !== comma || input.slice(comma + 1).length > 2) return null
    whole = input.slice(0, comma)
    fraction = input.slice(comma + 1)
    if (fraction && !/^\d{1,2}$/.test(fraction)) return null
    if (whole.includes('.') && !/^\d{1,3}(\.\d{3})+$/.test(whole)) return null
    whole = whole.replaceAll('.', '')
  } else if (input.includes('.')) {
    if (/^\d{1,3}(\.\d{3})+$/.test(input)) whole = input.replaceAll('.', '')
    else if (/^\d+\.\d{1,2}$/.test(input)) [whole, fraction] = input.split('.')
    else return null
  }
  if (!/^\d+$/.test(whole)) return null
  whole = whole.replace(/^0+(?=\d)/, '')
  if (whole.length > 16) return null // numeric(18,2)
  fraction = fraction.padEnd(2, '0')
  if (!allowZero && Number(whole) === 0 && fraction === '00') return null
  return `${whole}.${fraction}`
}

export function formatMoney(value) {
  const decimal = parseMoney(value, true)
  if (decimal === null || decimal === '') return ''
  const [whole, fraction] = decimal.split('.')
  return `${whole.replace(/\B(?=(\d{3})+(?!\d))/g, '.').replace(/^0+(?=\d)/, '')},${fraction}`
}
