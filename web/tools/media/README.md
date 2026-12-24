# Pictures of the site

The demos on the page are live HTML (`home.js`, `public/site.js`): the app's panels rebuilt with its icons and measurements. The words on the poster and the boxes on the order are what the app's engines really found in them (`web/demo.json`). The windows are photos of the real ones over the desk picture. People and numbers are made up.

Needs macOS, Node, Pillow and the headless Chromium of Playwright (or set `CHROMIUM`). From the repository root:

```bash
mkdir -p web/tools/media/out
node web/tools/media/sources.mjs        # 1. the order that gets recognized
node web/tools/media/dmg.mjs            #    and the picture in the DMG window
curl -so web/tools/media/out/clean-link.paio https://popallin.one/plugins/clean-link.paio
SITE_MEDIA=$PWD/web/tools/media/out swift test --filter SiteMediaTests   # 2. the windows; two of them flash on screen
python3 web/tools/media/stills.py       # 3. WebP files and demo.json
node web/tools/media/og.mjs             # 4. the share and README pictures; needs `npm run dev` running in web/
```

`poster.webp` and `desk.webp` come from others; see [THIRD_PARTY_NOTICES.md](../../../THIRD_PARTY_NOTICES.md). The welcome guide has smaller copies in `Sources/PopAllInOneCore/UI/Onboarding/Pictures`.

The icon positions in the DMG window are in `Resources/dmg/DS_Store`. It was written once with [dmgbuild](https://dmgbuild.readthedocs.io): volume `PopAllInOne`, window 660 × 448, icons 112 pt, `PopAllInOne.app` at (168, 214), `Applications` at (492, 214). It needs making again only when one of those changes.
