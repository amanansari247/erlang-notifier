import { renderToStaticMarkup } from 'react-dom/server'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { ConnectionSettingsModal } from './ConnectionSettingsModal'

const mockUseBackendConnection = vi.fn()

vi.mock('../hooks/useBackendConnection', () => ({
  useBackendConnection: () => mockUseBackendConnection(),
}))

function makeConnectionState(overrides = {}) {
  return {
    baseUrl: '',
    setBaseUrl: vi.fn(),
    apiKey: '',
    setApiKey: vi.fn(),
    requestTimeoutMs: 15000,
    setRequestTimeoutMs: vi.fn(),
    autoRefreshHealth: true,
    setAutoRefreshHealth: vi.fn(),
    refreshHealth: vi.fn(),
    resetConfig: vi.fn(),
    ...overrides,
  }
}

describe('ConnectionSettingsModal', () => {
  afterEach(() => {
    vi.unstubAllGlobals()
    vi.clearAllMocks()
  })

  it('shows the development proxy placeholder and no CORS warning when baseUrl is empty', () => {
    vi.stubGlobal('window', { location: { origin: 'http://localhost:5174' } })
    mockUseBackendConnection.mockReturnValue(makeConnectionState({ baseUrl: '' }))

    const html = renderToStaticMarkup(<ConnectionSettingsModal open onClose={vi.fn()} />)

    expect(html).toContain('Leave empty to use the development proxy (localhost:8081)')
    expect(html).not.toContain('localhost:8080')
    expect(html).toContain('Vite development proxy')
    expect(html).not.toContain('role="alert"')
  })

  it('displays a CORS warning when a cross-origin baseUrl is configured', () => {
    vi.stubGlobal('window', { location: { origin: 'http://localhost:5174' } })
    mockUseBackendConnection.mockReturnValue(makeConnectionState({ baseUrl: 'http://localhost:8081' }))

    const html = renderToStaticMarkup(<ConnectionSettingsModal open onClose={vi.fn()} />)

    expect(html).toContain('role="alert"')
    expect(html).toContain('Cross-origin URL detected')
    expect(html).toContain('backend must allow CORS')
    expect(html).toContain('Leave this field empty to use the Vite development proxy instead')
  })
})
