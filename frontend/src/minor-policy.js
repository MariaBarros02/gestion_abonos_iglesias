export function policyAt(policies, localDateTime) {
  if (!localDateTime) return null
  const moment = new Date(localDateTime).getTime()
  if (!Number.isFinite(moment)) return null
  return [...policies].sort((a, b) =>
    new Date(b.publicada).getTime() - new Date(a.publicada).getTime() || b.id - a.id,
  ).find(item => new Date(item.publicada).getTime() <= moment) || null
}
