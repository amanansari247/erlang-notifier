import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { apiRequest, createApiClient, normalizeBaseUrl } from '../services/api/client'
import { BackendConnectionContext } from './BackendConnectionContext'
import {
  loadConnectionConfig,
  resetConnectionStorage,
  saveApiKey,
  saveAutoRefreshHealth,
  saveBaseUrl,
  saveRequestTimeoutMs,
} from './connectionStorage'

export function BackendConnectionProvider({ children }) {
  const [baseUrl, setBaseUrlState] = useState(() => loadConnectionConfig().baseUrl)
  const [apiKey, setApiKeyState] = useState(() => loadConnectionConfig().apiKey)
  const [requestTimeoutMs, setRequestTimeoutMsState] = useState(() => loadConnectionConfig().requestTimeoutMs)
  const [autoRefreshHealth, setAutoRefreshHealthState] = useState(() => loadConnectionConfig().autoRefreshHealth)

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
    setBaseUrlState(saveBaseUrl(value))
  }, [])

  const setApiKey = useCallback((value) => {
    setApiKeyState(saveApiKey(value))
  }, [])

  const setRequestTimeoutMs = useCallback((value) => {
    setRequestTimeoutMsState(saveRequestTimeoutMs(value))
  }, [])

  const setAutoRefreshHealth = useCallback((value) => {
    setAutoRefreshHealthState(saveAutoRefreshHealth(value))
  }, [])

  const resetConfig = useCallback(() => {
    const defaults = resetConnectionStorage()
    setBaseUrlState(defaults.baseUrl)
    setApiKeyState(defaults.apiKey)
    setRequestTimeoutMsState(defaults.requestTimeoutMs)
    setAutoRefreshHealthState(defaults.autoRefreshHealth)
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
        setHealth(null)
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
