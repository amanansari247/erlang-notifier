import { DEFAULT_API_BASE_URL, STORAGE_KEYS } from '../constants/api'
import { normalizeBaseUrl } from '../services/api/client'

export const DEFAULT_TIMEOUT_MS = 15000

function readStoredString(key, fallback) {
  try {
    const value = localStorage.getItem(key)
    return value !== null ? value : fallback
  } catch {
    return fallback
  }
}

function readStoredNumber(key, fallback) {
  try {
    const raw = localStorage.getItem(key)
    if (raw === null) return fallback
    const parsed = Number(raw)
    return Number.isFinite(parsed) && parsed >= 1000 ? parsed : fallback
  } catch {
    return fallback
  }
}

function readStoredBool(key, fallback) {
  try {
    const raw = localStorage.getItem(key)
    if (raw === null) return fallback
    return raw === 'true'
  } catch {
    return fallback
  }
}

function readSessionApiKey() {
  try {
    return sessionStorage.getItem(STORAGE_KEYS.API_KEY_SESSION) || ''
  } catch {
    return ''
  }
}

export function loadConnectionConfig() {
  return {
    baseUrl: normalizeBaseUrl(readStoredString(STORAGE_KEYS.API_BASE_URL, DEFAULT_API_BASE_URL)),
    apiKey: readSessionApiKey(),
    requestTimeoutMs: readStoredNumber(STORAGE_KEYS.REQUEST_TIMEOUT_MS, DEFAULT_TIMEOUT_MS),
    autoRefreshHealth: readStoredBool(STORAGE_KEYS.AUTO_REFRESH_HEALTH, true),
  }
}

export function saveBaseUrl(value) {
  const normalized = normalizeBaseUrl(value)
  try {
    localStorage.setItem(STORAGE_KEYS.API_BASE_URL, normalized)
  } catch {
    // ignore storage quota errors
  }
  return normalized
}

export function saveApiKey(value) {
  try {
    if (value) {
      sessionStorage.setItem(STORAGE_KEYS.API_KEY_SESSION, value)
    } else {
      sessionStorage.removeItem(STORAGE_KEYS.API_KEY_SESSION)
    }
  } catch {
    // ignore storage errors
  }
  return value
}

export function saveRequestTimeoutMs(value) {
  const num = Math.max(1000, Math.min(120000, Number(value) || DEFAULT_TIMEOUT_MS))
  try {
    localStorage.setItem(STORAGE_KEYS.REQUEST_TIMEOUT_MS, String(num))
  } catch {
    // ignore
  }
  return num
}

export function saveAutoRefreshHealth(value) {
  const bool = Boolean(value)
  try {
    localStorage.setItem(STORAGE_KEYS.AUTO_REFRESH_HEALTH, String(bool))
  } catch {
    // ignore
  }
  return bool
}

export function resetConnectionStorage() {
  try {
    localStorage.removeItem(STORAGE_KEYS.API_BASE_URL)
    localStorage.removeItem(STORAGE_KEYS.REQUEST_TIMEOUT_MS)
    localStorage.removeItem(STORAGE_KEYS.AUTO_REFRESH_HEALTH)
    sessionStorage.removeItem(STORAGE_KEYS.API_KEY_SESSION)
  } catch {
    // ignore storage errors
  }
  return {
    baseUrl: DEFAULT_API_BASE_URL,
    apiKey: '',
    requestTimeoutMs: DEFAULT_TIMEOUT_MS,
    autoRefreshHealth: true,
  }
}
