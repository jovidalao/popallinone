// Demos (action bar, content detection, Screen Brush, redaction) and search in the directory.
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
    return { label, value: label, icon: 'clock' }
  }
  if ((m = /^(\d{1,2}) (\d{1,2}) \* \* (?:([0-6])-([0-6])|\*)$/.exec(s))) {
    const at = `${m[2].padStart(2, '0')}:${m[1].padStart(2, '0')}`
    const label = m[3] ? t(`${DAYS[m[3]]} to ${DAYS[m[4]]} at ${at}`, `${DAYS[m[3]]}至${DAYS[m[4]]} ${at}`) : t(`Every day at ${at}`, `每天 ${at}`)
    return { label, value: label, icon: 'clock' }
  }
  if ((m = /^(\d+(?:\.\d+)?)\s?(kg|lb)$/.exec(s))) {
    const value = m[2] === 'lb' ? `${+(m[1] * .45359237).toFixed(2)} ${t('kg', '千克')}` : `${+(m[1] / .45359237).toFixed(2)} lb`
    return { label: `= ${value}`, value, icon: 'ruler' }
  }
  const sum = calculate(s)
  if (sum !== null) return { label: `= ${sum.toLocaleString('en-US', { maximumFractionDigits: 6 })}`, value: String(sum), icon: 'calculator' }
  if (/^[[{]/.test(s)) try { return { label: t('Format JSON', '格式化 JSON'), show: JSON.stringify(JSON.parse(s), null, 2), code: true, icon: 'code' } } catch { /* not JSON */ }
  if (/^https:\/\/\S+$/.test(s)) return { label: t('Open link', '打开链接'), href: s, icon: 'external-link' }
  if (/^[\w.+-]+@[\w-]+\.[\w.-]+$/.test(s)) return { label: t('Write email', '写邮件'), href: `mailto:${s}`, icon: 'mail' }
  if (s.length >= 12 && s.length % 4 === 0 && /^[A-Za-z\d+/]+={0,2}$/.test(s) && /[A-Z]/.test(s) && /[a-z\d]/.test(s)) try {
    const decoded = new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(atob(s), c => c.charCodeAt(0)))
    if (/^[\P{C}\s]+$/u.test(decoded)) return { label: t('Decode Base64', '解码 Base64'), show: decoded, icon: 'lock' }
  } catch { /* not text */ }
  return null
}

// MARK: - Panels, wired up to do what they do in the app

const wait = ms => new Promise(r => setTimeout(r, ms))
const words = s => s.trim().replace(/[.,!?。，！？]+$/, '').split(/[\s_-]+/)
const TRANSFORMS = zh
  ? [['加直角引号', s => `「${s.trim()}」`], ['Markdown 加粗', s => `**${s.trim()}**`]]
  : [['UPPERCASE', s => s.toUpperCase()], ['camelCase', s => words(s).map((w, i) => i ? w[0].toUpperCase() + w.slice(1).toLowerCase() : w.toLowerCase()).join('')]]
let copies = 0
/** A fresh copy of a panel. Its icons' masks get names of their own, or hiding one copy would break the others. */
function panel(id) {
  const node = $(`#${id}`).content.firstElementChild.cloneNode(true), n = ++copies
  for (const mask of node.querySelectorAll('mask')) { mask.nextElementSibling.setAttribute('mask', `url(#${mask.id}-${n})`); mask.id += `-${n}` }
  return node
}

/** Writes text the way an answer streams in. */
function stream(node, text) {
  clearInterval(node.timer)
  let n = 0
  node.textContent = calm ? text : ''
  if (!calm) node.timer = setInterval(() => { node.textContent = text.slice(0, n += zh ? 1 : 3); if (n >= text.length) clearInterval(node.timer) }, 34)
}

/**
 * Makes a panel's buttons work. `text()` is what they act on, `translation()` a known answer `{ from, to, source, text }`,
 * `found` is what the suggested button stands for, `swap(card)` puts another panel in this one's place, `close()` removes it, `acts` adds the buttons of one kind of card and gets `bubble` to answer with.
 */
function wire(root, { text, translation, swap, close, found, acts: more = {} }) {
  const settle = () => { $('.bubble', root)?.remove(); root.querySelectorAll('[aria-expanded]').forEach(b => b.removeAttribute('aria-expanded')) }
  const bubble = (from, ...content) => {
    settle()
    from.setAttribute('aria-expanded', 'true')
    const box = el('div', { className: 'bubble' }, ...content)
    box.setAttribute('role', 'status')
    const host = from.closest('.bar') ?? root
    host.append(box)
    const edge = (root.closest('.desk') ?? document.documentElement).getBoundingClientRect(), r = box.getBoundingClientRect()
    if (r.right > edge.right - 12) box.style.left = `${edge.right - 12 - r.right}px`
    if (r.bottom > edge.bottom - 8 && root.closest('.desk')) box.classList.add('above')
    return box
  }
  const copy = async (from, value) => {
    try { await navigator.clipboard.writeText(value); bubble(from, t('Copied', '已复制')) } catch { bubble(from, t('The browser blocked copying', '浏览器阻止了复制')) }
  }
  const menu = (from, items) => bubble(from, ...items).classList.add('menu')
  const link = (label, href) => el('a', { textContent: label, href, target: '_blank', rel: 'noopener' })
  const acts = {
    copy: b => copy(b, text()),
    translate: b => {
      const known = translation?.()
      if (!known) return menu(b, [link(t('Open in Google Translate', '在 Google 翻译中打开'), `https://translate.google.com/?sl=auto&tl=${zh ? 'zh-CN' : 'en'}&text=${encodeURIComponent(text())}`)])
      const card = panel('translate')
      $('[data-from]', card).textContent = known.from; $('[data-to]', card).textContent = known.to
      $('[data-source]', card).textContent = known.source.replace(/\n/g, ' ')
      const answer = $('p[data-text]', card)
      wire(card, { text: () => known.text, close, acts: {
        back: (b, bubble) => bubble(b, t('Translates the result back to the source language to verify meaning.', '将译文回译至源语言，便于核对语义是否准确。')),
        explain: (b, bubble) => bubble(b, t('Select a word in the original text to have AI explain it in context.', '选中原文中的词语后，调用 AI 结合语境进行解释。')),
        other: (b, bubble) => bubble(b, t('Expands this engine’s translation inline for side-by-side comparison.', '在此展开该引擎的译文，与上方结果进行对照。'))
      } })
      swap(card)
      stream(answer, known.text)
    },
    save: b => bubble(b, t('Saves to Apple Notes, Obsidian, Notion, Logseq, Bear or a Markdown file.', '保存至 Apple 备忘录、Obsidian、Notion、Logseq、Bear 或 Markdown 文件。')),
    ai: b => stream(bubble(b), t('Sends the selection to your configured AI provider and streams the response here.', '将选中内容发送至已配置的 AI 服务，回答将在此流式输出。')),
    search: b => menu(b, [link(t('Search Google', '用 Google 搜索'), `https://www.google.com/search?q=${encodeURIComponent(text())}`)]),
    more: b => menu(b, [
      el('button', { type: 'button', textContent: t('Read aloud', '朗读'), onclick: e => { e.stopPropagation(); acts.speak(b) } }),
      ...TRANSFORMS.map(([label, change]) => el('button', { type: 'button', textContent: label, onclick: e => { e.stopPropagation(); copy(b, change(text())) } }))
    ]),
    speak: b => {
      if (speechSynthesis.speaking) { speechSynthesis.cancel(); return settle() }
      const say = new SpeechSynthesisUtterance(text())
      say.lang = /\p{Script=Hiragana}/u.test(say.text) ? 'ja-JP' : /\p{Script=Han}/u.test(say.text) ? 'zh-CN' : 'en-US'
      say.onend = settle
      speechSynthesis.speak(say)
      bubble(b, t('Reading aloud. Click again to stop.', '正在朗读，再点一次停止。'))
    },
    smart: b => {
      if (found.show) bubble(b, found.code ? el('pre', { textContent: found.show }) : found.show)
      else if (found.href) location.href = found.href
      else copy(b, found.value)
    },
    pin: b => b.setAttribute('aria-pressed', String(b.ariaPressed !== 'true')),
    close: () => close(),
    ...more
  }
  root.addEventListener('click', e => {
    const b = e.target.closest('[data-act]')
    if (!b) return
    b.hasAttribute('aria-expanded') && b.dataset.act !== 'speak' ? settle() : acts[b.dataset.act](b, bubble)
  })
  document.addEventListener('pointerdown', e => { if (!root.contains(e.target)) settle() })
}

