// The six pictures in the README, both languages: pieces of the home page, each on its desk.
// Needs `node web/tools/dev.js` running (PORT=8081 if it is not on 8080).
import { writeFileSync } from 'node:fs'
import { open } from './cdp.mjs'

/** The last frame of one scene. */
const scene = name => `document.querySelector('[value=${name}]').click(); const desk = document.querySelector('.scenes .desk'); desk.classList.add('on')
  document.querySelector('.scene.${name}').style.zoom = .95; show(desk); await rest(100)
  for (const a of desk.getAnimations({ subtree: true })) { a.pause(); a.currentTime = 9000 }
  return desk`
// [file, width and height of the desk, what to do on the page; it returns the desk]
const pictures = [
  ['translate', 560, 540, scene('read')],
  ['ask', 560, 540, scene('ask')],
  ['fix', 560, 540, scene('fix')],
  ['detect', 560, 540, `const paper = document.querySelector('.paper'), desk = document.querySelector('.scenes .desk')
    desk.replaceChildren(paper); paper.style.zoom = .88; show(desk); while (paper.getBoundingClientRect().height > 440) paper.lastElementChild.remove()
    await rest(100); paper.querySelectorAll('button')[3].click(); return desk`],
  // As the stroke ends, its mark and the text it lifted are there together for a moment.
  ['brush', 700, 675, `const desk = document.querySelector('[data-brush]'), ink = desk.querySelector('.ink'); show(desk); desk.style.display = 'block'; await rest(300)
    document.querySelector('[data-play=text]').click(); while (!desk.querySelector('.ocr')) await new Promise(requestAnimationFrame)
    const mark = ink.cloneNode(); mark.getContext('2d').drawImage(ink, 0, 0); ink.replaceWith(mark); desk.querySelector('.hint').hidden = true; return desk`],
  ['redact', 560, 540, `const desk = document.querySelector('.redact .desk'); show(desk); await rest(300); desk.querySelector('[data-act=redact]').click(); return desk`]
]

await Promise.all([['/', ''], ['/zh', '.zh-CN']].map(async ([path, suffix]) => {
  for (const [name, width, height, act] of pictures) {
    const page = await open({ width: 1440, height: 900, scale: 1 })
    await page.goto(`http://localhost:${process.env.PORT ?? 8080}${path}`)
    await page.run(`(async () => {
      const rest = ms => new Promise(r => setTimeout(r, ms))
      const show = desk => { Object.assign(desk.style, { position: 'fixed', left: 0, top: 0, width: '${width}px', height: '${height}px', minHeight: 0, padding: '${width === 700 ? 50 : 32}px', borderRadius: '${width / 40}px', zIndex: 9 }) }
      const desk = await (async () => { ${act} })()
      show(desk); for (let e = desk; e !== document.body; e = e.parentElement) for (const other of e.parentElement.children) if (other !== e && !other.matches('.pop, script, style')) other.style.visibility = 'hidden'
      document.activeElement.blur(); document.documentElement.style.background = document.body.style.background = 'none'; await rest(400)
    })()`)
    await page.transparent()
    writeFileSync(new URL(`../../../macos/Resources/readme/${name}${suffix}.webp`, import.meta.url), await page.shot({ format: 'webp', quality: 86, clip: { x: 0, y: 0, width, height, scale: 900 / width } }))
    if (page.errors.length) throw new Error(page.errors.join('\n'))
    page.close()
  }
}))
process.exit(0)
