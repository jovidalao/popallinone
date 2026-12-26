// The picture behind the icons in the DMG window: writes macos/Resources/dmg/background.tiff (1x and 2x in one file).
// The icon positions live in macos/Resources/dmg/DS_Store. See README.md for how that file was made.
import { writeFileSync, copyFileSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { open } from './cdp.mjs'
const here = new URL('.', import.meta.url), files = [1, 2].map(s => fileURLToPath(new URL(`out/dmg@${s}x.png`, here)))
for (const scale of [1, 2]) {
  const page = await open({ width: 660, height: 420, scale })
  await page.goto(new URL('dmg.html', here).href)
  writeFileSync(files[scale - 1], await page.shot())
  page.close()
}
execFileSync('tiffutil', ['-cathidpicheck', ...files, '-out', fileURLToPath(new URL('../../../macos/Resources/dmg/background.tiff', here))])
