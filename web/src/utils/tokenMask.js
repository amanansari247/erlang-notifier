/**
 * Redacts a device token to an 8-character prefix so complete tokens
 * are not exposed unnecessarily in UI tables, logs, or feedback banners.
 */
export function maskToken(token) {
  if (!token || typeof token !== 'string') return '—'
  if (token.length <= 8) return `${token.slice(0, 4)}…`
  return `${token.slice(0, 8)}…`
}