/** Puts what was recognized in the bar's place for it, where the app puts it. */
function suggest(bar, found) {
  if (!found) return
  const b = el('button', { type: 'button' })
  b.dataset.act = 'smart'
  if (found.color) { const s = el('span', { className: 'swatch' }); s.style.background = found.color; b.append(s) } else b.append($(`[data-icon=${found.icon}] svg`, $('#icons').content).cloneNode(true))
  b.append(found.label)
  $('.slot', bar).replaceChildren(b)
}

/**
 * Where a popup opens beside the selected `text`: on its own side, on the other one, or past the `others` that are
 * there already. The rule of BarPlacement.swift. Everything is a rectangle on the screen.
 */
export function beside({ text, width, height, gap = 10, above = true, room, others = [] }) {
  const left = Math.max(room.left + 10, Math.min(room.right - width - 10, (text.left + text.right - width) / 2))
  const near = up => up ? text.top - height - gap : text.bottom + gap
  const past = up => up ? Math.min(...others.map(o => o.top)) - height - 6 : Math.max(...others.map(o => o.bottom)) + 6
  const fits = top => top > room.top + 6 && top + height < room.bottom - 6
  const free = top => others.every(o => top + height + 6 <= o.top || top >= o.bottom + 6 || left + width + 6 <= o.left || left >= o.right + 6)
  const places = [near(above), near(!above), past(above), past(!above)]
  return { left, top: places.find(top => fits(top) && free(top)) ?? places.find(fits) ?? near(false) }
}

/** The bar that follows a selection, inside a demo or over the whole page. */
function popup(host) {
  const box = el('div', { className: 'pop', hidden: true })
  host.append(box)
  let anchor = null
  const hide = () => { box.hidden = true; box.replaceChildren(); anchor?.removeAttribute('aria-expanded'); anchor = null }
  const put = (content, rect, { gap = host.matches('.carousel-stage') ? 26 : 10, room = host } = {}) => {
    box.replaceChildren(content)
    box.hidden = false
    const page = host === document.body, o = page ? { left: -scrollX, top: -scrollY } : host.getBoundingClientRect(), { width, height } = box.getBoundingClientRect()
    if (host.matches('.hero') && !content.matches('.bar')) {
      const title = $('h1', host).getBoundingClientRect(), left = title.right - o.left + 40, beside = left + width + 20 < o.width
      box.style.left = `${beside ? left : Math.max(20, (o.width - width) / 2)}px`
      box.style.top = `${beside ? title.top - o.top : host.clientHeight - height - 72}px`
      return
    }
    const title = host.matches('.hero') ? $('h1', host).getBoundingClientRect() : null
    const secondLine = title && rect.top > title.top + 12
    const others = [...document.querySelectorAll('.foreign:not([hidden])')].filter(e => e !== box).map(e => e.getBoundingClientRect())
    const { left, top } = beside({ text: rect, width, height, gap, above: content.matches('.bar, .ask') && !secondLine, others, room: page ? { left: 0, top: 0, right: innerWidth, bottom: innerHeight } : room.getBoundingClientRect() })
    box.style.left = `${left - o.left}px`
    box.style.top = `${top - o.top}px`
  }
  const show = (text, rect, { from = null, line = null } = {}) => {
    hide()
    anchor = from; from?.setAttribute('aria-expanded', 'true')
    const bar = panel('bar'), found = from?.dataset.says ? { label: from.dataset.label, show: from.dataset.says, icon: from.dataset.icon } : detect(text)
    wire(bar, {
      text: () => text, close: hide, found, swap: card => put(card, rect),
      translation: () => line && { from: line.dataset.from, to: line.dataset.to, source: line.textContent, text: line.dataset.translation }
    })
    suggest(bar, found)
    put(bar, rect)
    return bar
  }
  return { box, show, hide, put, anchor: () => anchor }
}

