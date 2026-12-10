export const CODE_LENGTH = 32
const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'

export function normalizeCode(value) {
  return value.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, CODE_LENGTH)
}

export function randomCode() {
  const result = []
  const bytes = new Uint8Array(CODE_LENGTH)
  while (result.length < CODE_LENGTH) {
    globalThis.crypto.getRandomValues(bytes)
    for (const byte of bytes) {
      if (byte < 252) result.push(ALPHABET[byte % ALPHABET.length])
      if (result.length === CODE_LENGTH) break
    }
  }
  return result.join('')
}
