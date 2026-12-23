// The picture shown when a page is shared: the top of the home page, once its demo has the bar open.
// Needs `node web/tools/dev.js` running.
import { writeFileSync } from 'node:fs'
import { open } from './cdp.mjs'
const page = await open({ width: 1200, height: 630, scale: 1 })
await page.goto('http://localhost:8080/')
await page.run(`document.querySelectorAll('.top nav, .hero-foot, .replay').forEach(e => { e.hidden = true }); document.querySelector('.opening').style.marginTop = '36px'; document.querySelector('.hero h1').style.fontSize = '72px'; scrollTo({ top: 8, behavior: 'instant' }); document.querySelector('[data-replay]').click()`)
await page.run(`new Promise(done => { const look = setInterval(() => { if (document.querySelector('.desk .pop .bar .hover')) { clearInterval(look); done() } }, 30) })`)
writeFileSync(new URL('../../public/og.png', import.meta.url), await page.shot())
page.close()
