export function Label({ htmlFor, children, required = false, hint }) {
  return (
    <div className="mb-1.5 flex items-baseline justify-between gap-2">
      <label htmlFor={htmlFor} className="block text-xs font-medium text-slate-700">
        {children}
        {required ? <span className="ml-0.5 text-rose-500">*</span> : null}
      </label>
      {hint ? <span className="text-[11px] text-slate-400">{hint}</span> : null}
    </div>
  )
}

const INPUT_BASE =
  'w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 placeholder:text-slate-400 focus:border-slate-900 focus:outline-none focus:ring-2 focus:ring-slate-900/10 disabled:bg-slate-50 disabled:text-slate-500'

export function Input({ className = '', ...props }) {
  return <input className={`${INPUT_BASE} h-9 ${className}`} {...props} />
}

export function Select({ className = '', children, ...props }) {
  return (
    <select className={`${INPUT_BASE} h-9 ${className}`} {...props}>
      {children}
    </select>
  )
}

export function Textarea({ className = '', rows = 4, ...props }) {
  return <textarea rows={rows} className={`${INPUT_BASE} font-mono text-xs ${className}`} {...props} />
}
