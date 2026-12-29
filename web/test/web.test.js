// The whole path of a plugin over HTTP: sign in, check, submit, review, publish, update, take down.
import { test, after } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
process.env.PORT = '18080'
process.env.NO_RELEASE_CHECK = '1'
const { server, store, actAs } = await import('../tools/dev.js')
const { html, diffLines, markdown, safeURL } = await import('../html.js')
const { compareVersions } = await import('../store.js')
after(() => { server.closeAllConnections(); setImmediate(() => process.exit()) })

const BASE = 'http://localhost:18080'
const plugin = ({ id = 'word-count', name = 'Word Count', version = '1.0.0', description = 'Count words', author = 'Alice', extra = '', body = '--- open\nhttps://example.com/?q={text}' } = {}) =>
  `paio 1\nid: ${id}\nname: ${name}\ndescription: ${description}\nauthor: ${author}\nversion: ${version}\n${extra}${extra && '\n'}\n${body}\n`

let ip = 0
async function browser(name) {
  let cookie = ''
  const go = async (path, options = {}) => {
    const r = await fetch(path.startsWith('http') ? path : BASE + path, { redirect: 'manual', ...options, headers: { cookie, 'cf-connecting-ip': `test-${ip++}`, ...(options.method === 'POST' && { origin: BASE }), ...options.headers } })
    for (const c of r.headers.getSetCookie()) { const [pair] = c.split(';'), key = pair.split('=')[0]; cookie = [...cookie.split('; ').filter(x => x && !x.startsWith(`${key}=`)), pair].join('; ') }
    return { status: r.status, location: r.headers.get('location'), headers: r.headers, text: await r.text() }
  }
  const post = (path, form = {}, headers) => go(path, { method: 'POST', body: new URLSearchParams(form), headers })
  if (name) {
    actAs(name)
    const start = await go('/auth/login?next=/plugins/mine')
    const back = await go((await fetch(start.location, { redirect: 'manual' })).headers.get('location'))
    assert.equal(back.location, '/plugins/mine')
  }
  return { go, post, submit: (source, note = '') => post('/plugins/submit', { source, note }), idOf: r => Number(/sent=(\d+)/.exec(r.location ?? '')?.[1]) }
}

const guest = await browser(), admin = await browser('maintainer'), alice = await browser('alice'), bob = await browser('bob')

test('pages render in both languages and unknown ones are 404', async () => {
  for (const path of ['', '/download', '/plugins', '/plugins/guide', '/plugins/submit', '/changelog', '/privacy'])
    for (const prefix of ['', '/zh']) assert.equal((await guest.go(prefix + path || '/')).status, 200, prefix + path)
  assert.equal((await guest.go('/plugins/nothing-here')).status, 404)
  assert.match((await guest.go('/')).headers.get('content-security-policy'), /script-src 'self'/)
})

test('the plugin docs are a page for people and Markdown for an AI', async () => {
  for (const [prefix, source] of [['', 'PluginGuide.md'], ['/zh', 'PluginGuide.zh-Hans.md']]) {
    const original = readFileSync(new URL(`../../macos/Sources/PopAllInOneCore/Plugins/${source}`, import.meta.url), 'utf8')
    const page = await guest.go(`${prefix}/plugins/guide`, { headers: { accept: 'text/html,*/*' } })
    assert.match(page.headers.get('content-type'), /text\/html/)
    assert.equal(page.headers.get('vary'), 'Accept')
    assert.ok(page.text.includes(`type="text/markdown" href="${BASE}${prefix}/plugins/guide.md"`))
    for (const answer of [await guest.go(`${prefix}/plugins/guide.md`), await guest.go(`${prefix}/plugins/guide`, { headers: { accept: 'text/markdown, text/html, */*' } })]) {
      assert.match(answer.headers.get('content-type'), /text\/markdown/)
      assert.equal(answer.text, original)
    }
    const ids = [...page.text.matchAll(/ id="([^"]+)"/g)].map(m => m[1]), links = [...page.text.matchAll(/href="#([^"]+)"/g)].map(m => m[1])
    assert.equal(new Set(ids).size, ids.length, 'two sections have the same address')
    for (const link of links) assert.ok(ids.includes(link), `#${link} leads nowhere`)
    assert.ok(!page.text.includes('```') && !/<p>\|/.test(page.text), 'Markdown left on the page')
  }
  assert.ok((await guest.go('/llms.txt')).text.includes('/plugins/guide.md'))
})

