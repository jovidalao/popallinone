// The share picture and the ones on top of the README: the start of the home page, once its demo has the bar open.
// Needs `node web/tools/dev.js` running.
import { writeFileSync } from 'node:fs'
import { open } from './cdp.mjs'
await Promise.all([['/', false, 1, 'web/public/og.png'], ['/', false, 2, 'Resources/readme/hero.webp'], ['/', true, 2, 'Resources/readme/hero-dark.webp'],
  ['/zh', false, 2, 'Resources/readme/hero.zh-CN.webp'], ['/zh', true, 2, 'Resources/readme/hero-dark.zh-CN.webp']].map(async ([path, dark, scale, file]) => {
  const page = await open({ width: 1200, height: 630, scale, dark })
  await page.goto(`http://localhost:8080${path}`)
  await page.run(`document.querySelectorAll('.top nav, .hero-foot, .replay').forEach(e => { e.hidden = true }); document.querySelector('.opening').style.marginTop = '36px'; document.querySelector('.hero h1').style.fontSize = '${path === '/' ? 72 : 66}px'; scrollTo({ top: 8, behavior: 'instant' }); document.querySelector('[data-replay]').click()`)
  await page.run(`new Promise(done => { const look = setInterval(() => { if (document.querySelector('.desk .pop .bar .hover')) { clearInterval(look); done() } }, 30) })`)
  writeFileSync(new URL(`../../../${file}`, import.meta.url), await page.shot(file.endsWith('webp') ? { format: 'webp', quality: 90 } : {}))
  page.close()
}))
