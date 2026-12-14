import { AlertCircle, CheckCircle2, Info, AlertTriangle } from 'lucide-react'

const STYLES = {
  info: {
    box: 'border-sky-200 bg-sky-50 text-sky-900',
    icon: Info,
    iconColor: 'text-sky-600',
  },
  success: {
    box: 'border-emerald-200 bg-emerald-50 text-emerald-900',
    icon: CheckCircle2,
    iconColor: 'text-emerald-600',
  },
  warning: {
    box: 'border-amber-200 bg-amber-50 text-amber-900',
    icon: AlertTriangle,
    iconColor: 'text-amber-600',
  },
  error: {
    box: 'border-rose-200 bg-rose-50 text-rose-900',
    icon: AlertCircle,
    iconColor: 'text-rose-600',
  },
}

export function Alert({ variant = 'info', title, children, className = '' }) {
  const style = STYLES[variant] || STYLES.info
  const Icon = style.icon

  return (
    <div role="alert" className={`flex gap-3 rounded-lg border px-4 py-3 text-sm ${style.box} ${className}`}>
      <Icon className={`mt-0.5 h-4 w-4 shrink-0 ${style.iconColor}`} />
      <div className="min-w-0 flex-1">
        {title ? <div className="font-medium">{title}</div> : null}
        {children ? <div className="mt-0.5 text-xs leading-relaxed opacity-90">{children}</div> : null}
      </div>
    </div>
  )
}
