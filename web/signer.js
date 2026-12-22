// Holds the signing key. Runs in its own container with no network: the web server can only hand it a plugin over a
// unix socket and get the signed file back. `paio sign` re-runs every publishing check before it signs.
import { createServer } from 'node:http'
import { spawn } from 'node:child_process'
import { rmSync, chmodSync, appendFileSync } from 'node:fs'
import { createHash } from 'node:crypto'

const { SIGNER_SOCKET = '/run/signer/signer.sock', SIGNING_KEY = '/run/secrets/plugin-signing.key', SIGNER_LOG } = process.env
rmSync(SIGNER_SOCKET, { force: true })

createServer((req, res) => {
  const chunks = []
  let size = 0
  req.on('data', c => { size += c.length; size > 70_000 ? req.destroy() : chunks.push(c) })
  req.on('end', () => {
    const source = Buffer.concat(chunks)
    const child = spawn('paio', ['sign', '-', SIGNING_KEY], { env: { PATH: process.env.PATH } })
    const out = [], err = []
    child.stdout.on('data', d => out.push(d))
    child.stderr.on('data', d => err.push(d))
    child.on('error', e => res.writeHead(500).end(e.message))
    child.on('close', code => {
      const line = JSON.stringify({ at: new Date().toISOString(), id: source.toString().match(/^id: *(\S+)/m)?.[1],
        sha256: createHash('sha256').update(source).digest('hex'), signed: code === 0 })
      console.log(line)
      if (SIGNER_LOG) appendFileSync(SIGNER_LOG, `${line}\n`)
      res.writeHead(code === 0 ? 200 : 422).end(Buffer.concat(code === 0 ? out : err))
    })
    child.stdin.on('error', () => {})
    child.stdin.end(source)
  })
}).listen(SIGNER_SOCKET, () => chmodSync(SIGNER_SOCKET, 0o600))
