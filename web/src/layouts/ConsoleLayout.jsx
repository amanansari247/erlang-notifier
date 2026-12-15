import { useEffect, useState } from 'react'
import { NavLink, Outlet, Link, useLocation } from 'react-router-dom'
import {
  Bell,
  Code2,
  KeyRound,
  LayoutDashboard,
  Menu,
  PanelLeftClose,
  PanelLeftOpen,
  RefreshCw,
  Settings,
  X,
} from 'lucide-react'
import { useBackendConnection } from '../hooks/useBackendConnection'
import { Badge } from '../components/ui/Badge'
import { ConnectionSettingsModal } from '../components/ConnectionSettingsModal'

const NAV_GROUPS = [
  {
    label: 'Console',
    items: [
      { to: '/', label: 'Dashboard', icon: LayoutDashboard, end: true },
      { to: '/api-explorer', label: 'API Explorer', icon: Code2 },
    ],
  },
]

const ALL_NAV_ITEMS = NAV_GROUPS.flatMap((group) => group.items)

function StatusBadge({ healthStatus, healthLatencyMs }) {
  if (healthStatus === 'connected') {
    return (
      <Badge variant="success" dot>
        Connected{healthLatencyMs != null ? ` (${healthLatencyMs} ms)` : ''}
      </Badge>
    )
  }
  if (healthStatus === 'checking') {
    return (
      <Badge variant="warning" dot>
        Checking…
      </Badge>
    )
  }
  return (
    <Badge variant="danger" dot>
      Disconnected
    </Badge>
  )
}

function getStatusMeta(healthStatus) {
  if (healthStatus === 'connected') {
    return {
      dotClass: 'bg-emerald-400 shadow-[0_0_8px_rgba(52,211,153,0.65)]',
      label: 'Connected',
      textClass: 'text-emerald-400',
    }
  }
  if (healthStatus === 'checking') {
    return {
      dotClass: 'bg-amber-400 animate-pulse',
      label: 'Checking…',
      textClass: 'text-amber-400',
    }
  }
  return {
    dotClass: 'bg-rose-400',
    label: 'Disconnected',
    textClass: 'text-rose-400',
  }
}

