// The media tools drive a browser of their own. It must never outlive the script that started it.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const until = async check => { for (let i = 0; i < 100 && !check(); i++) await new Promise(r => setTimeout(r, 50)); return check() }
const runs = pid => { try { return process.kill(pid, 0) } catch { return false } }

for (const [how, end] of [['is stopped', node => node.kill()], ['fails', node => node.stdin.end()]]) {
  test(`the browser goes when the script ${how}`, async () => {
    const fake = join(mkdtempSync(join(tmpdir(), 'paio-fake-')), 'browser'), note = `${fake}.pid`
    writeFileSync(fake, '#!/bin/sh\necho $$ > "$0.part"; mv "$0.part" "$0.pid"\nexec sleep 30\n', { mode: 0o755 })
    const script = `import { open } from ${JSON.stringify(new URL('../tools/media/cdp.mjs', import.meta.url).href)}
      process.stdin.on('end', () => { throw new Error('on purpose') }).resume()
      await open({ width: 1, height: 1 })`
    const node = spawn(process.execPath, ['--input-type=module', '-e', script], { env: { ...process.env, CHROMIUM: fake }, stdio: ['pipe', 'ignore', 'ignore'] })
    assert.ok(await until(() => existsSync(note)), 'the browser started')
    const browser = Number(readFileSync(note, 'utf8'))
    end(node)
    assert.ok(await until(() => !runs(browser)), 'and is gone')
  })
}
