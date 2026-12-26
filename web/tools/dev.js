// Local stand-in for GitHub sign-in and the signer, so the whole flow runs offline: `node tools/dev.js`.
// `DMG=<file>` offers that file as the latest release, to see the site as it looks after one.
// It signs with a throwaway marker that only this fake `paio` wrapper accepts, never with the real key.
import { createServer } from 'node:http'
import { mkdtempSync, readFileSync, writeFileSync, rmSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

export const people = { maintainer: { id: 1, login: 'maintainer', name: 'Maintainer' }, alice: { id: 2, login: 'alice', name: 'Alice' }, bob: { id: 3, login: 'bob', name: 'Bob' } }
const dir = mkdtempSync(join(tmpdir(), 'paio-web-'))
process.on('exit', () => rmSync(dir, { recursive: true, force: true }))
const paio = process.env.REAL_PAIO ?? fileURLToPath(new URL('../../macos/.build/debug/paio', import.meta.url))
export let signedInAs = people[process.env.AS] ?? people.maintainer
export const actAs = name => { signedInAs = people[name] }

const dmg = process.env.DMG && readFileSync(process.env.DMG)
const github = createServer((req, res) => {
  const url = new URL(req.url, 'http://x')
  if (url.pathname === '/login/oauth/authorize') return res.writeHead(302, { Location: `${url.searchParams.get('redirect_uri')}?code=${signedInAs.login}&state=${url.searchParams.get('state')}` }).end()
  if (url.pathname === '/login/oauth/access_token') {
    let body = ''
    req.on('data', d => { body += d }).on('end', () => {
      const form = new URLSearchParams(body)
      res.end(JSON.stringify(form.get('client_secret') === 'test' && form.get('code_verifier') ? { access_token: form.get('code') } : { error: 'bad_verification_code' }))
    })
    return
  }
  if (dmg && url.pathname.endsWith('/releases/latest')) return res.end(JSON.stringify({ tag_name: 'v1.2.0', published_at: new Date().toISOString(), assets: [{ name: 'PopAllInOne.dmg', size: dmg.length, digest: `sha256:${createHash('sha256').update(dmg).digest('hex')}`, browser_download_url: `http://127.0.0.1:${github.address().port}/PopAllInOne.dmg` }] }))
  if (dmg && url.pathname === '/PopAllInOne.dmg') return res.writeHead(200, { 'Content-Type': 'application/x-apple-diskimage', 'Content-Disposition': 'attachment; filename="PopAllInOne.dmg"' }).end(dmg)
  if (url.pathname === '/user') return res.end(JSON.stringify(people[req.headers.authorization.slice(7)]))
  res.writeHead(404).end('{}')
})
const signer = createServer((req, res) => {
  const chunks = []
  req.on('data', c => chunks.push(c)).on('end', () => res.end(`${Buffer.concat(chunks)}\n--- signature dGVzdA==\n`))
})
await new Promise(r => github.listen(0, '127.0.0.1', r))
await new Promise(r => signer.listen(join(dir, 'signer.sock'), r))

// The real checker rejects the fake signature, as it should, so this wrapper checks the body and reports it as reviewed.
writeFileSync(join(dir, 'paio'), `#!/bin/sh
input=$(cat; printf x); input=\${input%x}
case "$input" in *'--- signature dGVzdA=='*) printf '%s' "\${input%%
--- signature*}" | '${paio}' "$@" | sed 's/"signature":"unsigned"/"signature":"reviewed"/';; *) printf '%s' "$input" | '${paio}' "$@";; esac
`, { mode: 0o755 })
writeFileSync(join(dir, 'secret'), 'test')

const port = process.env.PORT ?? '8080'
Object.assign(process.env, {
  PORT: port, ORIGIN: `http://localhost:${port}`, DATA_DIR: process.env.DATA_DIR ?? join(dir, 'data'), PAIO: join(dir, 'paio'), SIGNER_SOCKET: join(dir, 'signer.sock'),
  GITHUB_URL: `http://127.0.0.1:${github.address().port}`, GITHUB_API_URL: `http://127.0.0.1:${github.address().port}`,
  GITHUB_CLIENT_ID: 'test', GITHUB_CLIENT_SECRET_FILE: join(dir, 'secret'), ADMIN_GITHUB_ID: '1'
})
export const { server, store } = await import('../server.js')

if (process.env.SEED) {
  const { publish } = await import('../publish.js')
  const { readdirSync } = await import('node:fs')
  const plugins = fileURLToPath(new URL('../../Plugins/', import.meta.url))
  await publish(store, people.maintainer, readdirSync(plugins).filter(f => f.endsWith('.paio')).map(f => plugins + f))
}
