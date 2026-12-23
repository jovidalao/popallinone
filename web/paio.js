// Runs the app's own plugin checker (`paio`) and hands approved files to the isolated signer (signer.js).
import { request } from 'node:http'
import { spawn } from 'node:child_process'
import { StoreError } from './store.js'

const env = process.env

let running = 0
const waiting = []
/** `paio check` on untrusted input: fixed arguments, stdin only, at most 4 at a time, 10 s each. */
export async function check(source) {
  if (running >= 4) await new Promise(resolve => waiting.push(resolve))
  running++
  try {
    return await new Promise((resolve, reject) => {
      const child = spawn(env.PAIO ?? 'paio', ['check', '--json', '-'], { timeout: 10_000, env: { PATH: env.PATH } })
      const out = []
      child.stdout.on('data', d => out.push(d))
      child.on('error', reject)
      child.on('close', () => { try { resolve(JSON.parse(Buffer.concat(out))) } catch { reject(new Error('paio check returned no report')) } })
      child.stdin.on('error', () => {})
      child.stdin.end(source)
    })
  } finally { running--; waiting.shift()?.() }
}

export const sign = source => new Promise((resolve, reject) => {
  const req = request({ socketPath: env.SIGNER_SOCKET, method: 'POST', path: '/', timeout: 15_000 }, res => {
    const chunks = []
    res.on('data', c => chunks.push(c))
    res.on('end', () => {
      const body = Buffer.concat(chunks).toString()
      res.statusCode === 200 ? resolve(body) : reject(new StoreError(`Signing failed: ${body}`, `签名失败：${body}`))
    })
  })
  req.on('error', () => reject(new StoreError('Could not reach the signing service. Nothing was published.', '连不上签名服务，没有发布任何内容')))
  req.end(source)
})
