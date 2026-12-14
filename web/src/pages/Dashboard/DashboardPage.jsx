import { useCallback, useEffect, useState } from 'react'
import {
  CheckCircle2,
  Database,
  Radio,
  RefreshCw,
  Send,
  Server,
  Smartphone,
  XCircle,
} from 'lucide-react'
import { useBackendConnection } from '../../hooks/useBackendConnection'
import { BACKEND_ENDPOINTS } from '../../constants/api'
import { parsePrometheusMetrics } from '../../utils/prometheusParser'
import { Alert } from '../../components/ui/Alert'
import { Badge } from '../../components/ui/Badge'
import { Button } from '../../components/ui/Button'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '../../components/ui/Card'

function componentBadge(value) {
  if (value === 'configured' || value === 'postgres' || value === 'connected') {
    return <Badge variant="success" dot>{value}</Badge>
  }
  if (value === 'disconnected') {
    return <Badge variant="danger" dot>{value}</Badge>
  }
  return <Badge variant="neutral" dot>{value || 'unknown'}</Badge>
}

export function DashboardPage() {
  const { api, health, healthStatus, healthError, healthLatencyMs, lastCheckedAt, refreshHealth } =
    useBackendConnection()
  const [metricsSummary, setMetricsSummary] = useState(null)
  const [metricsError, setMetricsError] = useState(null)
  const [metricsLoading, setMetricsLoading] = useState(true)

  const loadMetricsSummary = useCallback(async () => {
    setMetricsLoading(true)
    try {
      const res = await api.getMetrics()
      const parsed = parsePrometheusMetrics(res.rawText)
      const deliveries = parsed.samples.filter((s) => s.name === 'notifier_deliveries_total')
      const events = parsed.samples.filter((s) => s.name === 'notifier_events_total')
      setMetricsSummary({
        familyCount: parsed.families.length,
        deliveries,
        events,
      })
      setMetricsError(null)
    } catch (err) {
      setMetricsError(err.message || 'Could not load /metrics')
      setMetricsSummary(null)
    } finally {
      setMetricsLoading(false)
    }
  }, [api])

  useEffect(() => {
    let active = true
    async function fetchInitial() {
      try {
        const res = await api.getMetrics()
        if (!active) return
        const parsed = parsePrometheusMetrics(res.rawText)
        const deliveries = parsed.samples.filter((s) => s.name === 'notifier_deliveries_total')
        const events = parsed.samples.filter((s) => s.name === 'notifier_events_total')
        setMetricsSummary({
          familyCount: parsed.families.length,
          deliveries,
          events,
        })
        setMetricsError(null)
      } catch (err) {
        if (!active) return
        setMetricsError(err.message || 'Could not load /metrics')
        setMetricsSummary(null)
      } finally {
        if (active) setMetricsLoading(false)
      }
    }
    fetchInitial()
    return () => {
      active = false
    }
  }, [api])

  const components = health?.components || {}

  return (
    <div className="space-y-6">
      {healthStatus === 'disconnected' ? (
        <Alert variant="error" title="Backend unreachable">
          {healthError || 'Failed to reach GET /health.'} Check that erlang-notifier is running and reachable.
        </Alert>
      ) : null}

      {/* Service & Component Status */}
      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-5">
        <Card>
          <CardContent className="flex items-start justify-between gap-3">
            <div>
              <p className="text-xs font-medium text-slate-500">Gateway Status</p>
              <div className="mt-2 flex items-center gap-2">
                {healthStatus === 'connected' ? (
                  <CheckCircle2 className="h-5 w-5 text-emerald-600" />
                ) : (
                  <XCircle className="h-5 w-5 text-rose-500" />
                )}
                <span className="text-lg font-semibold text-slate-900">
                  {healthStatus === 'connected' ? health?.status || 'ok' : healthStatus === 'checking' ? 'Checking' : 'Offline'}
                </span>
              </div>
              <p className="mt-1 text-[11px] text-slate-400">
                {healthLatencyMs != null ? `${healthLatencyMs} ms latency` : 'GET /health'}
              </p>
            </div>
            <Server className="h-4 w-4 text-slate-400" />
          </CardContent>
        </Card>

        <Card>
          <CardContent className="flex items-start justify-between gap-3">
            <div>
              <p className="text-xs font-medium text-slate-500">FCM Provider</p>
              <div className="mt-2">{componentBadge(components.fcm)}</div>
              <p className="mt-2 text-[11px] text-slate-400">HTTP v1 (Android / iOS / Web)</p>
            </div>
            <Send className="h-4 w-4 text-slate-400" />
          </CardContent>
        </Card>

        <Card>
          <CardContent className="flex items-start justify-between gap-3">
            <div>
              <p className="text-xs font-medium text-slate-500">APNs VoIP</p>
              <div className="mt-2">{componentBadge(components.apns_voip)}</div>
              <p className="mt-2 text-[11px] text-slate-400">HTTP/2 PushKit</p>
            </div>
            <Smartphone className="h-4 w-4 text-slate-400" />
          </CardContent>
        </Card>

        <Card>
          <CardContent className="flex items-start justify-between gap-3">
            <div>
              <p className="text-xs font-medium text-slate-500">Token Store</p>
              <div className="mt-2">{componentBadge(components.token_store)}</div>
              <p className="mt-2 text-[11px] text-slate-400">User token lookup</p>
            </div>
            <Database className="h-4 w-4 text-slate-400" />
          </CardContent>
        </Card>

        <Card>
          <CardContent className="flex items-start justify-between gap-3">
            <div>
              <p className="text-xs font-medium text-slate-500">RabbitMQ (AMQP)</p>
              <div className="mt-2">{componentBadge(components.amqp)}</div>
              <p className="mt-2 text-[11px] text-slate-400">Event queue consumer</p>
            </div>
            <Radio className="h-4 w-4 text-slate-400" />
          </CardContent>
        </Card>
      </div>

      {/* Metrics Overview */}
      <Card>
          <CardHeader
            actions={
              <Button variant="secondary" size="sm" onClick={() => { refreshHealth(); loadMetricsSummary() }} disabled={metricsLoading}>
                <RefreshCw className={`h-3.5 w-3.5 ${metricsLoading ? 'animate-spin' : ''}`} />
                Refresh
              </Button>
            }
          >
            <CardTitle>Prometheus Metrics Snapshot</CardTitle>
            <CardDescription>
              Live counters parsed from <code className="font-mono">GET /metrics</code>
              {lastCheckedAt ? ` · Last health check ${lastCheckedAt.toLocaleTimeString()}` : ''}
            </CardDescription>
          </CardHeader>
          <CardContent>
            {metricsError ? (
              <Alert variant="warning" title="Metrics unavailable">
                {metricsError}
              </Alert>
            ) : metricsSummary ? (
              <div className="space-y-4">
                <div className="grid gap-3 sm:grid-cols-3">
                  <div className="rounded-lg border border-slate-200 bg-slate-50 p-3">
                    <div className="text-xs text-slate-500">Metric Families</div>
                    <div className="mt-1 text-xl font-semibold text-slate-900">{metricsSummary.familyCount}</div>
                  </div>
                  <div className="rounded-lg border border-slate-200 bg-slate-50 p-3">
                    <div className="text-xs text-slate-500">Delivery Series</div>
                    <div className="mt-1 text-xl font-semibold text-slate-900">{metricsSummary.deliveries.length}</div>
                  </div>
                  <div className="rounded-lg border border-slate-200 bg-slate-50 p-3">
                    <div className="text-xs text-slate-500">Log Event Series</div>
                    <div className="mt-1 text-xl font-semibold text-slate-900">{metricsSummary.events.length}</div>
                  </div>
                </div>

                {metricsSummary.deliveries.length > 0 ? (
                  <div>
                    <h3 className="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                      notifier_deliveries_total
                    </h3>
                    <div className="overflow-x-auto rounded-lg border border-slate-200">
                      <table className="w-full text-left text-xs">
                        <thead className="bg-slate-50 text-slate-500">
                          <tr>
                            <th className="px-3 py-2 font-medium">Provider</th>
                            <th className="px-3 py-2 font-medium">Status</th>
                            <th className="px-3 py-2 text-right font-medium">Count</th>
                          </tr>
                        </thead>
                        <tbody className="divide-y divide-slate-100">
                          {metricsSummary.deliveries.map((row, idx) => (
                            <tr key={idx}>
                              <td className="px-3 py-2 font-mono text-slate-700">{row.labels.provider || '—'}</td>
                              <td className="px-3 py-2">
                                <Badge variant={row.labels.status === 'ok' ? 'success' : 'warning'}>
                                  {row.labels.status || '—'}
                                </Badge>
                              </td>
                              <td className="px-3 py-2 text-right font-mono font-semibold text-slate-900">
                                {row.rawValue}
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  </div>
                ) : (
                  <p className="text-xs text-slate-500">
                    No <code className="font-mono">notifier_deliveries_total</code> samples recorded yet since boot.
                  </p>
                )}
              </div>
            ) : (
              <p className="text-xs text-slate-500">Loading metrics…</p>
            )}
          </CardContent>
      </Card>

      {/* Endpoint Availability */}
      <Card>
        <CardHeader>
          <CardTitle>Backend REST Endpoints</CardTitle>
          <CardDescription>Contracts verified against the Erlang/OTP gateway</CardDescription>
        </CardHeader>
        <CardContent className="p-0">
          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead className="bg-slate-50 text-slate-500">
                <tr>
                  <th className="px-5 py-2.5 font-medium">Method</th>
                  <th className="px-5 py-2.5 font-medium">Path</th>
                  <th className="px-5 py-2.5 font-medium">Description</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {BACKEND_ENDPOINTS.map((ep) => (
                  <tr key={`${ep.method}-${ep.path}`}>
                    <td className="px-5 py-2.5">
                      <Badge variant="info">{ep.method}</Badge>
                    </td>
                    <td className="px-5 py-2.5 font-mono font-medium text-slate-800">{ep.path}</td>
                    <td className="px-5 py-2.5 text-slate-600">{ep.description}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </CardContent>
      </Card>
    </div>
  )
}