/** The pointer that shows a demo until the visitor takes over. */
function pointer(host) {
  const cursor = $('.cursor', host)
  const at = (x, y) => { const r = host.getBoundingClientRect(); return `translate(${x - r.left}px, ${y - r.top}px)` }
  const move = async (x, y, ms) => {
    const to = at(x, y)
    await cursor.animate([{ transform: cursor.style.transform || to }, { transform: to }], { duration: calm ? 0 : ms, easing: 'cubic-bezier(.45, 0, .2, 1)' }).finished
    cursor.style.transform = to
  }
  return { cursor, at, move }
}
const mark = range => { if (globalThis.Highlight) range ? CSS.highlights.set('demo', new Highlight(range)) : CSS.highlights.delete('demo') }
/** Drags over a piece of text the way a hand does, until `over()`. */
async function sweep(node, { cursor, at, move }, over) {
  const range = document.createRange(), n = node.length
  range.setStart(node, 0); range.setEnd(node, 1)
  const start = range.getBoundingClientRect()
  await move(start.left, start.top + start.height * .6, 900); if (over()) return
  await wait(calm ? 0 : 200)
  for (let i = calm ? n : 1; !over(); i += Math.ceil(n / 50)) {
    range.setEnd(node, Math.min(n, i))
    const last = [...range.getClientRects()].at(-1)
    cursor.style.transform = at(last.right, last.top + last.height * .6)
    mark(range)
    if (i >= n) return range
    await wait(26)
  }
}

if ($('#bar')) {
  const floating = popup(document.body)
  let fresh = false // a press that selects nothing must not bring back the bar of an older selection
  document.addEventListener('selectionchange', () => { fresh = true })
  document.addEventListener('pointerdown', e => { fresh = false; if (!floating.box.contains(e.target)) floating.hide() })
  document.addEventListener('keydown', e => { if (e.key === 'Escape') { const back = floating.anchor(); floating.hide(); back?.focus() } })
  document.addEventListener('pointerup', e => setTimeout(() => {
    const s = getSelection(), text = s.toString().trim()
    if (!fresh || !text || e.target.closest?.('.pop, .glass, [data-brush], [data-note-carousel]') || !$('main').contains(s.anchorNode)) return
    const line = s.anchorNode.parentElement.closest('[data-line]')
    floating.show(text, s.getRangeAt(0).getBoundingClientRect(), { line: line?.contains(s.focusNode) ? line : null })
  }))
}

// MARK: - Offline content recognition single-line carousel

const carousel = $('[data-note-carousel]')
if (carousel && $('#bar')) {
  const slides = [...carousel.querySelectorAll('[data-slide]')], tabs = [...carousel.querySelectorAll('[data-slide-to]')], { cursor, at, move } = pointer(carousel), pop = popup(carousel)
  let index = 0, run = 0, visible = false, pausedUntil = 0
  const selectSlide = i => {
    index = (i + slides.length) % slides.length
    pop.hide()
    cursor.classList.remove('on')
    slides.forEach((s, k) => { s.hidden = k !== index; s.classList.toggle('active', k === index) })
    tabs.forEach((b, k) => b.setAttribute('aria-selected', String(k === index)))
    return $('button', slides[index])
  }
  const openFor = btn => pop.show(btn.textContent, btn.getBoundingClientRect(), { from: btn })

  async function loop(startAt = index) {
    const mine = ++run, over = () => mine !== run
    index = startAt
    while (!over()) {
      while (!over() && (!visible || document.hidden || Date.now() < pausedUntil)) await wait(250)
      if (over()) return
      const btn = selectSlide(index)
      if (calm) { openFor(btn); return }
      await wait(420); if (over()) return
      const br = btn.getBoundingClientRect(), sr = carousel.getBoundingClientRect()
      cursor.style.transform = at(sr.left + sr.width * .62, sr.top + sr.height * .72)
      cursor.classList.add('on')
      await move(br.left + br.width / 2, br.top + br.height * .55, 480); if (over()) return
      btn.classList.add('clicking')
      await wait(120); if (over()) return
      btn.classList.remove('clicking')
      const bar = openFor(btn)
      const smart = $('.slot button', bar)
      const hasDetail = Boolean(btn.dataset.says || detect(btn.textContent)?.show)
      if (hasDetail && smart) {
        await wait(520); if (over()) return
        const tr = smart.getBoundingClientRect()
        await move(tr.left + tr.width / 2, tr.top + tr.height * .55, 420); if (over()) return
        smart.classList.add('hover')
        await wait(240); if (over()) return
        smart.click()
        smart.classList.remove('hover')
        await wait(220); if (over()) return
        cursor.classList.remove('on')
        await wait(2600); if (over()) return
      } else {
        await wait(320); if (over()) return
        cursor.classList.remove('on')
        await wait(2200); if (over()) return
      }
      index = (index + 1) % slides.length
    }
  }

  carousel.addEventListener('click', e => {
    const tab = e.target.closest('[data-slide-to]')
    if (tab) {
      run++; pausedUntil = Date.now() + 7000
      const btn = selectSlide(Number(tab.dataset.slideTo))
      openFor(btn)
      if (!calm) loop((index + 1) % slides.length)
      return
    }
    const token = e.target.closest('.carousel-line button')
    if (token) {
      run++; pausedUntil = Date.now() + 7000
      cursor.classList.remove('on')
      const bar = openFor(token)
      if (e.detail === 0) $('.slot button', bar)?.focus()
      if (!calm) loop((index + 1) % slides.length)
    }
  })
  carousel.addEventListener('pointerenter', () => { pausedUntil = Math.max(pausedUntil, Date.now() + 4000) })
  carousel.addEventListener('pointerdown', e => { if (pop.box.contains(e.target)) { run++; cursor.classList.remove('on'); pausedUntil = Date.now() + 8000; if (!calm) loop((index + 1) % slides.length) } })

  new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting
    if (visible && run === 0) loop(0)
  }, { threshold: .35 }).observe(carousel)
}

// MARK: - Selecting, shown by a pointer until the visitor does it

for (const desk of document.querySelectorAll('[data-select]')) {
  const line = $('[data-line]', desk), node = line.firstChild, hand = pointer(desk), { cursor, at, move } = hand, pop = popup(desk)
  let run = 0
  const clearMark = () => { mark(null); if (line.matches('.picked')) line.classList.add('cleared') }
  const stop = () => { run++; clearMark(); pop.hide(); cursor.classList.remove('on') }
  async function play() {
    stop()
    const mine = run, over = () => mine !== run
    const range = document.createRange(), r = desk.getBoundingClientRect()
    range.selectNodeContents(node)
    cursor.style.transform = at(r.left + r.width * .62, r.top + r.height * .8)
    cursor.classList.add('on')
    if (line.matches('.picked')) { // selected by its own animation, which the pointer follows
      const { left, right, bottom } = line.getBoundingClientRect()
      line.classList.remove('cleared')
      line.classList.add('still'); line.getBoundingClientRect(); line.classList.remove('still') // from the start again
      cursor.style.transform = at(left, bottom - 24)
      await wait(calm ? 0 : 500); if (over()) return
      await move(right, bottom - 24, 700); if (over()) return
    } else if (!await sweep(node, hand, over)) return
    await wait(calm ? 0 : 250); if (over()) return
    const bar = pop.show(node.data, range.getBoundingClientRect(), { line })
    const b = $('[data-act=translate]', bar), to = b.getBoundingClientRect()
    await wait(calm ? 0 : 700); if (over()) return
    await move(to.left + to.width / 2, to.top + to.height * .6, 700); if (over()) return
    b.classList.add('hover')
    await wait(calm ? 0 : 450); if (over()) return
    b.click()
    clearMark()
    await wait(calm ? 0 : 600); if (over()) return
    cursor.classList.remove('on')
  }
  desk.addEventListener('pointerdown', e => { if (!pop.box.contains(e.target) && !e.target.closest('[data-replay]')) stop(); else if (pop.box.contains(e.target)) { run++; clearMark(); cursor.classList.remove('on') } })
  $('[data-replay]', desk).addEventListener('click', play)
  new IntersectionObserver(([entry], observer) => { if (entry.isIntersecting) { observer.disconnect(); if (!calm) play() } }, { threshold: .5 }).observe(desk)
}