test('the Windows preview is described in both languages without an installer link', async () => {
  for (const url of ['/', '/zh', '/download', '/zh/download']) {
    const page = await guest.go(url)
    assert.match(page.text, url.startsWith('/zh') ? /id="windows">[^]*?预览版[^]*?暂未提供公开下载/ : /id="windows">[^]*?Preview[^]*?no public download yet/)
    assert.doesNotMatch(page.text, /href="[^"]+\.(exe|msix|nupkg)"/i)
  }
})

test('every file the pages name is served', async () => {
  const pages = await Promise.all(['/', '/zh', '/download', '/zh/download'].map(p => guest.go(p)))
  const urls = new Set(pages.flatMap(p => [...p.text.matchAll(/(?:src|href)="(\/assets\/[^"]+)"/g)].map(m => m[1].replaceAll('&#38;', '&'))))
  assert.ok(urls.size > 12)
  for (const url of urls) {
    const r = await fetch(BASE + url)
    assert.equal(r.status, 200, url)
    assert.equal((await r.arrayBuffer()).byteLength, Number(r.headers.get('content-length')), url)
  }
})

test('anyone can check, only signed-in people can submit', async () => {
  const good = await guest.go('/plugins/check', { method: 'POST', body: plugin() })
  assert.equal(good.headers.get('x-ready'), 'yes')
  const bad = await guest.go('/zh/plugins/check', { method: 'POST', body: plugin({ version: '1' }) })
  assert.equal(bad.headers.get('x-ready'), 'no')
  assert.match(bad.text, /三段版本号/)
  assert.match((await guest.go('/zh/plugins/check', { method: 'POST', body: 'hello' })).text, /<span>[^<]*\p{Script=Han}/u)
  assert.equal((await guest.submit(plugin())).location, '/auth/login')
})

test('sign-in rejects a wrong state and never redirects off site', async () => {
  const fresh = await browser()
  await fresh.go('/auth/login')
  assert.equal((await fresh.go('/auth/callback?code=alice&state=forged')).status, 400)
  const start = await fresh.go('/auth/login?next=//evil.example')
  const back = await fresh.go((await fetch(start.location, { redirect: 'manual' })).headers.get('location'))
  assert.equal(back.location, '/plugins/mine')
})

test('cross-site posts and non-admins are turned away', async () => {
  assert.equal((await alice.post('/plugins/submit', { source: plugin() }, { origin: 'https://evil.example' })).status, 403)
  assert.equal((await alice.go('/admin')).status, 404)
  assert.equal((await alice.post('/admin/submissions/1', { decision: 'approve' })).status, 404)
})

test('a plugin goes from upload to published to updated to removed', async () => {
  assert.equal((await alice.submit(plugin({ version: 'x' }))).status, 422)
  const first = alice.idOf(await alice.submit(plugin(), 'please review'))
  assert.ok(first)
  assert.equal((await guest.go('/plugins/word-count')).status, 404, 'not public before review')
  assert.match((await bob.submit(plugin({ author: 'Bob' }))).text, /already submitted/)

  assert.equal((await admin.post(`/admin/submissions/${first}`, { decision: 'changes', note: '' })).status, 409, 'a reason is required')
  await admin.post(`/admin/submissions/${first}`, { decision: 'changes', note: 'Add <b>detail</b>' })
  assert.match((await alice.go('/plugins/mine')).text, /Add &#60;b&#62;detail/)

  const second = alice.idOf(await alice.submit(plugin({ description: '<script>alert(1)</script>' })))
  const page = await admin.go(`/admin/submissions/${second}`)
  assert.match((await admin.go(`/admin/submissions/${second}.paio`)).text, /^paio 1\n/)
  assert.equal((await alice.go(`/admin/submissions/${second}.paio`)).status, 404)
  assert.doesNotMatch(page.text, /<script>alert/)
  assert.equal((await admin.post(`/admin/submissions/${second}`, { decision: 'approve' })).status, 303)
  assert.equal((await admin.post(`/admin/submissions/${second}`, { decision: 'approve' })).status, 409, 'cannot approve twice')

  const file = await guest.go('/plugins/word-count.paio')
  assert.equal(file.status, 200)
  assert.match(file.text, /\n--- signature \S+\n$/)
  assert.equal(file.headers.get('content-type'), 'application/vnd.popallinone.plugin')
  assert.equal(store.plugin('word-count').downloads, 1)
  assert.doesNotMatch((await guest.go('/plugins')).text, /<script>alert/)

  assert.match((await bob.submit(plugin({ version: '9.0.0' }))).text, /already belongs to @alice/)
  assert.match((await alice.submit(plugin({ version: '1.0.0' }))).text, /must be higher/)
  assert.match((await alice.submit(plugin().replace(/^version: .*\n/m, ''))).text, /<code>version<\/code>/)
  const update = alice.idOf(await alice.submit(plugin({ version: '1.10.0', extra: 'permissions: network\noutput: copy', body: '--- shell\ncurl -s https://api.example.com/?q=1' })))
  const review = await admin.go(`/admin/submissions/${update}`)
  assert.match(review.text, /adds permissions: network/)
  assert.match(review.text, /class="add"/)
  assert.equal(store.submission(update).risk, 'high')
  assert.match((await guest.go('/plugins/word-count')).text, /1\.0\.0/, 'the old version stays up during review')
  await admin.post(`/admin/submissions/${update}`, { decision: 'approve' })
  assert.equal(JSON.parse((await guest.go('/plugins.json')).text).plugins[0].version, '1.10.0')

  assert.equal((await bob.post('/plugins/word-count/delist', { reason: 'x' })).status, 409, 'only the owner or maintainer')
  await alice.post('/plugins/word-count/delist')
  assert.equal((await guest.go('/plugins/word-count.paio')).status, 404)
  assert.equal((await guest.go('/plugins/word-count')).status, 410)
  assert.equal(JSON.parse((await guest.go('/plugins.json')).text).removed[0].id, 'word-count')
})

test('a plugin that starts a program shows its own drawing, and a new command is pointed out', async () => {
  const drawing = '<svg viewBox="0 0 24 24"><path d="M4 4h16v16H4z"/></svg>'
  const local = (version, command, icon = drawing) => plugin({ id: 'local-ai', name: 'Local AI', version, extra: `command: ${command}\npermissions: localhost, ~/.ollama`, body: `--- icon\n${icon}\n\n--- ai\n{text}` })
  assert.match((await guest.go('/plugins/check', { method: 'POST', body: local('1.0.0', 'ollama run x', '<svg viewBox="0 0 1 1"><script>alert(1)</script></svg>') })).text, /is not allowed/)
  const first = alice.idOf(await alice.submit(local('1.0.0', 'ollama run llama3.2')))
  assert.equal(store.submission(first).risk, 'high')
  await admin.post(`/admin/submissions/${first}`, { decision: 'approve' })
  const page = (await guest.go('/plugins')).text
  assert.match(page, /<img class="svg-icon plain"[^>]+src="data:image\/svg\+xml;base64,[A-Za-z0-9+/=]+"/)
  assert.match(page, /Local program/)
  assert.match(page, /Local services/)
  const second = alice.idOf(await alice.submit(local('1.1.0', 'other run')))
  const review = await admin.go(`/admin/submissions/${second}`)
  await alice.post(`/submissions/${second}/withdraw`)
  assert.match(review.text, /changes <code>command<\/code> from &#34;ollama run llama3.2&#34; to &#34;other run&#34;/)
})

test('every permission and the apps are named on the page', async () => {
  const source = plugin({ id: 'all-access', name: 'All Access', extra: 'permissions: page, ai, links, localhost:1234, ~/Notes, write:~/Drafts\napps: com.apple.Safari', body: '--- shell\npop ask "$POP_TEXT"\npop open "$POP_PAGE_URL"' })
  await admin.post(`/admin/submissions/${alice.idOf(await alice.submit(source))}`, { decision: 'approve' })
  const [en, zh] = await Promise.all(['', '/zh'].map(async lang => (await guest.go(`${lang}/plugins`)).text))
  for (const label of ['Sees the web page address', 'Asks your AI', 'Opens web pages', 'Local port 1234', 'Reads ~/Notes', 'Changes ~/Drafts']) assert.ok(en.includes(`<li class="warn">${label}</li>`), label)
  for (const label of ['读取当前网页的网址', '向你的 AI 提问', '打开网页', '本机端口 1234', '读取 ~/Notes', '修改 ~/Drafts']) assert.ok(zh.includes(`<li class="warn">${label}</li>`), label)
  assert.match((await guest.go('/plugins/all-access')).text, /<dt>Only in<\/dt><dd>com\.apple\.Safari<\/dd>/)
})

test('names, ids and limits', async () => {
  assert.match((await bob.submit(plugin({ id: 'pop-extra', name: 'Pop All in One Pro' }))).text, /reserved for official/)
  assert.match((await bob.submit(plugin({ id: 'submit' }))).text, /is reserved/)
  for (let i = 0; i < 5; i++) assert.ok(bob.idOf(await bob.submit(plugin({ id: `bob-${i}`, name: `Bob ${i}` }))))
  assert.equal((await bob.submit(plugin({ id: 'bob-6', name: 'Bob 6' }))).status, 409)
  const again = bob.idOf(await bob.submit(plugin({ id: 'bob-1', name: 'Bob 1' })))
  assert.ok(again, 'a new upload replaces the pending one')
  await bob.post(`/submissions/${again}/withdraw`)
  assert.equal(store.queue().length, 4)
})

test('suspending an account ends its sessions and clears its queue', async () => {
  await admin.post('/admin/users/3', { action: 'ban', reason: 'spam' })
  assert.equal(store.queue().length, 0)
  assert.equal((await bob.go('/plugins/mine')).status, 303)
  const back = await browser('bob')
  assert.equal((await back.submit(plugin({ id: 'bob-9' }))).status, 409)
  assert.ok(store.auditLog().some(e => e.action === 'ban'))
})

test('one address cannot flood the checker', async () => {
  const from = { method: 'POST', body: 'x', headers: { 'cf-connecting-ip': 'flood' } }
  for (let i = 0; i < 40; i++) assert.doesNotMatch((await guest.go('/plugins/check', from)).text, /Too many/)
  assert.match((await guest.go('/plugins/check', from)).text, /Too many/)
})

test('official plugins publish from the repository, and only again with a higher version', async () => {
  const { publish } = await import('../publish.js')
  const file = new URL('../../Plugins/clean-link.paio', import.meta.url).pathname
  assert.equal(await publish(store, { id: 1, login: 'maintainer' }, [file]), 0)
  assert.equal(await publish(store, { id: 1, login: 'maintainer' }, [file]), 0)
  assert.equal(store.history('clean-link').length, 1)
  assert.match((await guest.go('/plugins/clean-link')).text, /class="official"/)
})

test('every official plugin is described in the language of the page', async () => {
  const { publish } = await import('../publish.js')
  const folder = new URL('../../Plugins/', import.meta.url), files = readdirSync(folder).filter(f => f.endsWith('.paio'))
  assert.equal(await publish(store, { id: 1, login: 'maintainer' }, files.map(f => new URL(f, folder).pathname)), 0)
  for (const [prefix, chinese] of [['', false], ['/zh', true]]) {
    const rows = (await guest.go(`${prefix}/plugins`)).text.split('<li class="plugin"').slice(1).filter(row => row.includes('class="official"'))
    assert.equal(rows.length, files.length)
    for (const row of rows) for (const [, words] of [/<h3><a[^>]*>(.*?)<\/a>/.exec(row), /<p>(.*?)<\/p>/.exec(row)]) assert.equal(/\p{Script=Han}/u.test(words), chinese, words)
  }
  assert.match((await guest.go('/zh/plugins/send-to-muse')).text, /<dd>文字、截图<\/dd>/)
})

test('every tab on the home page has a text, a film and the rule that shows them', async () => {
  const css = readFileSync(new URL('../public/site.css', import.meta.url), 'utf8')
  for (const path of ['/', '/zh']) {
    const page = (await guest.go(path)).text, tabs = [...page.matchAll(/name="scene" value="(\w+)"/g)].map(m => m[1])
    assert.equal(tabs.length, 6)
    for (const tab of tabs) {
      assert.equal(page.split(`data-scene="${tab}"`).length - 1, 2, `${tab}: one text and one film`)
      assert.ok(css.includes(`.scenes:has([value=${tab}]:checked) [data-scene=${tab}]`), `${tab} is never shown`)
    }
  }
})

test('rendering helpers', () => {
  assert.equal(String(html`<p>${'<&"'}${[html`<b>${1}</b>`, null, false]}</p>`), '<p>&#60;&#38;&#34;<b>1</b></p>')
  assert.deepEqual(diffLines('a\nb\nc', 'a\nx\nc'), [[' ', 'a'], ['-', 'b'], ['+', 'x'], [' ', 'c']])
  assert.ok(compareVersions('1.10.0', '1.9.9') > 0)
  assert.equal(safeURL('javascript:alert(1)'), null)
  assert.match(String(markdown('- a `<i>`\n- b\n\ntext').body), /<ul>\n<li>a <code>&#60;i&#62;<\/code>\n<\/li>\n<li>b\n<\/li><\/ul>\n<p>text<\/p>/)
  assert.doesNotMatch(String(markdown('[x](javascript:alert(1))').body), /href/)
})

test('no em dash in site copy', () => {
  for (const f of ['home.js', 'views.js', 'store.js', 'public/site.js', 'public/submit.js']) assert.ok(!readFileSync(new URL(`../${f}`, import.meta.url), 'utf8').includes('\u2014'), f)
})

test('the brush on the site tells a circle from a highlight and picks up whole words', async () => {
  Object.assign(globalThis, { matchMedia: () => ({ matches: false }), document: { documentElement: { lang: 'en' }, querySelector: () => null, querySelectorAll: () => [], addEventListener() {} } })
  const { isLoop, wordsUnder, marksUnder, detect, beside } = await import('../public/site.js')
  assert.equal(detect('23 kg').label, '= 50.71 lb')
  assert.equal(detect('50 lb').label, '= 22.68 kg')
  const circle = Array.from({ length: 60 }, (_, i) => [200 + 90 * Math.cos(i / 9.5), 200 + 60 * Math.sin(i / 9.5)])
  assert.ok(isLoop(circle))
  assert.ok(!isLoop(circle.slice(0, 25)), 'half a circle')
  assert.ok(!isLoop(Array.from({ length: 40 }, (_, i) => [i * 8, 100 + Math.sin(i) * 4])), 'a line')
  assert.ok(!isLoop([[0, 0], [1, 1]]))
  const lines = [[['MOTOR', 673, 420, 95, 33], ['CARAVANS', 771, 420, 153, 33]], [['HIKES', 673, 372, 93, 32]]]
  assert.equal(wordsUnder([[680, 436], [720, 437], [760, 436]], lines), 'MOTOR')
  assert.equal(wordsUnder([[680, 436], [900, 437]], lines), 'MOTOR CARAVANS')
  assert.deepEqual(marksUnder([[680, 436], [900, 437]], lines), [[673, 420, 251, 33]])
  assert.equal(wordsUnder([[680, 386], [760, 388], [900, 436], [680, 437]], lines), 'MOTOR CARAVANS\nHIKES')
  assert.equal(wordsUnder([[100, 100], [200, 100]], lines), '')

  // The bar goes above a selection, to the other side of a popup that is there already, or past it.
  const room = { left: 0, top: 0, right: 600, bottom: 400 }, text = { left: 200, top: 200, right: 400, bottom: 220 }, bar = { text, width: 280, height: 38, room }
  const popup = (top, left = 250) => ({ left, top, right: left + 100, bottom: top + 34 })
  assert.deepEqual(beside(bar), { left: 160, top: 152 })
  assert.equal(beside({ ...bar, others: [popup(158)] }).top, 230)
  assert.equal(beside({ ...bar, others: [popup(228)] }).top, 152)
  assert.equal(beside({ ...bar, others: [popup(158), popup(228)] }).top, 114)
  assert.equal(beside({ ...bar, others: [popup(158, 470)] }).top, 152, 'a popup beside the bar is not in its way')
  assert.equal(beside({ ...bar, text: { ...text, top: 30, bottom: 50 } }).top, 60, 'no room above')
})

test('icons clear a gap where one part covers another, like in the app', async () => {
  const { icon } = await import('../html.js')
  const copy = String(icon('copy', 15, 2.2)), ids = [...copy.matchAll(/mask id="(\w+)"/g)].map(m => m[1])
  assert.equal(ids.length, 1)
  assert.ok(copy.includes(`mask="url(#${ids[0]})"`))
  assert.ok(copy.includes('stroke-width="5.9"'), '2 × 2.2 + 1.5')
  assert.ok(!String(icon('copy')).includes(ids[0]), 'ids are not shared')
  assert.ok(!String(icon('x')).includes('mask'))
})
