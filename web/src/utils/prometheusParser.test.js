import { describe, expect, it } from 'vitest'
import { parsePrometheusMetrics } from './prometheusParser'

describe('parsePrometheusMetrics', () => {
  it('returns empty arrays for missing or non-string input', () => {
    expect(parsePrometheusMetrics()).toEqual({ families: [], samples: [] })
    expect(parsePrometheusMetrics(null)).toEqual({ families: [], samples: [] })
    expect(parsePrometheusMetrics('')).toEqual({ families: [], samples: [] })
    expect(parsePrometheusMetrics(123)).toEqual({ families: [], samples: [] })
  })

  it('parses HELP, TYPE, labels, escaped values, comments, and timestamps', () => {
    const input = [
      '# HELP notifier_deliveries_total Total push deliveries',
      '# TYPE notifier_deliveries_total counter',
      'notifier_deliveries_total{provider="fcm",status="ok"} 42 1700000000',
      String.raw`notifier_deliveries_total{provider="apns_voip",status="failed\"err\\"} 3`,
      '# comment line to ignore',
      '',
    ].join('\n')

    const result = parsePrometheusMetrics(input)
    expect(result.families).toHaveLength(1)
    expect(result.families[0]).toMatchObject({
      name: 'notifier_deliveries_total',
      type: 'counter',
      help: 'Total push deliveries',
    })
    expect(result.samples).toHaveLength(2)
    expect(result.samples[0]).toEqual({
      name: 'notifier_deliveries_total',
      labels: { provider: 'fcm', status: 'ok' },
      rawValue: '42',
      value: 42,
      timestamp: '1700000000',
    })
    expect(result.samples[1].labels).toEqual({
      provider: 'apns_voip',
      status: 'failed"err\\',
    })
    expect(result.samples[1].value).toBe(3)
    expect(result.samples[1].timestamp).toBeNull()
  })

  it('groups histogram suffixes under their declared family and handles malformed lines', () => {
    const input = [
      '# TYPE http_duration_seconds histogram',
      'http_duration_seconds_bucket{le="0.1"} 5',
      'http_duration_seconds_count 5',
      'http_duration_seconds_sum 0.25',
      'not a valid metric line',
      '123_invalid_name 1',
      'custom_gauge NaN',
    ].join('\n')

    const result = parsePrometheusMetrics(input)
    const hist = result.families.find((f) => f.name === 'http_duration_seconds')
    expect(hist).toBeDefined()
    expect(hist.type).toBe('histogram')
    expect(hist.samples).toHaveLength(3)
    const custom = result.families.find((f) => f.name === 'custom_gauge')
    expect(custom.type).toBe('untyped')
    expect(custom.samples[0].value).toBe('NaN')
    expect(result.samples).toHaveLength(4)
  })
})