// The films start when they come into view; CSS does the rest. Side by side, the second waits for the first.
for (const film of document.querySelectorAll('[data-film]')) new IntersectionObserver(([entry], observer) => {
  if (!entry.isIntersecting) return
  observer.disconnect()
  setTimeout(() => film.classList.add('on'), innerWidth > 860 ? Number(film.dataset.film) : 0)
}, { threshold: .4 }).observe(film)

// MARK: - Reading aloud, with the voice of the browser

const strip = $('[data-speech]')
if (strip && globalThis.speechSynthesis) {
  const [back, play, next, place, speed, voice, stop] = strip.children, rate = $('select', speed), who = $('select', voice), poem = $('[data-poem]'), mute = $('[data-mute]')
  const text = () => poem.innerText // asked for each time: while its tab is closed it has no line breaks
  // As in the app: robots, bells and voices that send the text to a server are not on offer.
  const ROBOTS = /^(Albert|Bad News|Bahh|Bells|Boing|Bubbles|Cellos|Eddy|Flo|Fred|Good News|Grandma|Grandpa|Jester|Junior|Kathy|Organ|Ralph|Reed|Rocko|Sandy|Shelley|Superstar|Trinoids|Whisper|Wobble|Zarvox)\b/
  let voices = [], from = 0, saying = null, over = false, held = false, later
  const show = () => {
    const at = over ? 1 : from / text().length || 0
    strip.dataset.now = saying ? 'on' : over ? 'over' : 'off'
    play.ariaLabel = saying ? t('Pause', '暂停') : over ? t('Read again', '重新朗读') : t('Play', '播放')
    if (!held) { place.value = at * 100; place.style.setProperty('--at', at) }
  }
  const hush = () => { saying = null; clearTimeout(later); speechSynthesis.cancel() }
  const end = () => { hush(); over = true; from = text().length; show() }
  // Every change ends the voice and starts it again at the last word: pause() and resume() get stuck in some browsers.
  const say = () => {
    const wait = saying ? 80 : 0
    hush()
    const start = over ? 0 : from, now = Object.assign(new SpeechSynthesisUtterance(text().slice(start)), { lang: 'en-US', rate: Number(rate.value), voice: voices[who.selectedIndex] ?? null })
    now.onboundary = e => { if (now === saying) { from = start + e.charIndex; show() } }
    let heard = false
    now.onstart = () => { heard = true; mute.hidden = true }
    now.onend = now.onerror = e => { if (now !== saying) return; if (heard && e.type === 'end') return end(); saying = null; mute.hidden = heard; show() }
    from = start; over = false; saying = now
    // Chrome loses about one in ten that follow a cancel() at once. The first may not wait: Safari wants it within the click.
    if (wait) later = setTimeout(() => speechSynthesis.speak(now), wait); else speechSynthesis.speak(now)
    show()
  }
  /** Back leads to the start of this sentence first, and to the one before while it is still in its first words. */
  const skip = step => {
    const starts = [...new Intl.Segmenter('en', { granularity: 'sentence' }).segment(text())].filter(s => s.segment.trim()).map(s => s.index)
    const now = starts.findLastIndex(i => i <= from), said = text().slice(starts[now], from).split(/\s+/).length - 1
    const to = step > 0 ? now + 1 : said > 2 ? now : Math.max(0, now - 1)
    if (to === starts.length) return end()
    from = starts[to]; over = false; say()
  }
  const list = () => {
    const kept = voices[who.selectedIndex]?.voiceURI
    voices = speechSynthesis.getVoices().filter(v => v.lang.startsWith('en') && v.localService && !ROBOTS.test(v.name))
    who.replaceChildren(...voices.map(v => new Option(`${v.name.replace(/ \(English.*/, '')} (${v.lang.replace('_', '-')})`)))
    const best = [v => v.voiceURI === kept, v => v.default, v => /US$/.test(v.lang), () => true].map(is => voices.findIndex(is)).find(i => i >= 0)
    if (best >= 0) who.selectedIndex = best
    voice.hidden = voices.length < 2
  }
  back.addEventListener('click', () => skip(-1))
  next.addEventListener('click', () => skip(1))
  play.addEventListener('click', () => { if (saying) { hush(); show() } else say() })
  place.addEventListener('input', () => { held = true; place.style.setProperty('--at', place.value / 100) })
  place.addEventListener('change', () => {
    held = false; over = false
    if (place.value >= 100) return end()
    from = text().slice(0, place.value / 100 * text().length).search(/\S*$/)
    say()
  })
  place.addEventListener('keydown', e => { const step = { ArrowRight: 1, ArrowUp: 1, ArrowLeft: -1, ArrowDown: -1 }[e.key]; if (step) { e.preventDefault(); skip(step) } })
  rate.addEventListener('change', () => { speed.firstChild.textContent = `${rate.value}×`; if (saying) say() })
  who.addEventListener('change', () => { if (saying) say() })
  const reset = () => { hush(); over = false; from = 0; show() }
  stop.addEventListener('click', reset)
  $('.scenes').addEventListener('change', e => { if (e.target.type === 'radio') reset() })
  addEventListener('pagehide', () => { hush(); show() })
  list(); speechSynthesis.addEventListener?.('voiceschanged', list)
}

// MARK: - Keeping clear of the popup another app opens

