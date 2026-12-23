// Demos on the home page (action bar, content detection, Screen Brush, films), and search in the directory.
const zh = document.documentElement.lang === 'zh-Hans'
const t = (en, cn) => zh ? cn : en
const $ = (s, root = document) => root.querySelector(s)
const el = (tag, props = {}, ...children) => { const e = Object.assign(document.createElement(tag), props); e.append(...children); return e }
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches

// MARK: - Content detection, a small copy of what the app does offline

/** + - * / and parentheses. Returns null when the text is not a calculation. */
export function calculate(text) {
  if (!/^[\d\s.+\-*/×÷()]+$/.test(text) || !/\d\s*[+\-*/×÷]\s*[\d(]/.test(text)) return null
  const s = text.replace(/×/g, '*').replace(/÷/g, '/').replace(/\s/g, '')
  let i = 0
  const atom = () => {
    if (s[i] === '-') { i++; return -atom() }
    if (s[i] === '(') { i++; const v = sum(); if (s[i++] !== ')') throw 0; return v }
    const m = /^\d+(\.\d+)?/.exec(s.slice(i)); if (!m) throw 0
    i += m[0].length; return Number(m[0])
  }
  const product = () => { let v = atom(); while (s[i] === '*' || s[i] === '/') v = s[i++] === '*' ? v * atom() : v / atom(); return v }
  const sum = () => { let v = product(); while (s[i] === '+' || s[i] === '-') v = s[i++] === '+' ? v + product() : v - product(); return v }
  try { const v = sum(); return i === s.length && Number.isFinite(v) ? Number(v.toFixed(6)) : null } catch { return null }
}

const DAYS = zh ? ['周日', '周一', '周二', '周三', '周四', '周五', '周六'] : ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday']

/** `{ label, value }` to copy, or `{ label, show }` to open. Null when nothing special was selected. */
export function detect(text) {
  const s = text.trim()
  let m
  if ((m = /^#([\da-f]{3}|[\da-f]{6})$/i.exec(s))) {
    const hex = m[1].length === 3 ? [...m[1]].map(c => c + c).join('') : m[1]
    const value = `rgb(${[0, 2, 4].map(i => parseInt(hex.slice(i, i + 2), 16)).join(', ')})`
    return { label: value, value, color: s }
  }
  if (/^1[5-9]\d{8}$/.test(s)) {
    const label = new Date(s * 1000).toLocaleString(zh ? 'zh-CN' : 'en-US', { dateStyle: 'medium', timeStyle: 'short' })
    return { label, value: label }
  }
  if ((m = /^(\d{1,2}) (\d{1,2}) \* \* (?:([0-6])-([0-6])|\*)$/.exec(s))) {
    const at = `${m[2].padStart(2, '0')}:${m[1].padStart(2, '0')}`
    const label = m[3] ? t(`${DAYS[m[3]]} to ${DAYS[m[4]]} at ${at}`, `${DAYS[m[3]]}至${DAYS[m[4]]} ${at}`) : t(`Every day at ${at}`, `每天 ${at}`)
    return { label, value: label }
  }
  const sum = calculate(s)
  if (sum !== null) return { label: `= ${sum.toLocaleString('en-US', { maximumFractionDigits: 6 })}`, value: String(sum) }
  if (/^[[{]/.test(s)) try { return { label: t('Format JSON', '格式化 JSON'), show: JSON.stringify(JSON.parse(s), null, 2), code: true } } catch { /* not JSON */ }
  if (/^https:\/\/\S+$/.test(s)) return { label: t('Open link', '打开链接'), href: s }
  if (/^[\w.+-]+@[\w-]+\.[\w.-]+$/.test(s)) return { label: t('Write email', '写邮件'), href: `mailto:${s}` }
  if (s.length >= 12 && s.length % 4 === 0 && /^[A-Za-z\d+/]+={0,2}$/.test(s) && /[A-Z]/.test(s) && /[a-z\d]/.test(s)) try {
    const decoded = new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(atob(s), c => c.charCodeAt(0)))
    if (/^[\P{C}\s]+$/u.test(decoded)) return { label: t('Decode Base64', '解码 Base64'), show: decoded }
  } catch { /* not text */ }
  return null
}

// MARK: - Action bar

const words = s => s.trim().replace(/[.,!?。，！？]+$/, '').split(/[\s_-]+/)
const TRANSFORMS = zh
  ? [['加直角引号', s => `「${s.trim()}」`], ['Markdown 加粗', s => `**${s.trim()}**`], ['全部大写', s => s.toUpperCase()]]
  : [['UPPERCASE', s => s.toUpperCase()], ['Title Case', s => s.replace(/\S+/g, w => w[0].toUpperCase() + w.slice(1))], ['snake_case', s => words(s).join('_').toLowerCase()], ['camelCase', s => words(s).map((w, i) => i ? w[0].toUpperCase() + w.slice(1).toLowerCase() : w.toLowerCase()).join('')]]

/** Makes a bar work on whatever `text()` returns. `replace` puts a transformed text back, `translation` is a known answer. */
function wire(bar, { text, replace, translation }) {
  let typing
  const close = () => { clearInterval(typing); $('.bubble', bar)?.remove(); bar.querySelectorAll('[aria-expanded]').forEach(b => b.removeAttribute('aria-expanded')) }
  const bubble = (from, ...content) => {
    close()
    from.setAttribute('aria-expanded', 'true')
    const box = el('div', { className: 'bubble' }, ...content)
    box.setAttribute('role', 'status')
    bar.append(box)
    const over = box.getBoundingClientRect().right - innerWidth + 16
    if (over > 0) box.style.left = `${-over}px`
    return box
  }
  const copy = async (from, value, done = t('Copied', '已复制')) => {
    try { await navigator.clipboard.writeText(value); bubble(from, done) } catch { bubble(from, t('The browser blocked copying', '浏览器阻止了复制')) }
  }
  const menu = (from, items) => bubble(from, ...items).classList.add('menu')
  const link = (label, href) => el('a', { textContent: label, href, target: '_blank', rel: 'noopener' })
  const acts = {
    copy: b => copy(b, text()),
    translate: b => translation?.() ? bubble(b, translation(), el('small', { textContent: t('Example. The app uses the translator you choose.', '示例译文。App 会使用你选择的翻译服务。') }))
      : menu(b, [link(t('Open in Google Translate', '在 Google 翻译中打开'), `https://translate.google.com/?sl=auto&tl=${zh ? 'zh-CN' : 'en'}&text=${encodeURIComponent(text())}`)]),
    search: b => menu(b, [['Google', 'https://www.google.com/search?q='], ['Wikipedia', `https://${zh ? 'zh' : 'en'}.wikipedia.org/w/index.php?search=`], ['GitHub', 'https://github.com/search?q=']].map(([n, u]) => link(n, u + encodeURIComponent(text())))),
    ai: b => {
      const answer = t('In the app, this goes to the AI you connected, and the answer streams in right here. No tab, no copy and paste.', '在 App 里，所选内容会发给你接入的 AI，回答就在这里逐字出现，不用切换窗口，也不用复制粘贴。')
      const box = bubble(b, calm ? answer : '')
      let n = 0
      if (!calm) typing = setInterval(() => { box.textContent = answer.slice(0, n += 3); if (n >= answer.length) clearInterval(typing) }, 40)
    },
    speak: b => {
      if (speechSynthesis.speaking) { speechSynthesis.cancel(); return close() }
      const say = new SpeechSynthesisUtterance(text())
      say.lang = /\p{Script=Han}/u.test(say.text) ? 'zh-CN' : 'en-US'
      say.onend = close
      speechSynthesis.speak(say)
      bubble(b, t('Reading aloud. Click again to stop.', '正在朗读，再点一次停止。'))
    },
    transform: b => menu(b, TRANSFORMS.map(([label, change]) => el('button', { type: 'button', textContent: label, onclick: e => {
      e.stopPropagation()
      const result = change(text())
      if (replace) { replace(result); close() } else copy(b, result, `${result}\n${t('Copied', '已复制')}`)
    } }))),
    smart: b => {
      const found = detect(text())
      if (found.show) bubble(b, found.code ? el('pre', { textContent: found.show }) : found.show)
      else if (found.href) location.href = found.href
      else copy(b, found.value)
    }
  }
  bar.addEventListener('click', e => {
    const b = e.target.closest('[data-act]')
    if (!b) return
    b.hasAttribute('aria-expanded') && b.dataset.act !== 'speak' ? close() : acts[b.dataset.act](b)
  })
  document.addEventListener('pointerdown', e => { if (!bar.contains(e.target)) close() })
  return { close }
}

const heroBar = $('[data-hero-bar] .bar')
if (heroBar) {
  const target = $('[data-hero-text]'), original = target.textContent
  wire(heroBar, {
    text: () => target.textContent, replace: s => { target.textContent = s },
    translation: () => zh ? 'Select text anywhere.' : '选中任意文字。'
  })
  addEventListener('keydown', e => { if (e.key === 'Escape') target.textContent = original })

  // One floating bar for the note and for any text selected on the page.
  let selected = '', anchor = null
  const floating = el('div', { className: 'pop', hidden: true })
  const bar = heroBar.cloneNode(true)
  floating.append(bar)
  document.body.append(floating)
  wire(bar, { text: () => selected })
  const hide = () => { if (floating.hidden) return; floating.hidden = true; anchor?.removeAttribute('aria-expanded'); anchor = null }
  const show = (text, rect, from = null) => {
    hide()
    selected = text; anchor = from; from?.setAttribute('aria-expanded', 'true')
    $('.bubble', bar)?.remove(); $('.smart', bar)?.remove()
    const found = detect(text)
    if (found) {
      const b = el('button', { type: 'button', className: 'smart' }, found.label)
      b.dataset.act = 'smart'
      if (found.color) { const s = el('span', { className: 'swatch' }); s.style.background = found.color; b.prepend(s) }
      bar.append(b)
    }
    floating.hidden = false
    const { width, height } = floating.getBoundingClientRect()
    const above = rect.top - height - 10
    floating.style.left = `${Math.max(12, Math.min(innerWidth - width - 12, rect.left + rect.width / 2 - width / 2)) + scrollX}px`
    floating.style.top = `${(above > 8 ? above : rect.bottom + 10) + scrollY}px`
  }
  $('[data-note]').addEventListener('click', e => {
    const b = e.target.closest('button')
    if (!b) return
    show(b.textContent, b.getBoundingClientRect(), b)
    if (e.detail === 0) $('.smart', bar)?.focus()
  })
  document.addEventListener('pointerdown', e => { if (!floating.contains(e.target)) hide() })
  document.addEventListener('keydown', e => { if (e.key === 'Escape') { const back = anchor; hide(); back?.focus() } })
  document.addEventListener('pointerup', e => setTimeout(() => {
    const s = getSelection(), text = s.toString().trim()
    if (!text || floating.contains(e.target) || !$('main').contains(s.anchorNode)) return
    show(text, s.getRangeAt(0).getBoundingClientRect())
  }))
}

// MARK: - Screen Brush

const stage = $('[data-brush]')
if (stage) {
  const screen = $('.screen', stage), svg = $('svg', stage), canvas = $('canvas', stage), results = $('[data-results]', stage)
  const pen = canvas.getContext('2d')
  let points = [], drawing = false, touched = false, playing = 0
  const size = () => { const r = canvas.getBoundingClientRect(), d = devicePixelRatio; canvas.width = r.width * d; canvas.height = r.height * d; pen.scale(d, d) }
  new ResizeObserver(size).observe(canvas)
  const paint = () => {
    const { width, height } = canvas.getBoundingClientRect()
    pen.clearRect(0, 0, width, height)
    if (points.length < 2) return
    pen.beginPath()
    points.forEach(([x, y], i) => i ? pen.lineTo(x, y) : pen.moveTo(x, y))
    Object.assign(pen, { lineWidth: Math.max(14, width * .034), lineCap: 'round', lineJoin: 'round', strokeStyle: 'rgb(255 230 0 / .5)' })
    pen.stroke()
  }
  const add = card => { $('.hint', results)?.remove(); results.prepend(card); while (results.children.length > 2) results.lastChild.remove() }
  const hint = text => { results.replaceChildren(el('p', { className: 'hint', textContent: text })) }

  /** Characters under the stroke, line by line, widened to whole words in Latin text. */
  function read() {
    const origin = canvas.getBoundingClientRect(), lines = []
    for (const node of svg.querySelectorAll('text')) {
      const toScreen = node.getScreenCTM(), text = node.textContent
      const box = i => { const r = node.getExtentOfChar(i), a = new DOMPoint(r.x, r.y).matrixTransform(toScreen), b = new DOMPoint(r.x + r.width, r.y + r.height).matrixTransform(toScreen); return { l: a.x - origin.left, t: a.y - origin.top, r: b.x - origin.left, b: b.y - origin.top } }
      const first = box(0), near = points.filter(([, y]) => y > first.t && y < first.b + 5)
      if (near.length < 2) continue
      const xs = near.map(p => p[0]), left = Math.min(...xs), right = Math.max(...xs)
      let from = -1, to = -1
      for (let i = 0; i < text.length; i++) { const c = box(i), mid = (c.l + c.r) / 2; if (mid >= left - 3 && mid <= right + 3) { if (from < 0) from = i; to = i } }
      if (from < 0 || right - left < 8) continue
      const latin = c => c && /[\w'’.]/.test(c) && !/\p{Script=Han}/u.test(c)
      while (latin(text[from]) && latin(text[from - 1])) from--
      while (latin(text[to]) && latin(text[to + 1])) to++
      lines.push(text.slice(from, to + 1).trim())
    }
    return lines.filter(Boolean).join('\n')
  }

  async function shoot({ l, t: top, w, h }) {
    const r = canvas.getBoundingClientRect(), k = 640 / r.width, scale = 2
    const copy = svg.cloneNode(true)
    copy.setAttribute('width', 640 * scale); copy.setAttribute('height', 400 * scale)
    const image = new Image()
    image.src = `data:image/svg+xml,${encodeURIComponent(new XMLSerializer().serializeToString(copy))}`
    await image.decode()
    const out = el('canvas', { width: w * k * scale, height: h * k * scale })
    out.getContext('2d').drawImage(image, -l * k * scale, -top * k * scale)
    add(el('div', { className: 'shot' }, el('img', { src: out.toDataURL(), alt: t('Your screenshot', '你的截图') })))
  }

  async function finish() {
    const xs = points.map(p => p[0]), ys = points.map(p => p[1])
    const l = Math.min(...xs), top = Math.min(...ys), w = Math.max(...xs) - l, h = Math.max(...ys) - top
    const [a, b] = [points[0], points.at(-1)], closed = Math.hypot(a[0] - b[0], a[1] - b[1]) < Math.hypot(w, h) * .4
    if (closed && w > 36 && h > 36) await shoot({ l, t: top, w, h })
    else {
      const text = read()
      if (text) {
        const bar = el('div', { className: 'bar' })
        for (const act of ['copy', 'search', 'speak']) bar.append($(`[data-act=${act}]`, heroBar).cloneNode(true))
        wire(bar, { text: () => text })
        const p = el('p'); p.innerText = text
        add(el('div', { className: 'ocr' }, p, bar))
      } else hint(t('No text under that stroke. Highlight a line, or circle the diagram.', '这一笔下面没有文字。试试涂抹一行字，或圈住示意图。'))
    }
    setTimeout(() => { if (!drawing) { points = []; paint() } }, calm ? 0 : 500)
  }

  const at = e => { const r = canvas.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top] }
  screen.addEventListener('pointerdown', e => { touched = drawing = true; playing++; screen.setPointerCapture(e.pointerId); points = [at(e)]; paint() })
  screen.addEventListener('pointermove', e => { if (drawing) { points.push(at(e)); paint() } })
  screen.addEventListener('pointerup', () => { if (!drawing) return; drawing = false; if (points.length > 3) finish(); else { points = []; paint() } })
  screen.addEventListener('pointercancel', () => { drawing = false; points = []; paint() })

  /** Draws a sample stroke the way a hand would. */
  async function play(kind) {
    const mine = ++playing, r = canvas.getBoundingClientRect()
    const target = kind === 'text' ? svg.querySelectorAll('text')[2] : $('g[transform]', svg)
    const b = target.getBoundingClientRect(), l = b.left - r.left, top = b.top - r.top
    const path = kind === 'text'
      ? Array.from({ length: 40 }, (_, i) => [l + b.width * i / 39, top + b.height * .55 + Math.sin(i / 5) * 1.5])
      : Array.from({ length: 64 }, (_, i) => { const a = -2.2 + i / 63 * 6.35; return [l + b.width / 2 + Math.cos(a) * b.width * .54, top + b.height / 2 + Math.sin(a) * b.height * .58] })
    points = []
    for (const p of path) {
      if (mine !== playing) return
      points.push(p)
      if (!calm) { paint(); await new Promise(requestAnimationFrame) }
    }
    paint()
    await finish()
  }
  stage.addEventListener('click', e => { const kind = e.target.closest('.stage-actions [data-play]')?.dataset.play; if (kind) { touched = true; play(kind) } })
  new IntersectionObserver(async ([entry], observer) => {
    if (!entry.isIntersecting) return
    observer.disconnect()
    if (touched) return
    await play('text')
    if (!calm) await new Promise(r => setTimeout(r, 1100))
    if (!touched) play('shot')
  }, { threshold: .7 }).observe(screen)
}

// MARK: - Films

/** They play while on screen. Pausing one by hand keeps it paused; with reduced motion they wait for the button. */
for (const button of document.querySelectorAll('[data-film]')) {
  const figure = button.parentElement, video = $('video', figure)
  let held = calm
  const show = () => { figure.classList.toggle('playing', !video.paused); button.ariaLabel = video.paused ? button.dataset.play : button.dataset.pause }
  video.addEventListener('play', show)
  video.addEventListener('pause', show)
  button.addEventListener('click', () => { held = !video.paused; held ? video.pause() : video.play().catch(() => {}) })
  new IntersectionObserver(([entry]) => { if (!entry.isIntersecting) video.pause(); else if (!held) video.play().catch(() => {}) }, { threshold: .35 }).observe(video)
}

// MARK: - Plugin directory

const filters = $('[data-filters]')
if (filters) {
  const rows = [...document.querySelectorAll('.plugin')], empty = $('[data-empty]')
  const apply = () => {
    const q = filters.q.value.trim().toLowerCase().split(/\s+/), kind = filters.kind.value
    let shown = 0
    for (const row of rows) {
      const match = (kind === 'all' || row.dataset.group === kind) && q.every(w => row.dataset.text.includes(w))
      row.hidden = !match
      shown += match
    }
    empty.hidden = shown > 0
  }
  filters.addEventListener('input', apply)
  filters.addEventListener('submit', e => e.preventDefault())
  apply()
}

document.addEventListener('click', e => {
  const id = e.target.closest('[data-install]')?.dataset.install, help = $('[data-install-help]')
  if (!id || !help) return
  $('[data-file]', help).href = `/plugins/${id}.paio`
  help.hidden = false
  clearTimeout(help.timer)
  help.timer = setTimeout(() => { help.hidden = true }, 12_000)
})
