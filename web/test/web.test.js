// The whole path of a plugin over HTTP: sign in, check, submit, review, publish, update, take down.
import { test, after } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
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

test('videos answer range requests, which Safari needs', async () => {
  const url = /src="([^"]+\.mp4[^"]*)"/.exec((await guest.go('/')).text)[1]
  const part = async range => { const r = await fetch(BASE + url, { headers: range ? { range } : {} }); return [r.status, (await r.arrayBuffer()).byteLength, r.headers.get('content-range')] }
  const [, size] = await part()
  assert.deepEqual(await part('bytes=0-1'), [206, 2, `bytes 0-1/${size}`])
  assert.deepEqual(await part('bytes=-5'), [206, 5, `bytes ${size - 5}-${size - 1}/${size}`])
  assert.deepEqual(await part(`bytes=10-${size + 99}`), [206, size - 10, `bytes 10-${size - 1}/${size}`])
  assert.equal((await part(`bytes=${size}-`))[0], 416)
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