const thread = $('[data-avoid]')
if (thread && $('#bar')) {
  const log = $('.log', thread), quote = $('[data-quote]', thread), lines = [...log.querySelectorAll('[data-line]')], hand = pointer(thread), { cursor, at, move } = hand
  const ours = popup(thread), theirs = popup(thread), ask = el('button', { type: 'button', className: 'ask', textContent: t('Ask ChatGPT', '询问 ChatGPT') })
  let run = 0, asked = ''
  theirs.box.classList.add('foreign')
  const stop = () => { run++; mark(null); ours.hide(); theirs.hide(); cursor.classList.remove('on') }
  /** ChatGPT opens its button 8 px above the text, or below when the conversation has no room above. */
  const open = range => { asked = range.toString(); theirs.put(ask, range.getBoundingClientRect(), { gap: 8, room: log }) }
  async function play() {
    stop()
    quote.hidden = true
    const mine = run, over = () => mine !== run, r = thread.getBoundingClientRect()
    cursor.style.transform = at(r.left + r.width * .7, r.top + r.height * .8)
    for (const line of calm ? lines.slice(-1) : lines) { // the question has no room above, the answer has
      ours.hide(); theirs.hide()
      cursor.classList.toggle('on', !calm)
      const range = await sweep(line.firstChild, hand, over); if (!range) return
      open(range)
      await wait(calm ? 0 : 260); if (over()) return
      ours.show(range.toString(), range.getBoundingClientRect(), { line })
      await wait(calm ? 0 : 1800); if (over()) return
    }
    for (const b of calm ? [] : [ask, $('[data-act=translate]', ours.box)]) { // both can be reached
      const to = b.getBoundingClientRect()
      await move(to.left + to.width / 2, to.top + to.height * .6, 700); if (over()) return
      b.classList.add('hover')
      await wait(600); if (over()) return
      b.classList.remove('hover')
    }
    cursor.classList.remove('on')
  }
  ask.addEventListener('click', () => { quote.textContent = asked; quote.hidden = false; getSelection().removeAllRanges(); stop() })
  $('[data-replay]', thread).addEventListener('click', play)
  // The visitor may select anything here. This runs before the bar of the page looks for a free place.
  document.addEventListener('pointerdown', e => { if (!e.target.closest('.pop, [data-replay]') && (thread.contains(e.target) || ours.box.hidden)) stop() })
  thread.addEventListener('pointerup', e => setTimeout(() => {
    const s = getSelection()
    if (!e.target.closest('.pop') && s.toString().trim() && log.contains(s.anchorNode)) open(s.getRangeAt(0))
  }))
  new IntersectionObserver(([entry], observer) => { if (entry.isIntersecting) { observer.disconnect(); play() } }, { threshold: .6 }).observe(thread)
}

// MARK: - Screenshot card and redaction

/** Fills a screenshot card with a picture. `boxes` are the private details found in it, in percent `[x, y, width, height]`. */
function screenshot(card, picture, { boxes = [], close = () => card.remove() } = {}) {
  const canvas = $('canvas', card), pen = canvas.getContext('2d'), pill = $('.pill', card)
  const { width, height } = canvas
  pen.imageSmoothingQuality = 'high'
  let base = picture, marks = [], tool = 'mask', found = boxes, from = null
  const fit = Math.min(308 / width, Math.max(110, Math.min(200, 308 * height / width)) / height)
  canvas.style.width = `${width * fit}px`
  const unit = width / 100, tall = height / 100
  const stamp = (kind, [x, y, w, h], editing) => {
    const box = [x * unit, y * tall, w * unit, h * tall]
    if (kind === 'mosaic') {
      const few = el('canvas', { width: Math.max(2, Math.round(box[2] / 18 * (width > 700 ? 1 : 2))), height: Math.max(1, Math.round(box[3] / 18 * (width > 700 ? 1 : 2))) })
      few.getContext('2d').drawImage(base, ...box, 0, 0, few.width, few.height)
      pen.imageSmoothingEnabled = false; pen.drawImage(few, ...box); pen.imageSmoothingEnabled = true
      return
    }
    pen.beginPath(); pen.roundRect(...box, 4 / fit)
    if (kind === 'box') { Object.assign(pen, { strokeStyle: '#ff3b30', lineWidth: 2 / fit }); pen.stroke(); return }
    pen.fillStyle = 'rgb(20 23 28)'; pen.fill()
    if (editing) { Object.assign(pen, { strokeStyle: 'rgb(255 255 255 / .35)', lineWidth: 1 / fit }); pen.stroke() }
  }
  const draw = editing => { pen.clearRect(0, 0, width, height); pen.drawImage(base, 0, 0, width, height); for (const [kind, box] of marks) stamp(kind, box, editing) }
  const label = () => { pill.classList.toggle('found', found.length > 0); $('b', pill).textContent = t(`${found.length} Found · Redact`, `检出 ${found.length} 处 · 一键打码`) }
  const edit = on => { card.classList.toggle('editing', on); $('[data-actions]', card).hidden = on; $('[data-editor]', card).hidden = !on; pill.disabled = on; draw(on) }
  const note = t('In the app this works on the picture itself.', '在 App 里，它会直接处理这张图片。')
  wire(card, { text: () => note, close, acts: {
    copy: b => canvas.toBlob(async blob => {
      let done = true
      try { await navigator.clipboard.write([new ClipboardItem({ 'image/png': blob })]) } catch { done = false }
      b.classList.toggle('done', done)
      setTimeout(() => b.classList.remove('done'), 1100)
    }),
    translate: (b, bubble) => bubble(b, t('The app reads the words in the picture and translates them.', 'App 会识别图里的文字并翻译。')),
    more: (b, bubble) => bubble(b, t('Save the file, share it, or read its text.', '存成文件、分享，或识别其中的文字。')),
    redact: () => { marks = found.map(box => ['mask', box]); edit(true); $('[data-tool]', card).focus({ preventScroll: true }) },
    undo: () => { marks.pop(); draw(true) },
    cancel: () => { marks = []; edit(false); pill.focus({ preventScroll: true }) },
    apply: () => {
      if (!marks.length) return edit(false)
      draw(false)
      const next = el('canvas', { width, height })
      next.getContext('2d').drawImage(canvas, 0, 0)
      // Anything found but left uncovered stays reported, as in the app.
      found = found.filter(([x, y, w, h]) => !marks.some(([kind, [a, b, c, d]]) => kind !== 'box' && a <= x + 1 && b <= y + 1 && a + c >= x + w - 1 && b + d >= y + h - 1))
      base = next; marks = []; label(); edit(false); pill.focus({ preventScroll: true })
    }
  } })
  card.addEventListener('click', e => {
    const b = e.target.closest('[data-tool]')
    if (!b) return
    tool = b.dataset.tool
    card.querySelectorAll('[data-tool]').forEach(x => x.setAttribute('aria-pressed', String(x === b)))
  })
  const spot = e => { const r = canvas.getBoundingClientRect(); return [Math.max(0, Math.min(100, (e.clientX - r.left) / r.width * 100)), Math.max(0, Math.min(100, (e.clientY - r.top) / r.height * 100))] }
  canvas.addEventListener('pointerdown', e => { if (!card.classList.contains('editing')) return; from = spot(e); marks.push([tool, [...from, 0, 0]]); canvas.setPointerCapture(e.pointerId) })
  canvas.addEventListener('pointermove', e => { if (!from) return; const [x, y] = spot(e); marks[marks.length - 1][1] = [Math.min(x, from[0]), Math.min(y, from[1]), Math.abs(x - from[0]), Math.abs(y - from[1])]; draw(true) })
  const end = () => { if (!from) return; from = null; const [, , w, h] = marks.at(-1)[1]; if (w < 1 || h < 1) marks.pop(); draw(true) }
  canvas.addEventListener('pointerup', end)
  canvas.addEventListener('pointercancel', end)
  label(); draw(false)
}

