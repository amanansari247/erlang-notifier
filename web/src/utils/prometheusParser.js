/**
 * Parses Prometheus text-exposition format into structured metric families.
 * Preserves only what the backend actually emits.
 */
export function parsePrometheusMetrics(rawText) {
  if (!rawText || typeof rawText !== 'string') {
    return { families: [], samples: [] }
  }

  const helpMap = new Map()
  const typeMap = new Map()
  const samples = []
  const familySamples = new Map()

  const lines = rawText.split(/\r?\n/)
  for (const rawLine of lines) {
    const line = rawLine.trim()
    if (!line) continue

    if (line.startsWith('# HELP ')) {
      const rest = line.slice(7)
      const spaceIdx = rest.indexOf(' ')
      if (spaceIdx > 0) {
        const name = rest.slice(0, spaceIdx)
        const help = rest.slice(spaceIdx + 1).trim()
        helpMap.set(name, help)
      }
      continue
    }

    if (line.startsWith('# TYPE ')) {
      const rest = line.slice(7)
      const spaceIdx = rest.indexOf(' ')
      if (spaceIdx > 0) {
        const name = rest.slice(0, spaceIdx)
        const type = rest.slice(spaceIdx + 1).trim()
        typeMap.set(name, type)
      }
      continue
    }

    if (line.startsWith('#')) continue

    const parsed = parseSampleLine(line)
    if (!parsed) continue

    samples.push(parsed)
    const baseName = findFamilyName(parsed.name, typeMap, helpMap)
    if (!familySamples.has(baseName)) {
      familySamples.set(baseName, [])
    }
    familySamples.get(baseName).push(parsed)
  }

  const allFamilyNames = new Set([
    ...helpMap.keys(),
    ...typeMap.keys(),
    ...familySamples.keys(),
  ])

  const families = Array.from(allFamilyNames).map((name) => ({
    name,
    type: typeMap.get(name) || 'untyped',
    help: helpMap.get(name) || '',
    samples: familySamples.get(name) || [],
  }))

  return { families, samples }
}

function findFamilyName(sampleName, typeMap, helpMap) {
  if (typeMap.has(sampleName) || helpMap.has(sampleName)) return sampleName
  for (const suffix of ['_bucket', '_count', '_sum', '_total', '_created']) {
    if (sampleName.endsWith(suffix)) {
      const candidate = sampleName.slice(0, -suffix.length)
      if (typeMap.has(candidate) || helpMap.has(candidate)) return candidate
    }
  }
  return sampleName
}

function parseSampleLine(line) {
  const match = line.match(/^([a-zA-Z_:][a-zA-Z0-9_:]*)(?:\{([^}]*)\})?\s+([^\s]+)(?:\s+([^\s]+))?$/)
  if (!match) return null

  const [, name, rawLabels, rawValue, rawTimestamp] = match
  const labels = {}
  if (rawLabels) {
    const labelRegex = /([a-zA-Z_][a-zA-Z0-9_]*)="((?:\\.|[^"\\])*)"/g
    let m
    while ((m = labelRegex.exec(rawLabels)) !== null) {
      labels[m[1]] = m[2].replace(/\\"/g, '"').replace(/\\\\/g, '\\')
    }
  }

  const numeric = Number(rawValue)
  return {
    name,
    labels,
    rawValue,
    value: Number.isFinite(numeric) ? numeric : rawValue,
    timestamp: rawTimestamp || null,
  }
}
