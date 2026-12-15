import { useMemo } from 'react'

function JsonNode({ value, indent = 0 }) {
  const pad = '  '.repeat(indent)
  const innerPad = '  '.repeat(indent + 1)

  if (value === null) {
    return <span className="text-purple-300">null</span>
  }
  if (typeof value === 'boolean') {
    return <span className="text-purple-300">{String(value)}</span>
  }
  if (typeof value === 'number') {
    return <span className="text-amber-300">{String(value)}</span>
  }
  if (typeof value === 'string') {
    return <span className="text-emerald-300">{JSON.stringify(value)}</span>
  }
  if (Array.isArray(value)) {
    if (value.length === 0) {
      return <span className="text-slate-400">[]</span>
    }
    return (
      <>
        <span className="text-slate-400">[</span>
        {'\n'}
        {value.map((item, idx) => (
          <span key={idx}>
            {innerPad}
            <JsonNode value={item} indent={indent + 1} />
            {idx < value.length - 1 ? <span className="text-slate-400">,</span> : null}
            {'\n'}
          </span>
        ))}
        {pad}
        <span className="text-slate-400">]</span>
      </>
    )
  }
  if (typeof value === 'object') {
    const entries = Object.entries(value)
    if (entries.length === 0) {
      return <span className="text-slate-400">{'{}'}</span>
    }
    return (
      <>
        <span className="text-slate-400">&#123;</span>
        {'\n'}
        {entries.map(([k, v], idx) => (
          <span key={k}>
            {innerPad}
            <span className="text-sky-300">{JSON.stringify(k)}</span>
            <span className="text-slate-400">: </span>
            <JsonNode value={v} indent={indent + 1} />
            {idx < entries.length - 1 ? <span className="text-slate-400">,</span> : null}
            {'\n'}
          </span>
        ))}
        {pad}
        <span className="text-slate-400">&#125;</span>
      </>
    )
  }
  return <span className="text-slate-200">{String(value)}</span>
}

export function HighlightedCode({ value, mode = 'json', maxHeight = 'max-h-[32rem]' }) {
  const parsedJson = useMemo(() => {
    if (mode !== 'json') return { ok: false, data: null }
    if (typeof value === 'object' && value !== null) {
      return { ok: true, data: value }
    }
    if (typeof value === 'string') {
      const trimmed = value.trim()
      if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
        try {
          return { ok: true, data: JSON.parse(trimmed) }
        } catch {
          return { ok: false, data: null }
        }
      }
    }
    return { ok: false, data: null }
  }, [mode, value])

  const plainText = typeof value === 'string' ? value : JSON.stringify(value, null, 2)

  return (
    <pre
      className={`overflow-auto rounded-lg border border-slate-800 bg-slate-950 p-4 font-mono text-xs leading-relaxed text-slate-100 ${maxHeight}`}
    >
      <code>{parsedJson.ok ? <JsonNode value={parsedJson.data} /> : plainText}</code>
    </pre>
  )
}