const redact = $('[data-redact]')
if (redact) {
  const fresh = $('.glass', redact).cloneNode(true), image = new Image()
  const open = () => {
    const card = fresh.cloneNode(true), canvas = $('canvas', card)
    canvas.width = image.naturalWidth / 2; canvas.height = image.naturalHeight / 2 // still twice what is shown
    redact.replaceChildren(card)
    // Closing it would leave an empty desk, so the demo starts over instead.
    screenshot(card, image, { boxes: JSON.parse(redact.dataset.boxes), close: open })
  }
  image.onload = open
  image.src = $('canvas', redact).dataset.src
}

// MARK: - Screen Brush

/** Whether a stroke circles something or runs over words: the rules of StrokeClassifier.swift. */
export function isLoop(points) {
  const p = points.filter((q, i) => !i || i === points.length - 1 || i % Math.max(1, Math.floor(points.length / 160)) === 0)
  if (p.length < 6) return false
  const xs = p.map(q => q[0]), ys = p.map(q => q[1])
  const w = Math.max(...xs) - Math.min(...xs), h = Math.max(...ys) - Math.min(...ys), diagonal = Math.hypot(w, h), short = Math.min(w, h)
  let turn = 0, area = 0, arc = 0, before = null
  p.forEach(([x, y], i) => {
    const [a, b] = p[(i + 1) % p.length]
    area += x * b - a * y
    if (i === p.length - 1 || Math.hypot(a - x, b - y) < 1.5) return
    const angle = Math.atan2(b - y, a - x)
    if (before !== null) turn += Math.atan2(Math.sin(angle - before), Math.cos(angle - before))
    before = angle; arc += Math.hypot(a - x, b - y)
  })
  const gap = Math.hypot(p[0][0] - p.at(-1)[0], p[0][1] - p.at(-1)[1]) / Math.max(1, diagonal), fill = Math.abs(area) / 2 / Math.max(1, w * h)
  if (Math.abs(turn) >= 3.85 && gap <= .45 && short >= 18 && fill >= .25) return true
  if (short < 35 && Math.max(w, h) / Math.max(1, short) > 2.6) return false
  return gap <= .46 && arc >= diagonal * 1.68 && short >= 24 && fill >= .3
}

/** The words under a stroke, line by line. `lines` are `[word, x, y, width, height]` in thousandths of the picture. */
const linesUnder = (points, lines) => lines.map(line => {
  const [, , top, , tall] = line[0], near = points.filter(([, y]) => y > top - tall * .25 && y < top + tall * 1.25)
  if (near.length < 2) return []
  const left = Math.min(...near.map(p => p[0])), right = Math.max(...near.map(p => p[0]))
  return line.filter(([, x, , w]) => Math.min(right, x + w) - Math.max(left, x) > Math.min(w * .35, 20))
}).filter(line => line.length)
export const wordsUnder = (points, lines) => linesUnder(points, lines).map(line => line.map(([word]) => word).join(' ')).join('\n')
/** One box `[x, y, width, height]` for the words taken from each line. */
export const marksUnder = (points, lines) => linesUnder(points, lines).map(line => {
  const [, left] = line[0], [, right, , last] = line.at(-1), tops = line.map(w => w[2])
  return [left, Math.min(...tops), right + last - left, Math.max(...line.map(w => w[2] + w[4])) - Math.min(...tops)]
})

const POSTER = zh ? {
  'RANGER NATURALIST SERVICE': '护林员自然讲解服务', HEADQUARTERS: '总部', 'LOOMIS MEMORIAL': '卢米斯纪念馆', 'AT MANZANITA LAKE': '位于曼萨尼塔湖', LECTURES: '讲座', HIKES: '徒步',
  'MOTOR CARAVANS': '汽车巡游', 'CAMPFIRE PROGRAMS': '篝火活动', INFORMATION: '信息咨询', SEASON: '开放季节', 'LATE JUNE TO MID SEPTEMBER': '六月下旬至九月中旬'
} : {
  'RANGER NATURALIST SERVICE': 'Servicio de guardas naturalistas', HEADQUARTERS: 'Sede', 'LOOMIS MEMORIAL': 'Memorial Loomis', 'AT MANZANITA LAKE': 'En el lago Manzanita', LECTURES: 'Conferencias', HIKES: 'Caminatas',
  'MOTOR CARAVANS': 'Caravanas en automóvil', 'CAMPFIRE PROGRAMS': 'Veladas junto a la fogata', INFORMATION: 'Información', SEASON: 'Temporada', 'LATE JUNE TO MID SEPTEMBER': 'De fines de junio a mediados de septiembre'
}

