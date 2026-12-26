// The share picture and the ones on top of the README: the start of the home page, once its demo shows the translation.
// Needs `node web/tools/dev.js` running (PORT=8081 if it is not on 8080).
import { writeFileSync } from 'node:fs'
import { open } from './cdp.mjs'
await Promise.all([['/', false, 1, 'web/public/og.png'], ['/', false, 2, 'macos/Resources/readme/hero.webp'], ['/', true, 2, 'macos/Resources/readme/hero-dark.webp'],
  ['/zh', false, 2, 'macos/Resources/readme/hero.zh-CN.webp'], ['/zh', true, 2, 'macos/Resources/readme/hero-dark.zh-CN.webp']].map(async ([path, dark, scale, file]) => {
  const page = await open({ width: 1200, height: 630, scale, dark })
  await page.goto(`http://localhost:${process.env.PORT ?? 8080}${path}`)
  await page.run(`document.querySelectorAll('.top nav, .hero .get, .hero .try, .replay').forEach(e => { e.hidden = true }); document.querySelector('.hero h1').style.fontSize = '${path === '/' ? 58 : 66}px'; document.querySelector('[data-replay]').click()`)
  await page.run(`new Promise(done => { const look = setInterval(() => { if (document.querySelector('.hero .pop .translate') && !document.querySelector('.hero .cursor.on')) { clearInterval(look); setTimeout(done, 1500) } }, 30) })`)
  writeFileSync(new URL(`../../../${file}`, import.meta.url), await page.shot(file.endsWith('webp') ? { format: 'webp', quality: 90 } : {}))
  page.close()
}))
