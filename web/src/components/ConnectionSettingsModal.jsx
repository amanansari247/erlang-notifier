import { useEffect, useState } from 'react'
import { AlertTriangle, Eye, EyeOff, KeyRound, RotateCcw, X } from 'lucide-react'
import { useBackendConnection } from '../hooks/useBackendConnection'
import { isCrossOriginUrl, normalizeBaseUrl } from '../services/api/client'
import { Button } from './ui/Button'
import { Input, Label } from './ui/Field'

export function ConnectionSettingsModal({ open, onClose }) {
  const {
    baseUrl,
    setBaseUrl,
    apiKey,
    setApiKey,
    requestTimeoutMs,
    setRequestTimeoutMs,
    autoRefreshHealth,
    setAutoRefreshHealth,
    refreshHealth,
    resetConfig,
  } = useBackendConnection()

  const [draftBaseUrl, setDraftBaseUrl] = useState(baseUrl)
  const [draftApiKey, setDraftApiKey] = useState(apiKey)
  const [draftTimeoutMs, setDraftTimeoutMs] = useState(String(requestTimeoutMs))
  const [draftAutoRefresh, setDraftAutoRefresh] = useState(autoRefreshHealth)
  const [showApiKey, setShowApiKey] = useState(false)

  useEffect(() => {
    if (!open) return undefined
    const onKeyDown = (e) => {
      if (e.key === 'Escape') onClose()
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [open, onClose])

  if (!open) return null

  const isCrossOriginDraft = isCrossOriginUrl(normalizeBaseUrl(draftBaseUrl))

  function handleSave(e) {
    e.preventDefault()
    const nextBaseUrl = normalizeBaseUrl(draftBaseUrl)
    const nextApiKey = draftApiKey.trim()
    const nextTimeout = Math.max(1000, Math.min(120000, Number(draftTimeoutMs) || 15000))
    const connectionChanged =
      nextBaseUrl !== baseUrl ||
      nextApiKey !== apiKey ||
      nextTimeout !== requestTimeoutMs

    setBaseUrl(nextBaseUrl)
    setApiKey(nextApiKey)
    setRequestTimeoutMs(nextTimeout)
    setAutoRefreshHealth(draftAutoRefresh)
    if (!connectionChanged) {
      refreshHealth()
    }
    onClose()
  }

  function handleReset() {
    resetConfig()
    onClose()
  }

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center p-4"
      role="dialog"
      aria-modal="true"
      aria-labelledby="connection-settings-title"
    >
      <div className="fixed inset-0 bg-slate-950/60 backdrop-blur-[2px]" onClick={onClose} />
      <div className="relative z-10 w-full max-w-lg rounded-2xl border border-slate-200 bg-white shadow-2xl">
        <div className="flex items-center justify-between border-b border-slate-200 px-5 py-4">
          <div className="flex items-center gap-2.5">
            <div className="flex h-8 w-8 items-center justify-center rounded-lg bg-slate-100 text-slate-700">
              <KeyRound className="h-4 w-4" />
            </div>
            <div>
              <h2 id="connection-settings-title" className="text-sm font-semibold text-slate-900">
                Backend Connection Settings
              </h2>
              <p className="text-xs text-slate-500">
                Configure API key, base URL, and health-check options.
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            aria-label="Close connection settings"
            className="cursor-pointer rounded-lg p-1.5 text-slate-400 transition-colors hover:bg-slate-100 hover:text-slate-700"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <form onSubmit={handleSave} className="space-y-4 px-5 py-4">
          <div>
            <Label htmlFor="conn-api-key" hint="Stored in sessionStorage only">
              API Key (Bearer)
            </Label>
            <div className="relative">
              <Input
                id="conn-api-key"
                type={showApiKey ? 'text' : 'password'}
                placeholder="Leave empty if API_KEY is unset on backend"
                value={draftApiKey}
                onChange={(e) => setDraftApiKey(e.target.value)}
                className="pr-10 font-mono text-xs"
                autoComplete="off"
              />
              <button
                type="button"
                onClick={() => setShowApiKey((v) => !v)}
                aria-label={showApiKey ? 'Hide API key' : 'Show API key'}
                className="absolute right-2 top-1/2 -translate-y-1/2 cursor-pointer rounded p-1 text-slate-400 hover:text-slate-700"
              >
                {showApiKey ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
              </button>
            </div>
            <p className="mt-1 text-[11px] text-slate-500">
              Sent as <code className="font-mono">Authorization: Bearer &lt;key&gt;</code> on{' '}
              <code className="font-mono">/v1/*</code> requests.
            </p>
          </div>

          <div>
            <Label htmlFor="conn-base-url" hint="Blank = same-origin / Vite proxy">
              API Base URL
            </Label>
            <Input
              id="conn-base-url"
              type="url"
              placeholder="Leave empty to use the development proxy (localhost:8081)"
              value={draftBaseUrl}
              onChange={(e) => setDraftBaseUrl(e.target.value)}
              className="font-mono text-xs"
            />
            <p className="mt-1 text-[11px] text-slate-500">
              Leave empty to use the Vite development proxy (same-origin <code className="font-mono">/v1</code>,{' '}
              <code className="font-mono">/health</code>, <code className="font-mono">/metrics</code>).
            </p>
            {isCrossOriginDraft ? (
              <div
                role="alert"
                className="mt-2 flex items-start gap-2 rounded-lg border border-amber-200 bg-amber-50 px-3 py-2 text-xs text-amber-900"
              >
                <AlertTriangle className="mt-0.5 h-3.5 w-3.5 shrink-0 text-amber-600" />
                <span>
                  Cross-origin URL detected: the backend must allow CORS for this origin, otherwise browser requests
                  will fail. Leave this field empty to use the Vite development proxy instead.
                </span>
              </div>
            ) : null}
          </div>

          <div className="grid gap-4 sm:grid-cols-2">
            <div>
              <Label htmlFor="conn-timeout" hint="1000–120000 ms">
                Request Timeout (ms)
              </Label>
              <Input
                id="conn-timeout"
                type="number"
                min="1000"
                max="120000"
                step="500"
                value={draftTimeoutMs}
                onChange={(e) => setDraftTimeoutMs(e.target.value)}
              />
            </div>
            <div className="flex items-end pb-1.5">
              <label className="flex cursor-pointer items-center gap-2 text-xs font-medium text-slate-700">
                <input
                  type="checkbox"
                  checked={draftAutoRefresh}
                  onChange={(e) => setDraftAutoRefresh(e.target.checked)}
                  className="h-4 w-4 rounded border-slate-300 text-slate-900 focus:ring-slate-900"
                />
                Auto-refresh health (30s)
              </label>
            </div>
          </div>

          <div className="flex flex-wrap items-center justify-between gap-2 border-t border-slate-200 pt-4">
            <Button type="button" variant="ghost" size="sm" onClick={handleReset}>
              <RotateCcw className="h-3.5 w-3.5" />
              Reset Defaults
            </Button>
            <div className="flex items-center gap-2">
              <Button type="button" variant="secondary" size="sm" onClick={onClose}>
                Cancel
              </Button>
              <Button type="submit" variant="primary" size="sm">
                Save &amp; Test
              </Button>
            </div>
          </div>
        </form>
      </div>
    </div>
  )
}
