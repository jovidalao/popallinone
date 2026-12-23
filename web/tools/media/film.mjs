// Step 3: films the scenes frame by frame. `node film.mjs [scene] [lang]`, or `--stills 1,2,3` to look at single moments.
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { fileURLToPath } from 'node:url'
import { open } from './cdp.mjs'

const here = new URL('.', import.meta.url), target = new URL('../../public/media/', here), FPS = 30
const stills = process.argv.includes('--stills') ? process.argv[process.argv.indexOf('--stills') + 1].split(',').map(Number) : null
const [name, only] = process.argv.slice(2).filter(a => !a.startsWith('--') && !/^[\d.,]+$/.test(a))
const sizes = readFileSync(new URL('out/sizes.json', here), 'utf8')
mkdirSync(target, { recursive: true })

async function film(scene, lang) {
  const page = await open({ width: 1280, height: 800, scale: 1.5 })
  await page.goto(new URL('film.html', here).href)
  const { length, poster } = await page.run(`setup('${scene}', '${lang}', ${sizes})`)
  if (stills) {
    for (const s of stills) { await page.run(`seek(${s})`); writeFileSync(new URL(`out/still-${scene}-${lang}-${s}.jpg`, here), await page.shot({ format: 'jpeg', quality: 80 })) }
  } else {
    const base = fileURLToPath(new URL(`${scene}-${lang}`, target))
    const ffmpeg = spawn('ffmpeg', ['-v', 'error', '-y', '-f', 'image2pipe', '-framerate', FPS, '-c:v', 'mjpeg', '-i', '-', '-c:v', 'libx264', '-preset', 'slow', '-crf', '25', '-vf', 'scale=out_color_matrix=bt709:out_range=tv', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-pix_fmt', 'yuv420p', '-tune', 'animation', '-movflags', '+faststart', '-an', `${base}.mp4`], { stdio: ['pipe', 'inherit', 'inherit'] })
    for (let i = 0; i < length * FPS; i++) {
      await page.run(`seek(${i / FPS})`)
      if (!ffmpeg.stdin.write(await page.shot({ format: 'jpeg', quality: 96 }))) await once(ffmpeg.stdin, 'drain')
    }
    ffmpeg.stdin.end(); await once(ffmpeg, 'exit')
    await page.run(`seek(${poster})`)
    writeFileSync(`${base}.webp`, await page.shot({ format: 'webp', quality: 84 }))
  }
  if (page.errors.length) console.error(scene, lang, page.errors)
  page.close()
}
const jobs = (name ? [name] : ['select', 'brush', 'redact']).flatMap(s => (only ? [only] : ['en', 'zh']).map(l => [s, l]))
await Promise.all(jobs.map(j => film(...j)))