const stage = $('[data-brush]')
if (stage) {
  const image = $('img', stage), canvas = $('.ink', stage), landing = $('.landing', stage), hint = $('.hint', stage), pen = canvas.getContext('2d')
  const lines = JSON.parse(stage.dataset.words)
  let points = [], drawing = false, touched = false, playing = 0, reading = null
  new ResizeObserver(() => { const r = stage.getBoundingClientRect(), d = devicePixelRatio; canvas.width = r.width * d; canvas.height = r.height * d; pen.setTransform(d, 0, 0, d, 0, 0) }).observe(stage)
  const area = () => { const a = image.getBoundingClientRect(), b = stage.getBoundingClientRect(); return { x: a.left - b.left, y: a.top - b.top, w: a.width, h: a.height } }
  const bounds = () => { const xs = points.map(p => p[0]), ys = points.map(p => p[1]), x = Math.min(...xs), y = Math.min(...ys); return { x, y, w: Math.max(...xs) - x, h: Math.max(...ys) - y } }

  /** The app's ink: yellow over words; blue around an area, with the rest of the screen dimmed. */
  function paint(alpha = 1, tip = true) {
    pen.clearRect(0, 0, canvas.width, canvas.height)
    if (points.length < 2) return
    const loop = isLoop(points)
    pen.globalAlpha = alpha
    pen.lineCap = pen.lineJoin = 'round'
    const a = area(), taken = loop ? [] : marksUnder(points.map(([x, y]) => [(x - a.x) / a.w * 1000, (y - a.y) / a.h * 1000]), lines)
    for (const [x, y, w, h] of taken) {
      pen.beginPath(); pen.roundRect(a.x + x * a.w / 1000 - 3, a.y + y * a.h / 1000 - 2, w * a.w / 1000 + 6, h * a.h / 1000 + 4, 3)
      Object.assign(pen, { fillStyle: 'rgb(255 230 0 / .3)', strokeStyle: 'rgb(255 230 0 / .9)', lineWidth: 1.2 }); pen.fill(); pen.stroke()
    }
    if (loop) {
      const { x, y, w, h } = bounds(), frame = [x - 3, y - 3, w + 6, h + 6, 12]
      pen.beginPath(); pen.rect(0, 0, canvas.width, canvas.height); pen.roundRect(...frame)
      pen.fillStyle = 'rgb(0 0 0 / .26)'; pen.fill('evenodd')
      pen.beginPath(); pen.roundRect(...frame)
      for (const [color, size] of [['rgb(82 191 255 / .34)', 5], ['rgb(255 255 255 / .92)', 1.6]]) { pen.strokeStyle = color; pen.lineWidth = size; pen.stroke() }
    }
    pen.beginPath()
    points.forEach(([x, y], i) => i ? pen.lineTo(x, y) : pen.moveTo(x, y))
    for (const [color, size] of loop ? [['rgb(61 184 255 / .28)', 10], ['rgb(107 158 255 / .85)', 3.2], ['rgb(255 255 255 / .92)', 1.3]] : taken.length ? [['rgb(255 230 0 / .72)', 5], ['rgb(255 255 255 / .86)', 2]] : [['rgb(255 230 0 / .18)', 33], ['rgb(255 230 0 / .42)', 24], ['rgb(255 255 255 / .86)', 2]]) { pen.strokeStyle = color; pen.lineWidth = size; pen.stroke() }
    if (tip) for (const [color, size] of [['rgb(115 214 255 / .28)', 11], ['rgb(255 255 255 / .96)', 3.8]]) { pen.beginPath(); pen.arc(...points.at(-1), size, 0, 7); pen.fillStyle = color; pen.fill() }
    pen.globalAlpha = 1
  }
  async function fade() {
    const old = points
    for (let a = calm ? 0 : 1; a > 0; a -= .08) { if (points !== old) return; paint(a, false); await new Promise(requestAnimationFrame) }
    if (points === old) { points = []; pen.clearRect(0, 0, canvas.width, canvas.height) }
  }
  const clear = () => { for (const card of [...landing.children]) if ($('[data-act=pin]', card)?.ariaPressed !== 'true') card.remove(); reading?.remove(); reading = null }

  function readCard(text) {
    clear()
    const card = panel('ocr'), p = $('[data-text]', card), box = bounds()
    p.innerText = text
    const close = () => { card.remove(); if (reading === card) reading = null }
    const place = node => {
      stage.append(node)
      const x = Math.max(8, Math.min(stage.clientWidth - node.offsetWidth - 8, box.x + box.w / 2 - node.offsetWidth / 2)), y = box.y + box.h + 22
      node.style.left = `${x}px`; node.style.top = `${Math.min(y, stage.clientHeight - node.offsetHeight - 8)}px`
      reading = node
    }
    wire(card, { text: () => p.innerText, close, swap: next => { card.remove(); $('[data-act=close]', next).addEventListener('click', () => { next.remove(); reading = null }); place(next) },
      translation: () => { const all = p.innerText.split('\n').map(l => POSTER[l]); return all.every(Boolean) ? { from: 'English', to: t('Español', '简体中文'), source: p.innerText, text: all.join('\n') } : null },
      acts: { image: () => shotCard({ x: box.x - 16, y: box.y - 16, w: box.w + 32, h: box.h + 32 }) } })
    place(card)
  }

  function shotCard({ x, y, w, h }) {
    const a = area(), k = image.naturalWidth / a.w
    const l = Math.max(a.x, x), top = Math.max(a.y, y), width = Math.min(a.x + a.w, x + w) - l, height = Math.min(a.y + a.h, y + h) - top
    if (width < 12 || height < 12) return say()
    clear()
    const cut = el('canvas', { width: Math.round(width * k), height: Math.round(height * k) })
    cut.getContext('2d').drawImage(image, (l - a.x) * k, (top - a.y) * k, width * k, height * k, 0, 0, cut.width, cut.height)
    const card = panel('shot'), view = $('canvas', card)
    view.width = cut.width; view.height = cut.height
    landing.prepend(card)
    while (landing.children.length > 2) landing.lastChild.remove()
    screenshot(card, cut)
    if (calm) return
    // The area lifts off the screen and lands in the card.
    const to = view.getBoundingClientRect(), o = stage.getBoundingClientRect()
    view.animate([{ transformOrigin: '0 0', transform: `translate(${l + o.left - to.left}px, ${top + o.top - to.top}px) scale(${width / to.width}, ${height / to.height})` }, { transformOrigin: '0 0', transform: 'none' }], { duration: 420, easing: 'cubic-bezier(.2, .8, .2, 1)' })
  }
  const say = () => { hint.textContent = t('Nothing to read there. Highlight a line of words, or circle an area.', '这里没有文字。涂抹一行字，或圈住一块区域。'); hint.classList.add('on') }

  async function finish() {
    if (isLoop(points)) shotCard(bounds())
    else {
      const a = area(), text = wordsUnder(points.map(([x, y]) => [(x - a.x) / a.w * 1000, (y - a.y) / a.h * 1000]), lines)
      text ? readCard(text) : say()
    }
    await wait(calm ? 0 : 260)
    if (!drawing) await fade()
  }

  const at = e => { const r = stage.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top] }
  stage.addEventListener('pointerdown', e => {
    if (e.button || e.target.closest('.glass, .bubble')) return
    touched = drawing = true; playing++
    hint.classList.remove('on')
    reading?.remove(); reading = null
    stage.setPointerCapture(e.pointerId); points = [at(e)]; paint()
  })
  stage.addEventListener('pointermove', e => { if (drawing) { for (const p of e.getCoalescedEvents?.() ?? [e]) points.push(at(p)); paint() } })
  stage.addEventListener('pointerup', () => { if (!drawing) return; drawing = false; if (points.length > 3) finish(); else { points = []; paint() } })
  stage.addEventListener('pointercancel', () => { drawing = false; points = []; paint() })

  /** Draws a sample stroke the way a hand would. */
  async function play(kind) {
    const mine = ++playing, a = area(), put = (x, y) => [a.x + x * a.w, a.y + y * a.h]
    clear()
    hint.classList.remove('on')
    const path = kind === 'text'
      ? Array.from({ length: 46 }, (_, i) => put(.668 + .262 * i / 45, .437 + Math.sin(i / 6) * .003))
      : Array.from({ length: 92 }, (_, i) => { const angle = -2.3 + i / 91 * 6.5; return put(.305 + Math.cos(angle) * .29, .43 + Math.sin(angle) * .315) })
    const line = []
    points = line
    for (const p of path) {
      if (mine !== playing) return
      line.push(p)
      if (!calm) { paint(); await new Promise(requestAnimationFrame) }
    }
    paint()
    await wait(calm ? 0 : 200)
    if (mine === playing) await finish()
  }
  document.addEventListener('click', e => { const kind = e.target.closest('[data-play]')?.dataset.play; if (kind) { touched = true; play(kind) } })
  hint.classList.add('on')
  new IntersectionObserver(async ([entry], observer) => {
    if (!entry.isIntersecting) return
    observer.disconnect()
    if (touched || calm) return
    await play('text')
    await wait(1900)
    if (touched) return
    await play('shot')
    if (!touched) hint.classList.add('on')
  }, { threshold: .55 }).observe(stage)
}

