import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { DEFAULT_API_BASE_URL, STORAGE_KEYS } from '../constants/api'
import { apiRequest, createApiClient, normalizeBaseUrl } from '../services/api/client'
import { BackendConnectionContext } from './BackendConnectionContext'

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

export function BackendConnectionProvider({ children }) {
  const [baseUrl, setBaseUrlState] = useState(() =>
    normalizeBaseUrl(readStoredString(STORAGE_KEYS.API_BASE_URL, DEFAULT_API_BASE_URL))
  )
  const [apiKey, setApiKeyState] = useState(() => readSessionApiKey())
  const [requestTimeoutMs, setRequestTimeoutMsState] = useState(() =>
    readStoredNumber(STORAGE_KEYS.REQUEST_TIMEOUT_MS, 15000)
  )
  const [autoRefreshHealth, setAutoRefreshHealthState] = useState(() =>
    readStoredBool(STORAGE_KEYS.AUTO_REFRESH_HEALTH, true)
  )

  const [health, setHealth] = useState(null)
  const [healthStatus, setHealthStatus] = useState('checking')
  const [healthError, setHealthError] = useState(null)
  const [lastCheckedAt, setLastCheckedAt] = useState(null)
  const [healthLatencyMs, setHealthLatencyMs] = useState(null)
  const healthSeqRef = useRef(0)
  const healthAbortRef = useRef(null)

  const api = useMemo(
    () => createApiClient(() => ({ baseUrl, apiKey, timeoutMs: requestTimeoutMs })),
    [baseUrl, apiKey, requestTimeoutMs]
  )

  const setBaseUrl = useCallback((value) => {
    const normalized = normalizeBaseUrl(value)
    setBaseUrlState(normalized)
    try {
      localStorage.setItem(STORAGE_KEYS.API_BASE_URL, normalized)
    } catch {
      // ignore storage quota errors
    }
  }, [])

  const setApiKey = useCallback((value) => {
    setApiKeyState(value)
    try {
      if (value) {
        sessionStorage.setItem(STORAGE_KEYS.API_KEY_SESSION, value)
      } else {
        sessionStorage.removeItem(STORAGE_KEYS.API_KEY_SESSION)
      }
    } catch {
      // ignore storage errors
    }
  }, [])

  const setRequestTimeoutMs = useCallback((value) => {
    const num = Math.max(1000, Math.min(120000, Number(value) || 15000))
    setRequestTimeoutMsState(num)
    try {
      localStorage.setItem(STORAGE_KEYS.REQUEST_TIMEOUT_MS, String(num))
    } catch {
      // ignore
    }
  }, [])

  const setAutoRefreshHealth = useCallback((value) => {
    const bool = Boolean(value)
    setAutoRefreshHealthState(bool)
    try {
      localStorage.setItem(STORAGE_KEYS.AUTO_REFRESH_HEALTH, String(bool))
    } catch {
      // ignore
    }
  }, [])

  const resetConfig = useCallback(() => {
    setBaseUrlState(DEFAULT_API_BASE_URL)
    setApiKeyState('')
    setRequestTimeoutMsState(15000)
    setAutoRefreshHealthState(true)
    try {
      localStorage.removeItem(STORAGE_KEYS.API_BASE_URL)
      localStorage.removeItem(STORAGE_KEYS.REQUEST_TIMEOUT_MS)
      localStorage.removeItem(STORAGE_KEYS.AUTO_REFRESH_HEALTH)
      sessionStorage.removeItem(STORAGE_KEYS.API_KEY_SESSION)
    } catch {
      // ignore storage errors
    }
  }, [])

  const refreshHealth = useCallback(
    async (override) => {
      const seq = ++healthSeqRef.current
      healthAbortRef.current?.abort()
      const controller = new AbortController()
      healthAbortRef.current = controller

      setHealthStatus((prev) => (prev === 'connected' ? 'connected' : 'checking'))
      try {
        const res = override
          ? await apiRequest({
              baseUrl: override.baseUrl !== undefined ? normalizeBaseUrl(override.baseUrl) : baseUrl,
              method: 'GET',
              path: '/health',
              timeoutMs: override.timeoutMs ?? requestTimeoutMs,
              signal: controller.signal,
            })
          : await api.getHealth({ signal: controller.signal })
        if (seq !== healthSeqRef.current) {
          return { ok: false, stale: true }
        }
        setHealth(res.data)
        setHealthStatus('connected')
        setHealthError(null)
        setHealthLatencyMs(res.durationMs)
        setLastCheckedAt(new Date())
        return { ok: true, data: res.data, durationMs: res.durationMs }
      } catch (err) {
        if (seq !== healthSeqRef.current || err.code === 'aborted') {
          return { ok: false, stale: true, error: err }
        }
        setHealthStatus('disconnected')
        setHealthError(err.message || 'Backend unreachable')
        setHealthLatencyMs(err.durationMs ?? null)
        setLastCheckedAt(new Date())
        return { ok: false, error: err }
      }
    },
    [api, baseUrl, requestTimeoutMs]
  )

  useEffect(() => {
    let active = true
    Promise.resolve().then(() => {
      if (active) refreshHealth()
    })
    return () => {
      active = false
      healthSeqRef.current += 1
      healthAbortRef.current?.abort()
    }
  }, [refreshHealth])

  useEffect(() => {
    if (!autoRefreshHealth) return undefined
    const id = setInterval(() => {
      refreshHealth()
    }, 30000)
    return () => clearInterval(id)
  }, [autoRefreshHealth, refreshHealth])

  const value = useMemo(
    () => ({
      api,
      baseUrl,
      setBaseUrl,
      apiKey,
      setApiKey,
      requestTimeoutMs,
      setRequestTimeoutMs,
      autoRefreshHealth,
      setAutoRefreshHealth,
      health,
      healthStatus,
      healthError,
      healthLatencyMs,
      lastCheckedAt,
      refreshHealth,
      resetConfig,
      effectiveTargetLabel: baseUrl ? baseUrl : 'Same-origin proxy (/v1, /health, /metrics)',
    }),
    [
      api,
      baseUrl,
      setBaseUrl,
      apiKey,
      setApiKey,
      requestTimeoutMs,
      setRequestTimeoutMs,
      autoRefreshHealth,
      setAutoRefreshHealth,
      health,
      healthStatus,
      healthError,
      healthLatencyMs,
      lastCheckedAt,
      refreshHealth,
      resetConfig,
    ]
  )

  return <BackendConnectionContext.Provider value={value}>{children}</BackendConnectionContext.Provider>
}
