export const MIN_CODE_LENGTH = 6
export const MAX_CODE_LENGTH = 32
export const DEFAULT_CODE_LENGTH = 12
const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'

export function normalizeCode(value) {
  return value.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, MAX_CODE_LENGTH)
}

export function randomCode(length = DEFAULT_CODE_LENGTH) {
  if (!Number.isInteger(length) || length < MIN_CODE_LENGTH || length > MAX_CODE_LENGTH) {
    throw new RangeError('La longitud del código debe estar entre 6 y 32.')
  }
  const result = []
  const bytes = new Uint8Array(length)
  while (result.length < length) {
    globalThis.crypto.getRandomValues(bytes)
    for (const byte of bytes) {
      if (byte < 252) result.push(ALPHABET[byte % ALPHABET.length])
      if (result.length === length) break
    }
  }
  return result.join('')
}
