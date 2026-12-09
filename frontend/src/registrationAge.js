/** Age on the church's current calendar date (both dates are YYYY-MM-DD). */
export function ageOnDate(birthDate, currentDate) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(birthDate || '') || !/^\d{4}-\d{2}-\d{2}$/.test(currentDate || '')) return null
  const [birthYear, birthMonth, birthDay] = birthDate.split('-').map(Number)
  const [year, month, day] = currentDate.split('-').map(Number)
  if (birthDate > currentDate) return -1
  return year - birthYear - (month < birthMonth || (month === birthMonth && day < birthDay) ? 1 : 0)
}
