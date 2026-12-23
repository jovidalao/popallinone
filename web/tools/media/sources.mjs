// Step 1: the pictures the demo "screen" shows. Step 2 is SiteMediaTests.swift, step 3 is film.mjs. See README.md.
import { writeFileSync } from 'node:fs'
import { open } from './cdp.mjs'
const out = new URL('out/', import.meta.url)
const page = await open({ width: 1000, height: 1100, scale: 2 })
for (const lang of ['en', 'zh']) {
  await page.goto('about:blank')
  await page.goto(`${new URL('sources.html', import.meta.url)}#${lang}`)
  for (const id of ['lecture', 'receipt']) {
    const clip = await page.run(`(() => { const r = ${id}.getBoundingClientRect(); return { x: r.x, y: r.y, width: r.width, height: r.height, scale: 1 } })()`)
    writeFileSync(new URL(`${id}-${lang}.png`, out), await page.shot({ clip }))
  }
}
page.close()
