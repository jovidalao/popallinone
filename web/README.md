# popallin.one

The home page, the plugin directory, submissions and review. Node 26, no packages, no build step.

```bash
swift build --product paio    # the plugin checker, once
cd web
npm run dev                   # http://localhost:8080 with the official plugins and a fake GitHub
npm test
```

In development you are signed in as the maintainer. `AS=alice npm run dev` signs in as an author. Nothing leaves your computer.

## How it fits together

| File | Job |
| --- | --- |
| `server.js` | Routes, GitHub sign-in, sessions, limits, security headers, daily backup |
| `store.js` | SQLite: users, submissions, plugins, log. All rules about who may do what |
| `paio.js` | Calls the Swift checker and the signer |
| `signer.js` | Runs alone in a container without a network and holds the signing key |
| `publish.js` | Publishes the plugins in `../Plugins` as official ones |
| `home.js`, `views.js`, `html.js` | Pages. `html` escapes every value |
| `public/` | Styles, scripts, fonts, images |

`GET /plugins/guide` is the plugin documentation, made from `macos/Sources/PopAllInOneCore/Plugins/PluginGuide*.md`. The same text as Markdown for AI is at `/plugins/guide.md`, and at `/plugins/guide` for a request with `Accept: text/markdown`. `GET /llms.txt` points there. Publish it together with the app version it describes.

`GET /plugins.json` lists every plugin. `GET /plugins/feed.xml` is the feed.

## Running it

`compose.yml` starts three containers: the site, the signer and a Cloudflare Tunnel. No port is opened on the machine. State lives outside the checkout, in one folder:

```text
~/popallinone/
  src/                   this repository
  data/                  the database, and backups/ with the last 14 days
  signer-log/            one line for each signature
  secrets/web/           github_client_secret
  secrets/signer/        plugin-signing.key
  secrets/tunnel/        config.yml, credentials.json
```

To update it, push to `main` and run:

```bash
web/deploy.sh
```

To go back: `docker tag popallinone-web:previous popallinone-web`, then `docker compose -f web/compose.yml up -d --no-build` with `ROOT` set.

To move to another machine, copy `~/popallinone` there, run the same command and stop the old one. The tunnel follows, so DNS does not change.

Set `NOTIFY_URL` to get a message when a plugin is waiting for review. It receives a POST with a short text, which works with [ntfy](https://ntfy.sh).
