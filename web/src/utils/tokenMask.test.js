import { describe, expect, it } from 'vitest'
import { maskToken } from './tokenMask'

describe('maskToken', () => {
  it('returns em-dash for missing or non-string tokens', () => {
    expect(maskToken()).toBe('—')
    expect(maskToken(null)).toBe('—')
    expect(maskToken('')).toBe('—')
    expect(maskToken(12345)).toBe('—')
  })

  it('masks short tokens (<= 8 chars) to 4 characters plus ellipsis', () => {
    expect(maskToken('abcd')).toBe('abcd…')
    expect(maskToken('12345678')).toBe('1234…')
  })

  it('masks longer tokens (> 8 chars) to 8 characters plus ellipsis', () => {
    expect(maskToken('123456789')).toBe('12345678…')
    expect(maskToken('dGhpcyBpcyBhIHRva2Vu')).toBe('dGhpcyBp…')
  })
})