// MARK: - The sentence of services, which swaps one every few seconds

const sentence = $('.sentence')
if (sentence && !calm) {
  const pace = { duration: 550, easing: 'cubic-bezier(.3, .7, .1, 1)' }
  let menus = [...sentence.querySelectorAll('select')], turn = 0, seen = false
  const swap = menu => {
    const width = menu.getBoundingClientRect().width, height = sentence.offsetHeight, old = menu.selectedIndex, was = menu.value
    // The next one that needs no new line, so that nothing below moves.
    do menu.selectedIndex = (menu.selectedIndex + 1) % menu.length; while (menu.selectedIndex !== old && sentence.offsetHeight > height)
    if (menu.selectedIndex === old) return
    const out = el('span', { textContent: was }), next = el('span', { textContent: menu.value }), roll = el('span', { className: 'roll', ariaHidden: 'true' }, out, next)
    const wide = [{ width: `${width}px` }, { width: `${menu.getBoundingClientRect().width}px` }]
    Object.assign(roll.style, { left: `${menu.offsetLeft}px`, top: `${menu.offsetTop}px`, height: `${menu.offsetHeight}px`, width: wide[1].width })
    sentence.append(roll)
    roll.animate(wide, pace)
    out.animate([{}, { transform: 'translateY(-100%)', opacity: 0 }], { ...pace, fill: 'forwards' })
    next.animate([{ transform: 'translateY(100%)', opacity: 0 }, {}], pace)
    menu.animate(wide.map(w => ({ ...w, color: 'transparent' })), pace).finished.finally(() => roll.remove())
  }
  new IntersectionObserver(([entry]) => { seen = entry.isIntersecting }, { threshold: .5 }).observe(sentence)
  sentence.addEventListener('change', e => { menus = menus.filter(m => m !== e.target) }) // the visitor's choice stays
  setInterval(() => { if (seen && !document.hidden && menus.length && !$('select:is(:hover, :focus)', sentence)) swap(menus[turn++ % menus.length]) }, 2400)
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

// MARK: - Documents: contents, copying

const contents = $('.toc details')
if (contents) {
  const wide = matchMedia('(min-width: 861px)'), links = [...contents.querySelectorAll('a')]
  const places = links.map(a => document.getElementById(decodeURIComponent(a.hash.slice(1))))
  const fit = () => { contents.open = wide.matches }
  const mark = () => {
    const here = links[Math.max(0, places.findLastIndex(h => h.getBoundingClientRect().top < innerHeight / 4))]
    if (here.ariaCurrent) return
    for (const a of links) a.ariaCurrent = a === here ? 'true' : null
    const box = contents.parentElement, top = here.offsetTop
    if (wide.matches && (top < box.scrollTop || top + here.offsetHeight > box.scrollTop + box.clientHeight)) box.scrollTop = top - box.clientHeight / 2
  }
  fit()
  mark()
  wide.addEventListener('change', fit)
  addEventListener('scroll', mark, { passive: true })
  contents.addEventListener('click', e => { if (e.target.closest('a') && !wide.matches) contents.open = false })
}

/** Says on the button itself whether it worked. */
const copyWith = (button, write) => button.addEventListener('click', async () => {
  const label = [...button.childNodes]
  let done = true
  try { await write() } catch { done = false }
  button.textContent = done ? t('Copied', '已复制') : t('The browser blocked copying', '浏览器阻止了复制')
  setTimeout(() => button.replaceChildren(...label), 2000)
})

for (const pre of document.querySelectorAll('.docs .prose pre')) {
  const button = el('button', { type: 'button', className: 'copy', textContent: t('Copy', '复制') }), box = el('div', { className: 'snippet' })
  pre.replaceWith(box)
  box.append(pre, button)
  copyWith(button, () => navigator.clipboard.writeText(pre.textContent))
}

const guideButton = $('[data-copy-guide]')
if (guideButton) {
  guideButton.hidden = false
  // A promise inside the item: Safari allows copying only while the click is being handled.
  copyWith(guideButton, () => navigator.clipboard.write([new ClipboardItem({
    'text/plain': fetch(guideButton.dataset.copyGuide).then(r => r.ok ? r.text() : Promise.reject(r.status)).then(guide => new Blob([
      t('Write a plugin for the macOS utility PopAllInOne, following the guide below. What I want is at the very end.', '请按照下面的文档，为 macOS 工具 PopAllInOne 编写一个插件。我的需求在最后。'),
      `\n\n${guide}\n\n`, t('The plugin I want: ', '我想要的插件：')
    ], { type: 'text/plain' }))
  })]))
}
