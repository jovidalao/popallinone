# Pictures of the site

The demos on the page are live HTML (`home.js`, `public/site.js`): the app's panels rebuilt with its icons and measurements. The words on the poster and the boxes on the order are what the app's engines really found in them (`web/demo.json`). The windows are photos of the real ones over the desk picture. People and numbers are made up.

Needs macOS, Node, Pillow and the headless Chromium of Playwright (or set `CHROMIUM`). From the repository root:

```bash
node web/tools/media/sources.mjs        # 1. the order that gets recognized
node web/tools/media/dmg.mjs            #    and the picture in the DMG window
curl -so web/tools/media/out/clean-link.paio https://popallin.one/plugins/clean-link.paio
SITE_MEDIA=$PWD/web/tools/media/out swift test --filter SiteMediaTests   # 2. the windows; three of them flash on screen, which must not be locked
python3 web/tools/media/stills.py       # 3. WebP files and demo.json
node web/tools/media/og.mjs             # 4. the share picture and the top of the README; needs `node web/tools/dev.js`
node web/tools/media/readme.mjs         # 5. the six pictures in the README, from the same server
```

These pictures come from others, all free to use. The welcome guide has smaller copies in `macos/Sources/PopAllInOneCore/UI/Onboarding/Pictures`.

- `lookup.webp`: the dictionary popup of macOS for the word `alpenglow`, opened by the app and cut out by `stills.py`. It shows the dictionaries that are turned on in the Mac's Dictionary app: only Apple's may be in the picture.
- `notes-*.webp` and `muse-*.webp`: real windows of Apple Notes and Muse with sample text, taken by hand in light mode with `screencapture -o -l<window id>` and saved as WebP at quality 92. Notes is 430 × 280 points and its two clips are written by the app's own code; the message under it in `home.js` names the date in the picture. Muse is as small as it gets, 517 × 512 points, and nothing was sent. A window that is covered or on another desktop does not draw.
- `windows-*.webp`: the preview on Windows 11 at 200 % over a page in Edge (`--app`, its own selection menu turned off), cut to the window. The README shows the same files.
- `poster.webp`: [Lassen Volcanic National Park, Ranger Naturalist Service](http://lccn.loc.gov/2007676132), WPA, 1938, Library of Congress. Public domain. The top part of the poster.
- `desk.webp` and the guide's `guide-desk.webp`: [Blue ridge, section vista](https://backgrounds.venust.ai/assets/blue-ridge-03-section-vista), VenustAI Backgrounds, made with AI. CC0.
- `sky.webp` and `sky-dark.webp`, behind the headline and the last section: [quiet divider](https://backgrounds.venust.ai/assets/blue-ridge-09-quiet-divider) and [evening mood](https://backgrounds.venust.ai/assets/blue-ridge-08-evening-mood) of the same series, scaled to 2560 px wide.

The icon positions in the DMG window are in `macos/Resources/dmg/DS_Store`. It was written once with [dmgbuild](https://dmgbuild.readthedocs.io): volume `PopAllInOne`, window 660 × 448, icons 112 pt, `PopAllInOne.app` at (168, 214), `Applications` at (492, 214). It needs making again only when one of those changes.
