import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { STORAGE_KEYS } from '../constants/api'
import {
  DEFAULT_TIMEOUT_MS,
  loadConnectionConfig,
  resetConnectionStorage,
  saveApiKey,
  saveBaseUrl,
} from './connectionStorage'

function createMemoryStorage() {
  const store = new Map()
  return {
    getItem: (key) => (store.has(key) ? store.get(key) : null),
    setItem: (key, value) => store.set(key, String(value)),
    removeItem: (key) => store.delete(key),
  }
}

describe('connectionStorage', () => {
  beforeEach(() => {
    vi.stubGlobal('localStorage', createMemoryStorage())
    vi.stubGlobal('sessionStorage', createMemoryStorage())
  })

  afterEach(() => {
    vi.unstubAllGlobals()
  })

  it('defaults baseUrl to empty string for same-origin Vite proxy', () => {
    expect(loadConnectionConfig()).toEqual({
      baseUrl: '',
      apiKey: '',
      requestTimeoutMs: DEFAULT_TIMEOUT_MS,
      autoRefreshHealth: true,
    })
  })

  it('persists and restores custom baseUrl across reloads without stripping it', () => {
    const saved = saveBaseUrl('  https://api.example.com///  ')
    expect(saved).toBe('https://api.example.com')
    expect(localStorage.getItem(STORAGE_KEYS.API_BASE_URL)).toBe('https://api.example.com')

    expect(loadConnectionConfig().baseUrl).toBe('https://api.example.com')
  })

  it('resets stored settings and restores default proxy behavior', () => {
    saveBaseUrl('http://localhost:8081')
    saveApiKey('secret-key')

    const defaults = resetConnectionStorage()

    expect(defaults.baseUrl).toBe('')
    expect(defaults.apiKey).toBe('')
    expect(localStorage.getItem(STORAGE_KEYS.API_BASE_URL)).toBeNull()
    expect(sessionStorage.getItem(STORAGE_KEYS.API_KEY_SESSION)).toBeNull()
    expect(loadConnectionConfig().baseUrl).toBe('')
  })
})