export function ConsoleLayout() {
  const [collapsed, setCollapsed] = useState(false)
  const [mobileOpen, setMobileOpen] = useState(false)
  const [settingsOpen, setSettingsOpen] = useState(false)
  const location = useLocation()
  const { healthStatus, healthLatencyMs, baseUrl, apiKey, refreshHealth } = useBackendConnection()

  const currentNav = ALL_NAV_ITEMS.find((item) =>
    item.end ? location.pathname === item.to : location.pathname.startsWith(item.to)
  )

  useEffect(() => {
    document.title = currentNav
      ? `${currentNav.label} — Erlang Notifier Console`
      : 'Page Not Found — Erlang Notifier Console'
  }, [currentNav])

  useEffect(() => {
    if (!mobileOpen) return undefined
    const onKeyDown = (e) => {
      if (e.key === 'Escape') setMobileOpen(false)
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [mobileOpen])

  const statusMeta = getStatusMeta(healthStatus)
  const targetDisplay = baseUrl || 'vite-proxy (same-origin)'

  const renderBrand = (isCollapsed = false) => (
    <Link
      to="/"
      title="erlang-notifier Web Console"
      className={`group flex min-w-0 items-center gap-3 text-white focus:outline-none ${
        isCollapsed ? 'justify-center' : ''
      }`}
    >
      <div className="relative flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-gradient-to-br from-emerald-500/25 via-emerald-500/10 to-slate-900 text-emerald-400 ring-1 ring-emerald-400/30 shadow-inner transition-transform duration-150 group-hover:scale-[1.03]">
        <Bell className="h-[18px] w-[18px]" strokeWidth={2} />
      </div>
      {!isCollapsed ? (
        <div className="min-w-0 flex-1">
          <div className="flex items-center gap-2">
            <span className="truncate text-[14px] font-semibold tracking-tight text-slate-50">
              erlang-notifier
            </span>
          </div>
          <div className="mt-0.5 flex items-center gap-1.5 text-[11px] font-medium text-slate-400">
            <span className="truncate">Web Console</span>
            <span className="text-slate-600">•</span>
            <span className="font-mono text-[10px] uppercase tracking-wider text-emerald-400/90">Gateway</span>
          </div>
        </div>
      ) : null}
    </Link>
  )

  const renderNavLinks = (isCollapsed = false, onNavigate) => (
    <nav aria-label="Main navigation" className="flex-1 overflow-y-auto px-3 py-5">
      <div className="space-y-6">
        {NAV_GROUPS.map((group, groupIdx) => (
          <div key={group.label}>
            {!isCollapsed ? (
              <div className="mb-2 px-2.5 text-[10px] font-semibold uppercase tracking-[0.08em] text-slate-500">
                {group.label}
              </div>
            ) : groupIdx > 0 ? (
              <div className="mx-auto mb-3 h-px w-7 bg-slate-800/80" aria-hidden="true" />
            ) : null}

            <div className="space-y-1">
              {group.items.map(({ to, label, icon: Icon, end }) => (
                <NavLink
                  key={to}
                  to={to}
                  end={end}
                  onClick={onNavigate}
                  title={isCollapsed ? label : undefined}
                  className={({ isActive }) =>
                    `group relative flex items-center rounded-lg text-[13.5px] font-medium tracking-[-0.01em] transition-all duration-150 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-emerald-400/60 ${
                      isCollapsed ? 'mx-auto h-10 w-10 justify-center' : 'gap-3 px-3 py-2.5'
                    } ${
                      isActive
                        ? 'bg-slate-800/90 text-white shadow-sm ring-1 ring-white/10'
                        : 'text-slate-400 hover:bg-slate-900/90 hover:text-slate-100'
                    }`
                  }
                >
                  {({ isActive }) => (
                    <>
                      {!isCollapsed && isActive ? (
                        <span
                          aria-hidden="true"
                          className="absolute left-0 top-1/2 h-5 w-[3px] -translate-y-1/2 rounded-r-full bg-emerald-400"
                        />
                      ) : null}
                      <Icon
                        strokeWidth={isActive ? 2.1 : 1.75}
                        className={`h-[18px] w-[18px] shrink-0 transition-colors ${
                          isActive ? 'text-emerald-400' : 'text-slate-400 group-hover:text-slate-200'
                        }`}
                      />
                      {!isCollapsed ? <span className="truncate">{label}</span> : null}
                    </>
                  )}
                </NavLink>
              ))}
            </div>
          </div>
        ))}
      </div>
    </nav>
  )

  const renderSidebarFooter = (isCollapsed = false, showCollapseToggle = true) => (
    <div className="border-t border-slate-800/80 p-3 space-y-2.5">
      {!isCollapsed ? (
        <div
          className="rounded-lg border border-slate-800/90 bg-slate-900/60 px-3 py-2.5"
          title="Backend target"
        >
          <div className="flex items-center justify-between gap-2">
            <span className="text-[10px] font-semibold uppercase tracking-[0.08em] text-slate-500">
              Gateway Target
            </span>
            <span className="inline-flex items-center gap-1.5 text-[11px] font-medium">
              <span className={`h-1.5 w-1.5 rounded-full ${statusMeta.dotClass}`} />
              <span className={statusMeta.textClass}>{statusMeta.label}</span>
            </span>
          </div>
          <div className="mt-1 truncate font-mono text-[11px] text-slate-300">{targetDisplay}</div>
        </div>
      ) : (
        <div
          title={`Gateway: ${statusMeta.label} (${targetDisplay})`}
          className="mx-auto flex h-9 w-9 items-center justify-center rounded-lg border border-slate-800/90 bg-slate-900/60"
        >
          <span className={`h-2 w-2 rounded-full ${statusMeta.dotClass}`} />
        </div>
      )}

      {showCollapseToggle ? (
        <button
          type="button"
          onClick={() => setCollapsed((c) => !c)}
          aria-label={isCollapsed ? 'Expand sidebar' : 'Collapse sidebar'}
          title={isCollapsed ? 'Expand sidebar' : 'Collapse sidebar'}
          className={`flex w-full cursor-pointer items-center rounded-lg border border-transparent py-2 text-xs font-medium text-slate-400 transition-colors hover:border-slate-800 hover:bg-slate-900 hover:text-slate-100 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-emerald-400/60 ${
            isCollapsed ? 'justify-center px-0' : 'justify-between px-3'
          }`}
        >
          {!isCollapsed ? <span>Collapse sidebar</span> : null}
          {isCollapsed ? (
            <PanelLeftOpen className="h-4 w-4 shrink-0" />
          ) : (
            <PanelLeftClose className="h-4 w-4 shrink-0" />
          )}
        </button>
      ) : null}
    </div>
  )

  return (
    <div className="flex min-h-screen bg-slate-50 text-slate-900">
      {/* Desktop Sidebar */}
      <aside
        aria-label="Sidebar"
        className={`hidden shrink-0 flex-col border-r border-slate-800/90 bg-slate-950 text-slate-200 transition-[width] duration-200 ease-out lg:sticky lg:top-0 lg:flex lg:h-screen ${
          collapsed ? 'w-[72px]' : 'w-64'
        }`}
      >
        <div
          className={`flex h-16 shrink-0 items-center border-b border-slate-800/80 ${
            collapsed ? 'justify-center px-3' : 'px-4'
          }`}
        >
          {renderBrand(collapsed)}
        </div>

        {renderNavLinks(collapsed)}

        {renderSidebarFooter(collapsed, true)}
      </aside>

      {/* Mobile Drawer */}
      {mobileOpen ? (
        <div className="fixed inset-0 z-50 flex lg:hidden" role="dialog" aria-modal="true" aria-label="Mobile navigation">
          <div
            className="fixed inset-0 bg-slate-950/70 backdrop-blur-[2px]"
            onClick={() => setMobileOpen(false)}
          />
          <aside className="relative z-10 flex w-72 max-w-[85vw] flex-col border-r border-slate-800 bg-slate-950 text-slate-200 shadow-2xl">
            <div className="flex h-16 shrink-0 items-center justify-between border-b border-slate-800/80 px-4">
              {renderBrand(false)}
              <button
                type="button"
                onClick={() => setMobileOpen(false)}
                aria-label="Close navigation"
                className="cursor-pointer rounded-lg p-1.5 text-slate-400 transition-colors hover:bg-slate-800 hover:text-white"
              >
                <X className="h-4 w-4" />
              </button>
            </div>
            {renderNavLinks(false, () => setMobileOpen(false))}
            {renderSidebarFooter(false, false)}
          </aside>
        </div>
      ) : null}

      {/* Main Workspace */}
      <div className="flex min-w-0 flex-1 flex-col">
        <header className="sticky top-0 z-20 flex h-16 items-center justify-between gap-4 border-b border-slate-200 bg-white/90 px-4 backdrop-blur-sm sm:px-6">
          <div className="flex min-w-0 items-center gap-3">
            <button
              type="button"
              onClick={() => setMobileOpen(true)}
              aria-label="Open navigation"
              className="cursor-pointer rounded-lg border border-slate-200 p-2 text-slate-600 transition-colors hover:bg-slate-100 lg:hidden"
            >
              <Menu className="h-4 w-4" />
            </button>
            <h1 className="truncate text-base font-semibold text-slate-900">
              {currentNav ? currentNav.label : 'Console'}
            </h1>
          </div>

          <div className="flex items-center gap-2.5">
            <div
              className="hidden items-center gap-1.5 rounded-lg border border-slate-200 bg-slate-50 px-2.5 py-1 text-xs font-mono text-slate-600 sm:inline-flex"
              title="Backend API base URL"
            >
              <span className="text-slate-400">API:</span>
              <span className="max-w-[200px] truncate">{baseUrl || 'same-origin (proxy)'}</span>
            </div>
            <StatusBadge healthStatus={healthStatus} healthLatencyMs={healthLatencyMs} />
            <button
              type="button"
              onClick={() => setSettingsOpen(true)}
              title="Backend connection settings (API key, base URL, timeout)"
              aria-label="Backend connection settings"
              className={`inline-flex cursor-pointer items-center gap-1.5 rounded-lg border px-2.5 py-1.5 text-xs font-medium transition-colors ${
                apiKey
                  ? 'border-emerald-200 bg-emerald-50 text-emerald-700 hover:bg-emerald-100'
                  : 'border-slate-200 bg-white text-slate-600 hover:bg-slate-100 hover:text-slate-900'
              }`}
            >
              {apiKey ? <KeyRound className="h-3.5 w-3.5" /> : <Settings className="h-3.5 w-3.5" />}
              <span className="hidden md:inline">{apiKey ? 'API Key Set' : 'Settings'}</span>
            </button>
            <button
              type="button"
              onClick={() => refreshHealth()}
              title="Refresh backend health"
              aria-label="Refresh backend health"
              className="cursor-pointer rounded-lg border border-slate-200 p-1.5 text-slate-500 transition-colors hover:bg-slate-100 hover:text-slate-800"
            >
              <RefreshCw className={`h-3.5 w-3.5 ${healthStatus === 'checking' ? 'animate-spin' : ''}`} />
            </button>
          </div>
        </header>

        <main className="mx-auto w-full max-w-7xl flex-1 p-4 sm:p-6">
          <Outlet />
        </main>
      </div>
      {settingsOpen ? <ConnectionSettingsModal open onClose={() => setSettingsOpen(false)} /> : null}
    </div>
  )
}
