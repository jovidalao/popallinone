# Pictures and films of the site

Everything in `web/public/media` is made here. The panels are the app's own views, and the recognized text and the masks are what its engines really found. The scenes around them, the people and the numbers are made up.

Needs macOS, Node, ffmpeg, Pillow and the headless Chromium of Playwright (or set `CHROMIUM`). From the repository root:

```bash
node web/tools/media/sources.mjs        # 1. the lecture and the order that get recognized
curl -so web/tools/media/out/clean-link.paio https://popallin.one/plugins/clean-link.paio
SITE_MEDIA=$PWD/web/tools/media/out swift test --filter SiteMediaTests   # 2. the app's panels
node web/tools/media/film.mjs           # 3. the films; `--stills 1.5,4` shows single moments instead
node web/tools/media/dmg.mjs            # the picture in the DMG window
python3 web/tools/media/stills.py       # 4. the single pictures
```

The icon positions in the DMG window are in `Resources/dmg/DS_Store`. It was written once with [dmgbuild](https://dmgbuild.readthedocs.io): volume `PopAllInOne`, window 660 × 448, icons 112 pt, `PopAllInOne.app` at (168, 214), `Applications` at (492, 214). It needs making again only when one of those changes.
