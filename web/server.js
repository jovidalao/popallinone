// popallin.one: the website, the plugin directory and its review desk. One process, no dependencies.
import { createServer } from 'node:http'
import { createHash, randomBytes } from 'node:crypto'
import { mkdirSync, readFileSync, readdirSync, rmSync } from 'node:fs'
import { backup } from 'node:sqlite'
import { join, extname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { openStore, sha256, StoreError } from './store.js'
import { check, sign } from './paio.js'
import { home, download } from './home.js'
import * as views from './views.js'

const env = process.env
const ORIGIN = env.ORIGIN ?? 'http://localhost:8080'
const DATA = env.DATA_DIR ?? fileURLToPath(new URL('data', import.meta.url))
const REPO = 'jovidalao/popallinone'
const GITHUB = env.GITHUB_URL ?? 'https://github.com'
const GITHUB_API = env.GITHUB_API_URL ?? 'https://api.github.com'
const CLIENT_ID = env.GITHUB_CLIENT_ID ?? ''
const secure = ORIGIN.startsWith('https:')
const cookieName = n => secure ? `__Host-${n}` : n
const ADMIN_SESSION = 12 * 3600_000

mkdirSync(join(DATA, 'backups'), { recursive: true })

/** Read on every sign-in, so adding the secret needs no restart. */
function clientSecret() {
  try { return readFileSync(env.GITHUB_CLIENT_SECRET_FILE, 'utf8').trim() } catch { return '' }
}

export const store = openStore(join(DATA, 'store.db'), { check, sign, adminId: Number(env.ADMIN_GITHUB_ID ?? 0) })

async function backUp() {
  const dir = join(DATA, 'backups')
  await backup(store.db, join(dir, `store-${new Date().toISOString().slice(0, 10)}.db`))
  for (const old of readdirSync(dir).sort().slice(0, -14)) rmSync(join(dir, old))
}
setInterval(() => backUp().catch(e => console.error('backup failed', e)), 86_400_000).unref()

// MARK: - Latest release (for the download button)

let release = null
async function refreshRelease() {
  try {
    const r = await fetch(`${GITHUB_API}/repos/${REPO}/releases/latest`, { headers: { 'User-Agent': 'popallin.one', Accept: 'application/vnd.github+json' }, signal: AbortSignal.timeout(10_000) })
    if (r.status === 404) { release = null; return }
    if (!r.ok) return
    const data = await r.json()
    const dmg = data.assets.find(a => a.name.endsWith('.dmg'))
    release = dmg ? { version: data.tag_name.replace(/^v/, ''), url: dmg.browser_download_url, bytes: dmg.size, date: data.published_at, sha256: /^sha256:([\da-f]{64})$/.exec(dmg.digest)?.[1] } : null
  } catch { /* keep the last known release */ }
}

// MARK: - Static files

const TYPES = { '.css': 'text/css', '.js': 'text/javascript', '.woff2': 'font/woff2', '.png': 'image/png', '.webp': 'image/webp', '.svg': 'image/svg+xml', '.mp4': 'video/mp4', '.txt': 'text/plain' }
const assets = new Map()
for (const entry of readdirSync(new URL('public', import.meta.url), { recursive: true, withFileTypes: true })) {
  if (!entry.isFile() || entry.name.startsWith('.')) continue
  const file = join(entry.parentPath, entry.name)
  const body = readFileSync(file)
  const name = file.slice(fileURLToPath(new URL('public/', import.meta.url)).length)
  assets.set(name, { body, type: TYPES[extname(name)] ?? 'application/octet-stream', hash: createHash('sha256').update(body).digest('hex').slice(0, 10) })
}
const asset = name => {
  if (!assets.has(name)) throw new Error(`Unknown asset ${name}`)
  return `/assets/${name}?v=${assets.get(name).hash}`
}

// MARK: - Request helpers

const hits = new Map()
setInterval(() => hits.clear(), 60_000).unref()
/** ponytail: fixed one-minute window in memory. Enough for one process. */
function limit(ip, bucket, max) {
  const key = `${bucket} ${ip}`, n = (hits.get(key) ?? 0) + 1
  hits.set(key, n)
  if (n > max) throw Object.assign(new StoreError('Too many requests. Please wait a minute.', '请求太频繁，请稍等一分钟'), { status: 429 })
}

function body(req, max = 300_000) {
  return new Promise((resolve, reject) => {
    const chunks = []
    let size = 0
    req.on('data', c => {
      size += c.length
      if (size > max) { reject(Object.assign(new StoreError('That file is too large.', '文件太大'), { status: 413 })); req.resume() } else chunks.push(c)
    })
    req.on('end', () => resolve(Buffer.concat(chunks).toString()))
    req.on('error', reject)
  })
}

const cookies = req => Object.fromEntries((req.headers.cookie ?? '').split(/; */).filter(c => c.includes('=')).map(c => [c.slice(0, c.indexOf('=')), c.slice(c.indexOf('=') + 1)]))
const cookie = (name, value, seconds) => `${cookieName(name)}=${value}; Path=/; HttpOnly; SameSite=Lax; Max-Age=${seconds}${secure ? '; Secure' : ''}`
const localPath = s => typeof s === 'string' && /^\/(?![/\\])[\w\-./?=&%]*$/.test(s) ? s : '/plugins/mine'

const CSP = [
  "default-src 'none'", "script-src 'self'", "style-src 'self'", "img-src 'self' data: https://avatars.githubusercontent.com", "font-src 'self'",
  "media-src 'self'", "connect-src 'self'", "form-action 'self'", "frame-ancestors 'none'", "base-uri 'none'"
].join('; ')

// MARK: - Routes

/** [method, pattern, handler(ctx, ...groups)]. Paths are matched after the `/zh` prefix is removed. */
const routes = [
  ['GET', /^\/$/, ctx => ctx.page(home(ctx, store.list()))],
  ['GET', /^\/privacy$/, ctx => ctx.page(views.privacy(ctx))],
  ['GET', /^\/changelog$/, ctx => ctx.page(views.changelog(ctx))],
  ['GET', /^\/download$/, ctx => ctx.page(download(ctx))],

  ['GET', /^\/plugins$/, ctx => ctx.page(views.directory(ctx, store.list()))],
  ['GET', /^\/plugins\.json$/, ctx => ctx.json({
    plugins: store.list().map(p => ({
      id: p.id, name: p.info.name, version: p.version, description: p.info.description, author: p.owner, official: p.official, icon: p.info.icon,
      permissions: p.info.permissions, updatedAt: new Date(p.updated_at).toISOString(), sha256: sha256(p.signed), url: `${ORIGIN}/plugins/${p.id}.paio`
    })),
    removed: store.listAll().filter(p => p.delisted_at).map(p => ({ id: p.id, version: p.version, reason: p.delist_reason }))
  })],
  ['GET', /^\/plugins\/feed\.xml$/, ctx => ctx.send(200, 'application/atom+xml; charset=utf-8', views.feed(ctx, store.list()))],
  ['GET', /^\/plugins\/guide$/, ctx => ctx.page(views.guide(ctx))],
  ['GET', /^\/plugins\/submit$/, ctx => ctx.page(views.submit(ctx))],
  ['GET', /^\/plugins\/mine$/, ctx => { ctx.needUser(); ctx.page(views.mine(ctx, store.submissionsBy(ctx.user), store.listAll().filter(p => p.owner_id === ctx.user.id))) }],
  ['GET', /^\/plugins\/([a-z0-9-]{3,40})\.paio$/, (ctx, id) => {
    const signed = ctx.req.method === 'HEAD' ? store.plugin(id)?.signed : store.download(id)
    if (!signed) return ctx.send(404, 'text/plain; charset=utf-8', 'Not found')
    ctx.send(200, 'application/vnd.popallinone.plugin', signed, { 'Content-Disposition': `attachment; filename="${id}.paio"` })
  }],
  ['GET', /^\/plugins\/([a-z0-9-]{3,40})$/, (ctx, id) => {
    const plugin = store.plugin(id)
    if (!plugin) return ctx.notFound()
    ctx.page(views.detail(ctx, plugin, store.history(id)), plugin.delisted_at ? 410 : 200)
  }],
  ['POST', /^\/plugins\/([a-z0-9-]{3,40})\/delist$/, (ctx, id) => {
    ctx.needUser()
    store.delist(ctx.user, id, ctx.form.get('reason') ?? '')
    ctx.redirect(ctx.path(ctx.user.admin && ctx.form.get('from') === 'admin' ? '/admin/plugins' : '/plugins/mine'))
  }],

  ['POST', /^\/plugins\/check$/, async ctx => {
    limit(ctx.ip, 'check', 40)
    const report = await store.preview(ctx.raw, ctx.user)
    ctx.send(200, 'text/html; charset=utf-8', views.reportBox(ctx, report), { 'X-Ready': report.ok ? 'yes' : 'no' })
  }],
  ['POST', /^\/plugins\/submit$/, async ctx => {
    ctx.needUser()
    limit(ctx.ip, 'submit', 10)
    const source = ctx.form.get('source') ?? '', note = ctx.form.get('note') ?? ''
    const result = await store.submit(ctx.user, source, note)
    if (!result.submission) return ctx.page(views.submit(ctx, { source, note, report: result.report }), 422)
    notify(`${result.report.plugin.name} ${result.report.plugin.version} (${result.report.risk}) by @${ctx.user.login}\n${ORIGIN}/admin/submissions/${result.submission}`)
    ctx.redirect(ctx.path(`/plugins/mine?sent=${result.submission}`))
  }],
  ['POST', /^\/submissions\/(\d+)\/withdraw$/, (ctx, id) => { ctx.needUser(); store.withdraw(ctx.user, Number(id)); ctx.redirect(ctx.path('/plugins/mine')) }],

  ['GET', /^\/admin$/, ctx => { ctx.needAdmin(); ctx.page(views.queue(ctx, store.queue(), store.recent())) }],
  ['GET', /^\/admin\/plugins$/, ctx => { ctx.needAdmin(); ctx.page(views.adminPlugins(ctx, store.listAll())) }],
  ['GET', /^\/admin\/audit$/, ctx => { ctx.needAdmin(); ctx.page(views.audit(ctx, store.auditLog())) }],
  ['GET', /^\/admin\/submissions\/(\d+)$/, (ctx, id) => {
    ctx.needAdmin()
    const found = store.submission(Number(id))
    found ? ctx.page(views.review(ctx, found)) : ctx.notFound()
  }],
  ['GET', /^\/admin\/submissions\/(\d+)\.paio$/, (ctx, id) => {
    ctx.needAdmin()
    const found = store.submission(Number(id))
    found ? ctx.send(200, 'application/vnd.popallinone.plugin', found.source, { 'Content-Disposition': `attachment; filename="${found.plugin_id}-unreviewed.paio"` }) : ctx.notFound()
  }],
  ['POST', /^\/admin\/submissions\/(\d+)$/, async (ctx, id) => {
    ctx.needAdmin()
    const decision = ctx.form.get('decision')
    if (decision === 'approve') await store.approve(ctx.user, Number(id))
    else store.decline(ctx.user, Number(id), decision, ctx.form.get('note') ?? '')
    ctx.redirect(ctx.path(`/admin?done=${decision}`))
  }],
  ['POST', /^\/admin\/plugins\/([a-z0-9-]{3,40})$/, (ctx, id) => {
    ctx.needAdmin()
    const action = ctx.form.get('action')
    if (action === 'relist') store.relist(ctx.user, id)
    else if (action === 'feature' || action === 'unfeature') store.feature(ctx.user, id, action === 'feature')
    ctx.redirect(ctx.path('/admin/plugins'))
  }],
  ['POST', /^\/admin\/users\/(\d+)$/, (ctx, id) => {
    ctx.needAdmin()
    store.setBanned(ctx.user, Number(id), ctx.form.get('action') === 'ban' ? ctx.form.get('reason') || 'Policy violation' : null)
    ctx.redirect(ctx.path('/admin'))
  }],

  ['GET', /^\/auth\/login$/, ctx => {
    limit(ctx.ip, 'auth', 20)
    if (!CLIENT_ID || !clientSecret()) return ctx.page(views.message(ctx, ctx.t('Sign-in opens soon', '登录即将开放'), ctx.t('Plugin submissions are not open yet. You can already check your plugin on the submit page.', '插件投稿暂未开放，你现在可以先在投稿页检查插件。')), 503)
    const state = randomBytes(24).toString('base64url'), verifier = randomBytes(48).toString('base64url')
    const query = new URLSearchParams({
      client_id: CLIENT_ID, redirect_uri: `${ORIGIN}/auth/callback`, state, allow_signup: 'true',
      code_challenge: createHash('sha256').update(verifier).digest('base64url'), code_challenge_method: 'S256'
    })
    ctx.res.setHeader('Set-Cookie', cookie('oauth', [state, verifier, encodeURIComponent(localPath(ctx.url.searchParams.get('next')))].join('|'), 600))
    ctx.redirect(`${GITHUB}/login/oauth/authorize?${query}`)
  }],
  ['GET', /^\/auth\/callback$/, async ctx => {
    limit(ctx.ip, 'auth', 20)
    const [state, verifier, next] = (ctx.cookies[cookieName('oauth')] ?? '').split('|')
    const failed = () => ctx.page(views.message(ctx, ctx.t('Sign-in did not finish', '登录没有完成'), ctx.t('Please try again.', '请重新登录。'), { href: '/auth/login', label: ctx.t('Sign in with GitHub', '用 GitHub 登录') }), 400)
    const code = ctx.url.searchParams.get('code')
    if (!state || !code || ctx.url.searchParams.get('state') !== state) return failed()
    const headers = { Accept: 'application/json', 'User-Agent': 'popallin.one' }, signal = AbortSignal.timeout(15_000)
    const token = await fetch(`${GITHUB}/login/oauth/access_token`, {
      method: 'POST', headers, signal,
      body: new URLSearchParams({ client_id: CLIENT_ID, client_secret: clientSecret(), code, redirect_uri: `${ORIGIN}/auth/callback`, code_verifier: verifier })
    }).then(r => r.json())
    if (!token.access_token) return failed()
    // The token is used once to learn who signed in, then dropped. It has no scopes.
    const profile = await fetch(`${GITHUB_API}/user`, { headers: { ...headers, Authorization: `Bearer ${token.access_token}` }, signal }).then(r => r.json())
    if (!Number.isInteger(profile.id) || !/^[\w-]{1,60}$/.test(profile.login ?? '')) return failed()
    const session = store.signIn({ id: profile.id, login: profile.login, name: profile.name })
    ctx.res.setHeader('Set-Cookie', [cookie('session', session, 30 * 86_400), cookie('oauth', '', 0)])
    ctx.redirect(localPath(decodeURIComponent(next)))
  }],
  ['POST', /^\/auth\/logout$/, ctx => {
    store.signOut(ctx.cookies[cookieName('session')])
    ctx.res.setHeader('Set-Cookie', cookie('session', '', 0))
    ctx.redirect(ctx.path('/plugins'))
  }],

  ['GET', /^\/robots\.txt$/, ctx => ctx.send(200, 'text/plain; charset=utf-8', `User-agent: *\nDisallow: /admin\nDisallow: /auth\nDisallow: /plugins/mine\nSitemap: ${ORIGIN}/sitemap.xml\n`)],
  ['GET', /^\/sitemap\.xml$/, ctx => ctx.send(200, 'application/xml; charset=utf-8', views.sitemap(ctx, store.list()))],
  ['GET', /^\/llms\.txt$/, ctx => ctx.send(200, 'text/plain; charset=utf-8', views.llms(ctx, store.list()))],
  ['GET', /^\/healthz$/, ctx => { store.pendingCount(); ctx.send(200, 'text/plain', 'ok') }]
]

/** Optional push message to the maintainer, e.g. an ntfy topic URL. */
function notify(text) {
  if (env.NOTIFY_URL) fetch(env.NOTIFY_URL, { method: 'POST', body: text, headers: { Title: 'Plugin waiting for review' } }).catch(() => {})
}

async function handle(req, res) {
  const url = new URL(req.url, ORIGIN)
  // x-forwarded-proto comes from the tunnel, so the health check inside the container is not redirected.
  if (req.headers.host?.startsWith('www.') || (secure && req.headers['x-forwarded-proto'] === 'http')) return res.writeHead(301, { Location: ORIGIN + url.pathname + url.search }).end()
  if (url.pathname.startsWith('/assets/')) {
    const found = assets.get(url.pathname.slice(8))
    if (!found) return res.writeHead(404).end()
    const headers = {
      'Content-Type': found.type, 'X-Content-Type-Options': 'nosniff', 'Accept-Ranges': 'bytes',
      'Cache-Control': url.searchParams.get('v') === found.hash ? 'public, max-age=31536000, immutable' : 'public, max-age=300'
    }
    // Safari plays a video only from a server that answers range requests. One range is all browsers ask for.
    const size = found.body.length, range = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range ?? '')
    if (range && (range[1] || range[2])) {
      const from = range[1] ? Number(range[1]) : Math.max(0, size - Number(range[2])), to = range[1] && range[2] ? Math.min(Number(range[2]), size - 1) : size - 1
      if (from > to) return res.writeHead(416, { 'Content-Range': `bytes */${size}` }).end()
      return res.writeHead(206, { ...headers, 'Content-Length': to - from + 1, 'Content-Range': `bytes ${from}-${to}/${size}` }).end(req.method === 'HEAD' ? undefined : found.body.subarray(from, to + 1))
    }
    return res.writeHead(200, { ...headers, 'Content-Length': size }).end(req.method === 'HEAD' ? undefined : found.body)
  }

  const zh = /^\/zh(?=\/|$)/.test(url.pathname)
  const pathname = (zh ? url.pathname.slice(3) : url.pathname).replace(/(.)\/$/, '$1') || '/'
  const jar = cookies(req)
  const ctx = {
    req, res, url, pathname, origin: ORIGIN, repo: REPO, cookies: jar, asset, release,
    lang: zh ? 'zh' : 'en',
    t: (en, cn) => zh ? cn : en,
    pick: text => zh ? text.zh : text.en,
    path: (p, lang = zh ? 'zh' : 'en') => lang === 'zh' ? `/zh${p === '/' ? '' : p}` : p,
    // The service only listens inside the compose network, so this header always comes from the tunnel.
    ip: req.headers['cf-connecting-ip'] ?? req.socket.remoteAddress,
    user: store.session(jar[cookieName('session')]),
    send(status, type, content, headers = {}) {
      const data = Buffer.from(String(content))
      const etag = `"${sha256(data).slice(0, 20)}"`
      const cached = req.headers['if-none-match'] === etag && status === 200
      res.writeHead(cached ? 304 : status, {
        'Content-Type': type, 'Cache-Control': 'private, no-cache', ETag: etag, 'Content-Security-Policy': CSP, 'X-Content-Type-Options': 'nosniff',
        'Referrer-Policy': 'strict-origin-when-cross-origin', 'Cross-Origin-Opener-Policy': 'same-origin', 'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
        ...(secure && { 'Strict-Transport-Security': 'max-age=31536000' }), ...headers
      }).end(cached || req.method === 'HEAD' ? undefined : data)
    },
    page: (content, status = 200) => ctx.send(status, 'text/html; charset=utf-8', `<!doctype html>\n${content}`),
    json: value => ctx.send(200, 'application/json; charset=utf-8', JSON.stringify(value)),
    redirect: to => res.writeHead(303, { Location: to, 'Cache-Control': 'no-store' }).end(),
    notFound: () => ctx.page(views.message(ctx, ctx.t('Page not found', '找不到这个页面'), ctx.t('It may have moved or never existed.', '它可能已移动，或从未存在。'), { href: ctx.path('/'), label: ctx.t('Go to the home page', '回到首页') }), 404),
    needUser() { if (!ctx.user) throw { login: true } },
    needAdmin() {
      if (!ctx.user) throw { login: true }
      if (!ctx.user.admin) throw { hidden: true }
      if (Date.now() - ctx.user.session_at > ADMIN_SESSION) throw { login: true }
    }
  }
  if (ctx.user?.admin) ctx.pending = store.pendingCount()

  try {
    const method = req.method === 'HEAD' ? 'GET' : req.method
    const route = routes.find(([m, pattern]) => m === method && pattern.test(pathname))
    if (!route) return ctx.notFound()
    if (method === 'POST') {
      // Browsers always send Origin on POST. Together with SameSite cookies this blocks cross-site requests.
      if (req.headers.origin !== ORIGIN) throw Object.assign(new StoreError('This request came from another site.', '这个请求来自其他网站'), { status: 403 })
      ctx.raw = await body(req)
      ctx.form = new URLSearchParams(ctx.raw)
    }
    await route[2](ctx, ...pathname.match(route[1]).slice(1))
  } catch (e) {
    if (e.login) return req.method === 'POST' ? ctx.redirect('/auth/login') : ctx.redirect(`/auth/login?next=${encodeURIComponent(url.pathname + url.search)}`)
    if (e.hidden) return ctx.notFound()
    if (e instanceof StoreError) {
      if (pathname === '/plugins/check') return ctx.send(200, 'text/html; charset=utf-8', views.reportBox(ctx, { ok: false, errors: [e.text], cautions: [] }))
      return ctx.page(views.message(ctx, ctx.t('That did not work', '操作没有完成'), ctx.pick(e.text)), e.status ?? 409)
    }
    console.error(req.method, pathname, e)
    if (!res.headersSent) ctx.page(views.message(ctx, ctx.t('Something went wrong', '出错了'), ctx.t('The error was logged. Please try again.', '错误已记录，请稍后再试。')), 500)
  }
}

export const server = createServer((req, res) => handle(req, res).catch(e => { console.error(e); res.headersSent ? res.end() : res.writeHead(500).end() }))
server.requestTimeout = 30_000
server.listen(Number(env.PORT ?? 8080), () => console.log(`${ORIGIN} is up`))
if (!env.NO_RELEASE_CHECK) { refreshRelease(); setInterval(refreshRelease, 600_000).unref() }
