// Small server-side rendering kit: escaping template tag, icons, line diff and Markdown.
import { readFileSync } from 'node:fs'

class Raw { constructor(s) { this.s = s } toString() { return this.s } }
export const raw = s => new Raw(String(s))
export const esc = s => String(s ?? '').replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`)

/** Escapes every value unless it is another `html` result. Arrays are joined; null, undefined and false print nothing. */
export const html = (strings, ...values) => raw(strings.reduce((out, s, i) => out + part(values[i - 1]) + s))
const part = v => v === null || v === undefined || v === false ? ''
  : v instanceof Raw ? v.s
  : Array.isArray(v) ? v.map(part).join('')
  : esc(v)

/** Only https links from plugin files or profiles are ever rendered as links. */
export const safeURL = s => {
  try { const u = new URL(s); return u.protocol === 'https:' && !u.username ? u.href : null } catch { return null }
}

const icons = JSON.parse(readFileSync(new URL('icons.json', import.meta.url), 'utf8'))
export function icon(name, size = 18) {
  const paths = icons[name]
  if (!paths) throw new Error(`Unknown icon ${name}`)
  return raw(`<svg class="i" width="${size}" height="${size}" viewBox="0 0 24 24" aria-hidden="true">${paths.map(([d, solid, x]) =>
    `<path d="${d}"${solid ? ' class="s"' : ''}${x?.tf ? ` transform="${x.tf}"` : ''}/>`).join('')}</svg>`)
}

/** `kubai:name`, or the monogram the app would draw. SF Symbols exist only on Apple systems, so they become an initial. */
export function pluginIcon(plugin, size = 20) {
  const value = plugin.icon ?? ''
  const kubai = value.startsWith('kubai:') ? value.slice(6) : null
  if (kubai && icons[kubai]) return icon(kubai, size)
  const text = value && !value.includes(':') ? value : plugin.name
  return html`<span class="mono-icon">${[...text].slice(0, value && !value.includes(':') ? 2 : 1).join('')}</span>`
}

/** Line diff by longest common subsequence: [' ' | '-' | '+', line]. ponytail: O(n·m), fine for files capped at 64 KB. */
export function diffLines(before, after) {
  const a = before.split('\n'), b = after.split('\n')
  const width = b.length + 1
  const table = new Uint32Array((a.length + 1) * width)
  for (let i = a.length - 1; i >= 0; i--)
    for (let j = b.length - 1; j >= 0; j--)
      table[i * width + j] = a[i] === b[j] ? table[(i + 1) * width + j + 1] + 1
        : Math.max(table[(i + 1) * width + j], table[i * width + j + 1])
  const out = []
  let i = 0, j = 0
  while (i < a.length || j < b.length) {
    if (i < a.length && j < b.length && a[i] === b[j]) { out.push([' ', a[i]]); i++; j++ }
    else if (j >= b.length || (i < a.length && table[(i + 1) * width + j] >= table[i * width + j + 1])) out.push(['-', a[i++]])
    else out.push(['+', b[j++]])
  }
  return out
}

const slug = s => s.toLowerCase().replace(/<[^>]+>|`/g, '').replace(/[^\p{L}\p{N}]+/gu, '-').replace(/^-|-$/g, '')
const inline = s => esc(s)
  .replace(/`([^`]+)`/g, '<code>$1</code>')
  .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
  .replace(/!?\[([^\]]+)\]\(([^)\s]+)\)/g, (whole, text, url) => /^(https:\/\/|\/|#)/.test(url) ? `<a href="${url}">${text}</a>` : text)

/** Markdown subset for our own documents: headings, lists, code fences, tables, quotes, paragraphs. */
export function markdown(source) {
  const out = [], headings = []
  const lines = source.split('\n')
  const list = []
  const closeList = depth => { while (list.length > depth) out.push(`</li></${list.pop()}>`) }
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]
    let m
    if ((m = line.match(/^\s*```(\w*)/))) {
      const indent = line.match(/^\s*/)[0].length, code = []
      while (++i < lines.length && !/^\s*```/.test(lines[i])) code.push(lines[i].slice(Math.min(indent, lines[i].match(/^\s*/)[0].length)))
      if (!indent) closeList(0)
      out.push(`<pre><code>${esc(code.join('\n'))}</code></pre>`)
    } else if ((m = line.match(/^(#{1,4}) (.+)/))) {
      closeList(0)
      const id = slug(m[2])
      headings.push({ level: m[1].length, text: m[2].replace(/`/g, ''), id })
      out.push(`<h${m[1].length} id="${id}">${inline(m[2])}</h${m[1].length}>`)
    } else if ((m = line.match(/^(\s*)([-*]|\d+\.) (.+)/))) {
      const depth = Math.floor(m[1].length / 2) + 1, tag = /\d/.test(m[2]) ? 'ol' : 'ul'
      if (list.length >= depth) { closeList(depth); out.push('</li>') } else while (list.length < depth) { list.push(tag); out.push(`<${tag}>`) }
      const task = m[3].match(/^\[([ x])\] (.*)/)
      out.push(`<li>${inline(task ? task[2] : m[3])}`)
    } else if (/^\|/.test(line) && /^\|[\s:|-]+\|$/.test(lines[i + 1] ?? '')) {
      closeList(0)
      const cells = l => l.trim().slice(1, -1).split('|').map(c => inline(c.trim()))
      out.push(`<div class="table"><table><thead><tr>${cells(line).map(c => `<th>${c}</th>`).join('')}</tr></thead><tbody>`)
      for (i += 2; /^\|/.test(lines[i] ?? ''); i++) out.push(`<tr>${cells(lines[i]).map(c => `<td>${c}</td>`).join('')}</tr>`)
      i--
      out.push('</tbody></table></div>')
    } else if (!line.trim()) {
      if (!/^\s/.test(lines[i + 1] ?? '') && !/^([-*]|\d+\.) /.test(lines[i + 1] ?? '')) closeList(0)
    } else if (list.length && /^\s/.test(line)) out.push(` ${inline(line.trim())}`)
    else {
      closeList(0)
      const text = [line]
      while (lines[i + 1]?.trim() && !/^(#|\s*[-*] |\d+\. |\s*```|\|)/.test(lines[i + 1])) text.push(lines[++i])
      out.push(`<p>${inline(text.join(' ').replace(/^> ?/, ''))}</p>`)
    }
  }
  closeList(0)
  return { body: raw(out.join('\n')), headings }
}
