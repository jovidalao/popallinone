// Drives a headless Chromium over its debugging socket, so the media tools need no npm package.
import { spawn } from 'node:child_process'
import { mkdtempSync, readdirSync } from 'node:fs'
import { homedir, tmpdir } from 'node:os'
import { join } from 'node:path'

function chromium() {
  if (process.env.CHROMIUM) return process.env.CHROMIUM
  const root = join(homedir(), 'Library/Caches/ms-playwright')
  const dir = readdirSync(root).filter(n => n.startsWith('chromium_headless_shell-')).sort().at(-1)
  return join(root, dir, 'chrome-headless-shell-mac-arm64/chrome-headless-shell')
}

// However the script ends, its browsers end with it: left alone, a blank one keeps a processor busy for days.
const browsers = []
process.on('exit', () => browsers.forEach(b => b.kill()))
for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, (_, number) => process.exit(128 + number))

export async function open({ width, height, scale = 2, dark = false, mobile = false }) {
  const child = spawn(chromium(), ['--remote-debugging-port=0', `--user-data-dir=${mkdtempSync(join(tmpdir(), 'paio-media-'))}`, '--hide-scrollbars', '--allow-file-access-from-files', '--force-color-profile=srgb', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] })
  browsers.push(child)
  const endpoint = await new Promise((resolve, reject) => {
    let log = ''
    child.stderr.on('data', d => { log += d; const m = /ws:\/\/\S+/.exec(log); if (m) resolve(m[0]) })
    child.on('exit', () => reject(new Error(log)))
  })
  const targets = await fetch(`http://${new URL(endpoint).host}/json`).then(r => r.json())
  const socket = new WebSocket(targets.find(t => t.type === 'page').webSocketDebuggerUrl)
  await new Promise(r => { socket.onopen = r })
  const waiting = new Map(), errors = []
  let id = 0, loaded = () => {}
  socket.onmessage = ({ data }) => {
    const m = JSON.parse(data)
    if (m.id) { const w = waiting.get(m.id); waiting.delete(m.id); m.error ? w.reject(new Error(m.error.message)) : w.resolve(m.result) }
    else if (m.method === 'Page.loadEventFired') loaded()
    else if (m.method === 'Runtime.exceptionThrown') errors.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text)
  }
  const send = (method, params = {}) => new Promise((resolve, reject) => { waiting.set(++id, { resolve, reject }); socket.send(JSON.stringify({ id, method, params })) })
  await send('Page.enable'); await send('Runtime.enable')
  const size = (w, h) => send('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: scale, mobile })
  await size(width, height)
  await send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: dark ? 'dark' : 'light' }] })
  const run = async expression => {
    const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text)
    return r.result.value
  }
  return {
    send, run, size, errors,
    async goto(url) { const done = new Promise(r => { loaded = r }); await send('Page.navigate', { url }); await done; await run('document.fonts.ready.then(() => 0)') },
    shot: async (options = {}) => Buffer.from((await send('Page.captureScreenshot', { format: 'png', ...options })).data, 'base64'),
    transparent: () => send('Emulation.setDefaultBackgroundColorOverride', { color: { r: 0, g: 0, b: 0, a: 0 } }),
    close() { socket.close(); child.kill() }
  }
}
